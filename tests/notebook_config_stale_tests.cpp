#include "notebook/project.h"
#include "notebook/core/notebook.h"
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <unistd.h>

using namespace sputnik::notebook;
static std::string last_command;
static void check(bool ok, const std::string &message) { if (!ok) throw std::runtime_error(message); }
static std::string snapshot(SputnikNotebook *book) {
  char *error = nullptr;
  char *raw = sputnik_notebook_snapshot(book, &error);
  const std::string message = error ? error : "snapshot failed";
  sputnik_notebook_string_free(error); check(raw, message);
  std::string result(raw); sputnik_notebook_string_free(raw); return result;
}
static std::string cell(SputnikNotebook *book, unsigned id) {
  const auto state = snapshot(book);
  const auto start = state.find("{\"id\":\"" + std::to_string(id) + "\",\"kind\":\"code\"");
  check(start != std::string::npos, "missing cell " + std::to_string(id));
  const auto end = state.find("{\"id\":\"", start + 1);
  return state.substr(start, end == std::string::npos ? end : end - start);
}
static void result(SputnikNotebook *book, unsigned id, const char *value, bool stale = false) {
  const auto state = cell(book, id);
  check(state.find(std::string("\"result\":\"") + value + "\"") != std::string::npos,
        "unexpected result for " + std::to_string(id) + " after " + last_command + ": " + state);
  check(state.find(stale ? "\"dirty\":true" : "\"dirty\":false") != std::string::npos,
        "incorrect stale state for " + std::to_string(id) + ": " + state);
}
static void command(SputnikNotebook *book, const char *action, const char *id = "1", const std::string &text = "", const char *tab = "sheet:main", bool expected = true) {
  last_command = std::string(action) + " " + tab + ":" + id;
  char *error = nullptr;
  const bool ok = sputnik_notebook_command(book, action, tab, id, text.c_str(), &error);
  const std::string message = error ? error : ""; sputnik_notebook_string_free(error);
  check(ok == expected, std::string(action) + ": " + message);
}
static std::string config_batch(const std::string &source, const char *gain = nullptr) {
  return "{\"config\":" + serialize_project_input_value(serialize_project_input_value(source)) +
      (gain ? std::string(",\"gain\":\"") + gain + "\"" : "") + "}";
}
static ProjectDocument fixture() {
  auto document = make_project_document("Config stale"); document.version = 5;
  document.inputs = {{"config", "Config", "string", std::string("{\"epochs\":10}"), {}, {}, {}},
                     {"gain", "Gain", "integer", std::int64_t(1), {}, {}, {}}};
  document.sheets[0].cells = {
    {1, "code", "value = notebook.config(\"config\")[:epochs] + notebook.input(\"gain\")\nexport value\nvalue\n", CellMode::Watch, {}, {}},
    {2, "code", "doubled = value * 2\ndoubled\n", CellMode::Watch, {}, {}},
    {3, "code", "value + 1\n", CellMode::Manual, {}, {}},
    {4, "code", "notebook.input(\"gain\") * 10\n", CellMode::Watch, {}, {}},
    {5, "code", "local = notebook.cell_config(\"config\")[:epochs] + notebook.cell_input(\"gain\")\nlocal\n", CellMode::Watch,
      {{"cell_ui", R"({"inputs":[{"id":"config","title":"Local config","type":"string","default_json":"\"{\\\"epochs\\\":3}\""},{"id":"gain","title":"Local gain","type":"integer","default_json":"1"}],"pre":[{"id":"form","kind":"parameter_form","title":"Config","fields":[{"input":"config","control":{"style":"json"}},{"input":"gain","control":{"style":"number"}}]}],"post":[]})"}}, {}},
    {6, "code", "local + value\n", CellMode::Watch, {}, {}},
    {7, "code", "42\n", CellMode::Watch, {}, {}}};
  // Nested board controls and scoped form controls use the same policy.
  document.boards = {parse_project_board(R"({"id":"config","title":"Config","sheet":"main","components":[{"id":"group","kind":"group","title":"Settings","panels":[{"id":"settings","title":"Settings","rows":[{"id":"r"}],"components":[{"id":"config","kind":"input","title":"Config","input":"config","row":"r","span":12,"control":{"style":"json"}}]}]}]})")};
  document.sheets.push_back({"other", "Other", {{8, "code", "notebook.config(\"config\")[:epochs]\n", CellMode::Watch, {}, {}}}, {}, {}});
  document.sheets.insert(document.sheets.begin(), {"linked", "Linked", {{9, "code", "imported + 10\n", CellMode::Watch, {}, {}}}, {}, {{"imported", "main", 1, "value"}}});
  return document;
}
static void exercise(const std::filesystem::path &root, const char *worker) {
  const auto path = root / (worker ? "worker.sputnikbook" : "local.sputnikbook");
  create_project(path, fixture());
  char *error = nullptr;
  auto *book = sputnik_notebook_open(path.c_str(), 0, nullptr, &error);
  check(book, error ? error : "open failed"); sputnik_notebook_string_free(error);
  SputnikNotebookControl *control = nullptr;
  struct Cleanup { SputnikNotebook *book; SputnikNotebookControl *&control;
    ~Cleanup() { sputnik_notebook_destroy(book); sputnik_notebook_control_destroy(control); }
  } cleanup{book, control};
  if (worker) {
    control = sputnik_notebook_enable_worker(book, worker, &error);
    check(control, error ? error : "enable worker failed"); sputnik_notebook_string_free(error);
  }
  command(book, "run_all"); command(book, "run_all", "8", "", "sheet:other");
  command(book, "run_all", "9", "", "sheet:linked"); result(book, 9, "21");
  result(book, 1, "11"); result(book, 2, "22"); result(book, 3, "12"); result(book, 5, "4"); result(book, 6, "15");
  command(book, "set_inputs", "", config_batch("{"), "sheet:main", false);
  result(book, 1, "11"); // Malformed source must reject atomically.
  command(book, "set_inputs", "", config_batch(R"({"epochs":30})"));
  result(book, 1, "11", true); result(book, 2, "22", true); result(book, 3, "12", true);
  result(book, 5, "4"); result(book, 6, "15", true); result(book, 7, "42"); result(book, 8, "10", true);
  result(book, 9, "21", true);
  command(book, "run", "9", "", "sheet:linked");
  result(book, 1, "11", true); result(book, 9, "21", true);
  // Numeric Watch updates still work, but cannot release a config barrier.
  command(book, "set_input", "gain", "2");
  if (worker) command(book, "watch_run");
  result(book, 1, "11", true); result(book, 2, "22", true); result(book, 4, "20"); result(book, 8, "10", true);
  command(book, "run", "1");
  result(book, 1, "32"); result(book, 2, "22", true); result(book, 6, "15", true);
  result(book, 9, "21", true);
  command(book, "run", "9", "", "sheet:linked"); result(book, 9, "42");
  command(book, "run", "2"); result(book, 2, "64"); result(book, 3, "12", true);
  command(book, "run_all"); result(book, 3, "33"); result(book, 6, "36"); result(book, 8, "10", true);
  command(book, "run", "8", "", "sheet:other"); result(book, 8, "30");
  // A local form batch defers both config and numeric consumers together.
  command(book, "set_cell_inputs", "5", config_batch(R"({"epochs":8})", "2"));
  result(book, 5, "4", true); result(book, 6, "36", true); result(book, 1, "32");
  command(book, "set_cell_inputs", "5", R"({"gain":"3"})");
  result(book, 5, "4", true); result(book, 6, "36", true);
  command(book, "run", "5"); result(book, 5, "11"); result(book, 6, "36", true);
  command(book, "run_all"); result(book, 6, "43");
  const auto before = snapshot(book);
  command(book, "set_cell_inputs", "5", config_batch(R"({"epochs":8})", "3"));
  check(snapshot(book) == before, "unchanged config invalidated results");
  command(book, "set_cell_inputs", "5", config_batch(R"({"epochs":99,"epochs":100})", "4"), "sheet:main", false);
  check(snapshot(book) == before, "rejected config batch changed accepted values or stale state");
}
int main(int argc, char **argv) {
  char pattern[] = "/tmp/sputnik-config-stale-XXXXXX";
  const std::filesystem::path root(mkdtemp(pattern));
  struct Cleanup { std::filesystem::path root; ~Cleanup() { std::filesystem::remove_all(root); } } cleanup{root};
  try {
    exercise(root, nullptr); if (argc > 1) exercise(root, argv[1]);
    std::cout << "Config stale tests passed: project/local, transitive consumers, mixed forms, unrelated Watch, explicit Run, Run All, worker and atomic rejection\n";
  } catch (const std::exception &error) { std::cerr << error.what() << '\n'; return 1; }
}
