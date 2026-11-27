#include "notebook/core/notebook.h"
#include "notebook/core/saved_results.h"
#include "frontend/lexer/token.h"
#include "tools/isputnik/tabs.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <unistd.h>

using namespace sputnik::notebook;
static void check(bool ok, const std::string &message) { if (!ok) throw std::runtime_error(message); }
static std::string snapshot(SputnikNotebook *book) {
  char *error = nullptr; char *raw = sputnik_notebook_snapshot(book, &error);
  const std::string detail = error ? error : "snapshot failed";
  sputnik_notebook_string_free(error); check(raw, detail);
  std::string result(raw); sputnik_notebook_string_free(raw); return result;
}
static void command(SputnikNotebook *book, const char *action, const char *cell = nullptr, const char *text = nullptr) {
  char *error = nullptr;
  const auto ok = sputnik_notebook_command(book, action, "sheet:main", cell, text, &error);
  const std::string detail = error ? error : "command failed";
  sputnik_notebook_string_free(error); check(ok, detail);
}
template<class F> static void rejects(F action) {
  try { action(); } catch (const std::exception &) { return; }
  throw std::runtime_error("unsafe or invalid saved results accepted");
}
int main(int argc, char **argv) {
  char pattern[] = "/tmp/sputnik-saved-results-XXXXXX";
  const auto temp = mkdtemp(pattern);
  SputnikNotebook *book = nullptr;
  SputnikNotebookControl *control = nullptr;
  try {
    check(temp && argc == 2, "temporary directory and worker executable required");
    const std::filesystem::path root(temp);
    auto doc = make_project_document("Saved results"); doc.version = 4;
    doc.dependencies.push_back({std::string(SPUTNIK_SOURCE_ROOT) + "/packages/notebook_ui", false, {}});
    doc.sheets[0].cells = {
      {1, "code", "from notebook.ui import publish_point, publish_image, image, DataTableView\nscore = 42\nprint \"saved log\"\npublish_point(\"loss\", 0, 0.25)\npublish_image(\"examples\", image([255], width: 1, height: 1, format: :gray, caption: \"example\"))\nnotebook.progress(\"training\", 10, 10, \"epochs\", true)\nnotebook.show(DataTableView([[score]], columns: [\"score\"]), id: \"metrics\")\nscore\n", CellMode::Manual,
        {{"cell_ui", R"({"inputs":[],"pre":[],"post":[{"id":"metric","kind":"metric","title":"Accuracy"},{"id":"curve","kind":"live_chart","title":"Loss","chart_id":"loss"},{"id":"gallery","kind":"image","title":"Examples","image_id":"examples"}]})"}}, {}},
      {2, "code", "score + 1\n", CellMode::Manual, {}, {}}};
    const auto project = create_project(root / "Saved.sputnikbook", doc);
    const auto cache = project.directory / ".notebook-results";
    const auto file = cache / (sputnik::lexer::sha256_hex("sheet:main") + ".bin");
    auto open = [&] {
      book = sputnik_notebook_open(project.directory.c_str(), 0, nullptr, nullptr);
      check(book, "open book");
      control = sputnik_notebook_enable_worker(book, argv[1], nullptr);
      check(control, "isolated worker");
    };
    auto close = [&] { sputnik_notebook_destroy(book); book = nullptr; sputnik_notebook_control_destroy(control); control = nullptr; };
    open(); command(book, "run_all");
    check(snapshot(book).find("\"result\":\"43\"") != std::string::npos, "fresh evaluation");
    auto saved = read_saved_results(project.directory, "sheet:main");
    check(saved.presentation.cells.size() == 2, "both successful cells saved");
    const auto &cell = saved.presentation.cells[0];
    check(cell.result == "42" && cell.charts.size() == 1 && cell.images.size() == 1 && cell.progress.size() == 1 && cell.displays.size() == 1 && !cell.locals.empty(), "all inert presentation channels saved");
    check(cell.evaluations == 0 && cell.exports.empty() && cell.audio_controls.empty() && !cell.timing_running, "runtime state stripped");
    {
      auto *remote = sputnik_notebook_open(project.directory.c_str(), 0, nullptr, nullptr);
      check(remote && sputnik_notebook_external(remote, 1, nullptr), "remote display host");
      const auto bytes = worker::encode_presentation(saved.presentation);
      const auto document = serialize_project_document(doc);
      const auto data = reinterpret_cast<const unsigned char *>(bytes.data());
      check(sputnik_notebook_remote_result(remote, "main", document.c_str(), data, bytes.size(), 0, nullptr), "import current remote presentation");
      check(sputnik_notebook_remote_saved_result(remote, "main", document.c_str(), data, bytes.size(), "1\n2", 1, nullptr), "import inert remote saved cells");
      check(snapshot(remote).find("\"previous_run\":true") != std::string::npos && snapshot(remote).find("\"result\":\"42\"") != std::string::npos,
            "reset remote presentation stays visible with previous-run provenance");
      check(sputnik_notebook_remote_saved_result(remote, "main", "", nullptr, 0, "", 1, nullptr), "clear remote sheet artifacts");
      check(snapshot(remote).find("\"previous_run\":true") == std::string::npos, "clearing remote cache removes restoration metadata");
      sputnik_notebook_destroy(remote);
    }
    close(); open();
    auto state = snapshot(book);
    check(state.find("\"previous_run\":true") != std::string::npos && state.find("\"result\":\"42\"") != std::string::npos && state.find("examples") != std::string::npos && state.find("\"mime\":\"image/png\"") != std::string::npos && state.find("saved log") != std::string::npos && state.find("\"post\":[") != std::string::npos, "reopen restores outputs and post-cell channels: " + state);
    command(book, "run", "2");
    state = snapshot(book);
    check(state.find("score") != std::string::npos && state.find("\"ok\":false") != std::string::npos && state.find("\"result\":\"43\"") != std::string::npos, "displayed locals never become runtime bindings; failure keeps saved output");
    command(book, "source", "1", "score = 100\nscore\n");
    check(snapshot(book).find("\"previous_source_matches\":false") != std::string::npos, "source provenance is stale");
    command(book, "run", "1");
    check(read_saved_results(project.directory, "sheet:main").presentation.cells[0].result == "100", "single-cell run replaces its artifact: " + snapshot(book) + " saved=" + read_saved_results(project.directory, "sheet:main").presentation.cells[0].result);
    check(read_saved_results(project.directory, "sheet:main").presentation.cells.size() == 2, "single-cell run preserves other successful cells");
    command(book, "restart_worker"); command(book, "source", "1", "score = 101\nscore\n"); command(book, "run", "1");
    check(read_saved_results(project.directory, "sheet:main").presentation.cells[0].result == "101", "new worker counters replace old artifacts");
    command(book, "retain_cell_results", nullptr, "off");
    check(!std::filesystem::exists(file), "disabling removes saved artifacts");
    command(book, "retain_cell_results", nullptr, "on"); close(); open();
    check(snapshot(book).find("\"previous_run\":true") == std::string::npos, "reenabling cannot revive cleared artifacts");
    close();
    std::ofstream(file, std::ios::binary) << "truncated";
    rejects([&] { read_saved_results(project.directory, "sheet:main"); });
    open(); check(snapshot(book).find("\"previous_run\":true") == std::string::npos, "corrupt cache never blocks book opening");
    command(book, "run", "1"); close();
    check(!read_saved_results(project.directory, "sheet:main").presentation.cells.empty(), "successful execution repairs corrupt cache");
    std::filesystem::remove(file); std::filesystem::create_symlink(root / "outside", file);
    rejects([&] { read_saved_results(project.directory, "sheet:main"); });
    open(); check(snapshot(book).find("\"previous_run\":true") == std::string::npos, "symlink is ignored safely"); close();
    std::filesystem::remove(file);
    std::ofstream(file, std::ios::binary).put('x'); std::filesystem::resize_file(file, worker::kMaxPresentationBytes + 1024 * 1024 + 1);
    rejects([&] { read_saved_results(project.directory, "sheet:main"); });
    std::filesystem::remove_all(root);
    std::cout << "PASS saved results: reopen, rich outputs, inert data, partial runs, failure, restart, opt-out and corrupt cache\n";
    return 0;
  } catch (const std::exception &error) {
    if (book) sputnik_notebook_destroy(book);
    if (control) sputnik_notebook_control_destroy(control);
    if (temp) std::filesystem::remove_all(temp);
    std::cerr << error.what() << '\n'; return 1;
  }
}
