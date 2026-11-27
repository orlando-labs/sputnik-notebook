#include "notebook/core/notebook.h"
#include "runtime/notebook_display.h"
#include "notebook/project.h"
#include "tools/isputnik/session.h"
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <thread>
#include <unistd.h>

static void require(bool ok, const std::string &message) {
  if (!ok) { std::cerr << "notebook plot test failed: " << message << '\n'; std::exit(1); }
}
static std::string state(SputnikNotebook *host) {
  char *error = nullptr;
  char *json = sputnik_notebook_snapshot(host, &error);
  require(json != nullptr, error ? error : "snapshot");
  std::string result(json); sputnik_notebook_string_free(json); return result;
}
static void command(SputnikNotebook *host, const char *action, const char *text = nullptr) {
  char *error = nullptr;
  int ok = sputnik_notebook_command(host, action, "sheet:main", "1", text, &error);
  require(ok != 0, error ? error : action);
}
static std::string displays(const std::string &json) {
  const auto start = json.find("\"displays\":[");
  require(start != std::string::npos, "snapshot displays field");
  bool quoted = false, escaped = false;
  int depth = 0;
  for (auto i = start + std::string("\"displays\":").size(); i < json.size(); ++i) {
    const auto c = json[i];
    if (quoted) {
      if (escaped) escaped = false;
      else if (c == '\\') escaped = true;
      else if (c == '"') quoted = false;
    } else if (c == '"') quoted = true;
    else if (c == '[') ++depth;
    else if (c == ']' && --depth == 0) return json.substr(start, i - start + 1);
  }
  require(false, "unterminated displays"); return {};
}
static void collector_tests() {
  using namespace sputnik::runtime;
  NotebookDisplayCollector collector;
  require(collector.active(), "collector starts active");
  std::thread worker([&] { require(!collector.active(), "parallel child cannot publish a figure"); }); worker.join();
  NotebookDisplayOrder first; first.int_value = 9007199254740993LL;
  NotebookDisplayOrder second; second.integer = false; second.float_value = 9007199254740992.0;
  require(first.compare(second) > 0, "mixed numeric order must not round large integers");
  collector.append({"image/png", "one", "second"}, first);
  collector.append({"image/png", "two", "first"}, second);
  collector.append({"image/png", "three", "equal"}, second);
  auto result = collector.take();
  require(result.size() == 3 && result[0].caption == "first" && result[1].caption == "equal", "stable numeric ordering");
  require(!collector.active(), "closed collector cannot publish after cell completion");
  bool rejected = false;
  try { collector.append({}, first); } catch (const std::invalid_argument &) { rejected = true; }
  require(rejected, "late detached publications rejected");
  NotebookDisplayCollector failed;
  failed.append({"image/png", "discard", "partial"}, first);
  failed.close();
  require(failed.take().empty(), "closing a failed run releases staged bytes");
  NotebookDisplayCollector limit;
  for (unsigned i = 0; i < 64; ++i) limit.append({}, second);
  rejected = false;
  try { limit.append({}, second); } catch (const std::invalid_argument &) { rejected = true; }
  require(rejected && limit.take().size() == 64, "panel limit must reject without partial append");
}
static void scope_tests() {
  auto compiled = compile_source_text("notebook.show(42)\n", "<outside-notebook>", "outside");
  require(compiled.ok, "builtin should compile outside notebook too");
  sputnik::runtime::RuntimeWorld world(compiled.module);
  const auto result = world.execute(compiled.module.init.entry_code_id);
  require(!result.ok() && result.fault->error_name == "NotebookCellError" && result.displays.empty(),
          "ordinary module execution cannot create unowned display output");
}
static void scoped_plot_tests(const std::filesystem::path &directory,
                              const std::filesystem::path &plot_source) {
  const auto write_package = [&](const std::string &name, const std::string &source) {
    const auto path = directory / name;
    std::filesystem::create_directory(path);
    std::ofstream(path / "plot.s") << "package " << name << '\n' << source;
    std::ofstream(path / "sputnik.build.json")
        << "{\"schema\":\"sputnik.build.v1\",\"name\":\"" << name
        << "\",\"root\":\"" << name << "\",\"modules\":[{\"name\":\"" << name
        << "\",\"path\":\"plot.s\"}]}\n";
    return path.string();
  };
  std::ifstream plot(plot_source);
  std::string declaration;
  require(static_cast<bool>(std::getline(plot, declaration)) && declaration == "package plot",
          "plot fixture should start with its package declaration");
  std::ostringstream source;
  source << plot.rdbuf();
  auto document = sputnik::notebook::make_project_document("Scoped plot regression");
  document.version = 3;
  document.dependencies.push_back({write_package("school.plot", source.str()), false, {}});
  document.dependencies.push_back({write_package("other.plot", "export Figure\nclass Figure\n"), false, {}});
  auto &cell = document.sheets[0].cells[0];
  cell.id = 1;
  cell.source =
      "import plot\n"
      "p = plot.figure(width: 320, height: 240).line([[0, 0], [1, 1]])\n"
      "notebook.show(p, caption: \"Scoped figure\")\n"
      "notebook.show(p.render(format: :png), caption: \"Scoped PNG\")\n"
      "q = plot.figure3d(width: 320, height: 240).surface([[0, 1], [1, 0]])\n"
      "notebook.show(q, caption: \"Scoped surface\")\n"
      "plot.Figure === p\n";
  auto project = sputnik::notebook::create_project(directory / "Scoped.sputnikbook", document);
  std::filesystem::create_directory(project.directory / "packages");
  std::ofstream(project.directory / "packages/imports.index") << "school/plot\tplot\tschool.plot\n";
  char *error = nullptr;
  auto *host = sputnik_notebook_open(project.directory.c_str(), 0, nullptr, &error);
  require(host != nullptr, error ? error : "open scoped project");
  command(host, "run_all");
  const auto json = state(host);
  const auto panels = displays(json);
  require(json.find("\"result\":\"true\"") != std::string::npos &&
              panels.find("Scoped figure") != std::string::npos &&
              panels.find("Scoped PNG") != std::string::npos &&
              panels.find("Scoped surface") != std::string::npos &&
              panels.find("\\\"version\\\":2") != std::string::npos,
          "display recognizes the scoped classes reached through import plot: " + json.substr(0, 1600));
  command(host, "source", "import plot\nfrom other.plot import Figure\nnotebook.show(Figure())\n");
  command(host, "run_all");
  require(state(host).find("from the selected plot provider") != std::string::npos,
          "a same-named class from an unselected provider is rejected");
  sputnik_notebook_destroy(host);
}
int main(int argc, char **argv) {
  collector_tests();
  scope_tests();
  require(argc == 2 || argc == 3, "pass plot src/plot.s and optional snapshot output");
  const auto package = std::filesystem::canonical(argv[1]).parent_path().parent_path();
  char pattern[] = "/tmp/sputnik-notebook-plot-XXXXXX";
  const auto temp = mkdtemp(pattern);
  require(temp != nullptr, "temporary project directory");
  const auto directory = std::filesystem::path(temp);
  auto document = sputnik::notebook::make_project_document("Plot regression");
  document.sheets[0].cells.resize(1);
  document.sheets[0].cells[0].id = 1;
  document.sheets[0].cells[0].source =
      "p = figure(width: 320, height: 240).line([[0, 0], [1, 1]])\n"
      "notebook.show(p, caption: \"late\", order: 2)\n"
      "notebook.show(p, caption: \"early\", order: 1)\n"
      "notebook.show(p, caption: \"equal\", order: 1)\n42\n";
  auto project = sputnik::notebook::create_project(directory / "Plots.sputnikbook", document);
  std::ofstream(project.directory / "display_helpers.s") <<
      "package display_helpers\n"
      "export same_thread_show, parallel_show, nested_show\n"
      "def same_thread_show():\n"
      "  h = task.async: notebook.show(42)\n"
      "  h.wait()\n"
      "def parallel_show():\n"
      "  h = task.spawn: notebook.show(42)\n"
      "  h.wait()\n"
      "def nested_show(p):\n"
      "  [1, 2].each |n|: notebook.show(p, caption: \"nested\", order: n)\n";
  document.version = 3;
  document.dependencies.push_back({package.string(), true, {}});
  document.modules.push_back({"display_helpers", "display_helpers.s", {}});
  document.auto_imports = {"display_helpers"};
  sputnik::notebook::save_project(&project, document);
  char *error = nullptr;
  auto *host = sputnik_notebook_open(project.directory.c_str(), 0, nullptr, &error);
  require(host != nullptr, error ? error : "open");
  command(host, "run_all");
  auto json = state(host);
  const auto baseline = displays(json);
  if (baseline == "\"displays\":[]") {
    std::cerr << json.substr(0, 5000) << '\n';
  }
  require(json.find("\"result\":\"42\"") != std::string::npos && baseline.find("iVBOR") != std::string::npos,
          "real plot Figure must render PNG through notebook.show");
  require(baseline.find("early") < baseline.find("equal") && baseline.find("equal") < baseline.find("late"), "ordered subfigures");
  require(baseline.find("\\\"version\\\":2") != std::string::npos && baseline.find("plot_scene") != std::string::npos,
          "real Figure exports an immutable interactive scene through JSON");
  command(host, "run_all");
  require(displays(state(host)) == baseline, "rerun replaces, never appends duplicate panels");
  command(host, "source", "p = figure(width: 320, height: 240).line([[0, 0], [1, 1]])\nnotebook.show(p, caption: \"discard me\")\n1 / 0\n");
  command(host, "run_all");
  if (displays(state(host)) != baseline) std::cerr << state(host).substr(0, 1600) << '\n';
  require(displays(state(host)) == baseline, "failed cell preserves previous successful figure");
  require(state(host).find("ZeroDivisionError") != std::string::npos, "failure must occur after rendering, not during compilation");
  for (const char *source : {"same_thread_show()\n", "parallel_show()\n"}) {
    command(host, "source", source); command(host, "run_all");
    require(state(host).find("active synchronous notebook cell") != std::string::npos && displays(state(host)) == baseline,
            "scheduler tasks must not inherit synchronous display publication");
  }
  command(host, "source", "notebook.show(42)\n"); command(host, "run_all");
  require(state(host).find("currently supports plot") != std::string::npos, "unsupported object gives a clear error");
  command(host, "source", "notebook.show(figure(width: 9000), order: 1)\n"); command(host, "run_all");
  require(state(host).find("dimensions must fit") != std::string::npos, "oversized images rejected before rendering");
  command(host, "source", "notebook.show(figure(width: 320, height: 240), caption: 42)\n"); command(host, "run_all");
  require(state(host).find("caption must be Str") != std::string::npos, "caption type checked before rendering");
  command(host, "source", "p = figure(width: 320, height: 240)\nnotebook.show(p, order: 1)\nnotebook.show(p, order: :other)\n"); command(host, "run_all");
  require(state(host).find("not comparable") != std::string::npos && displays(state(host)) == baseline,
          "incompatible order keys reject the whole new batch");
  command(host, "source", "p = figure(width: 320, height: 240)\nnotebook.show(p, caption: \"first\")\nnotebook.show(p, caption: \"second\")\n42\n"); command(host, "run_all");
  const auto default_order = displays(state(host));
  require(default_order.find("first") < default_order.find("second"), "omitted order retains call order");
  command(host, "source", "p = figure(width: 320, height: 240)\nnotebook.show(p.render(format: :png), caption: \"Rendered PNG\")\n42\n"); command(host, "run_all");
  require(displays(state(host)).find("Rendered PNG") != std::string::npos, "explicit Rendered PNG accepted");
  command(host, "source", "nested_show(figure(width: 320, height: 240))\n42\n"); command(host, "run_all");
  const auto nested = displays(state(host));
  const auto first_nested = nested.find("nested");
  require(first_nested != std::string::npos && nested.find("nested", first_nested + 1) != std::string::npos,
          "ordinary synchronous methods and blocks share the cell's display batch");
  command(host, "source", "q = figure3d(width: 320, height: 240).surface([[0, 1], [1, 0]])\nnotebook.show(q, caption: \"3D\", order: [:surface, 1])\n42\n");
  command(host, "run_all");
  require(displays(state(host)).find("3D") != std::string::npos, "real Figure3D PNG rendering");
  require(displays(state(host)).find("\"plot_scene\":\"\"") != std::string::npos, "3D stays a raster presentation");
  command(host, "source", "p = figure(width: 320, height: 240).line([[0, 0], [1, 1], [2, 4]])\n"
      "notebook.show(p, id: \"loss\", caption: \"first live frame\", throttle_ms: 0)\n"
      "notebook.show(p.view(x: [0, 1], y: [0, 2]), id: \"loss\", caption: \"latest live frame\", throttle_ms: 0)\n42\n");
  command(host, "run_all");
  const auto live = displays(state(host));
  require(live.find("latest live frame") != std::string::npos && live.find("first live frame") == std::string::npos &&
              live.find("\\\"version\\\":2") != std::string::npos,
          "live replacements retain the latest interactive scene: " + state(host).substr(0, 1200));
  command(host, "source", "42\n"); command(host, "run_all");
  require(displays(state(host)) == "\"displays\":[]", "successful empty display clears previous figure");
  command(host, "source",
      "p = figure(width: 800, height: 540, background: graph_paper(style: :amber)).title(\"Viewport regression\").axes(x_label: \"Step\", y_label: \"Loss\")\n"
      "p = p.line([[0, 0], [1, 1], [2, 4], [3, 9], [4, 16]]).vline(2, label: \"x=2\", dy: 8)\n"
      "p = p.annotate([2, 4], \"visible\").annotate([4, 16], \"outside\")\n"
      "q = p.view(x: [1, 3], y: [0, 10])\n"
      "notebook.show(p, caption: \"Original\")\nnotebook.show(q, caption: \"Data view\")\n"
      "p.domain_value == null and q.domain_value == [1, 0, 3, 10] and q.layers.count() == p.layers.count()\n");
  command(host, "run_all");
  const auto views = state(host);
  if (argc == 3) std::ofstream(argv[2]) << views;
  require(views.find("\"result\":\"true\"") != std::string::npos && displays(views).find("Data view") != std::string::npos,
          "view preserves original figure, layers, axes and annotations: " + views.substr(views.size() > 2000 ? views.size() - 2000 : 0));
  require(displays(views).find("\\\"paper\\\":") != std::string::npos &&
              displays(views).find("\\\"rgba\\\":") != std::string::npos,
          "graph paper transports a bounded inert grain tile with its interactive scene");
  command(host, "source", "figure().line([[0, 0], [3, 9]]).view(x: [3, 1])\n"); command(host, "run_all");
  require(state(host).find("maximum must exceed minimum") != std::string::npos, "reversed limits rejected");
  command(host, "source", "figure().view(x: [1])\n"); command(host, "run_all");
  require(state(host).find("minimum, maximum") != std::string::npos, "invalid axis pair rejected");
  command(host, "source", "from notebook.ui import Figure\n"
      "p = figure(width: 320, height: 240).line([[0, 0], [1, 1]])\n"
      "notebook.show(p, id: \"plain\", order: 0)\n"
      "notebook.show(Figure(p, shadow: true, legend: [{name: \"train\", color: \"#a7513f\"}]), id: \"lifted\", order: 1)\n42\n");
  command(host, "run_all");
  const auto styled = displays(state(host));
  require(styled.find("\"shadow\":true") != std::string::npos && styled.find("\"shadow\":false") != std::string::npos,
          "Figure wrapper publishes its host-only shadow property");
  const auto first = styled.find("\"data\":\"");
  const auto next = styled.find("\"data\":\"", first + 8);
  require(first != std::string::npos && next != std::string::npos &&
          styled.substr(first + 8, styled.find('"', first + 8) - first - 8) ==
          styled.substr(next + 8, styled.find('"', next + 8) - next - 8),
          "enabling shadow leaves the exported PNG bytes identical");
  require(styled.find("\\\"version\\\":2") != std::string::npos,
          "Figure wrapper retains the interactive source scene");
  require(styled.find("\\\"legend\\\":[") != std::string::npos,
          "legend is attached to the numerical scene, not published as a separate image");
  command(host, "source", "from notebook.ui import Figure\n"
      "p = figure(width: 640, height: 420).line([[0, 0], [1, 1]])\n"
      "notebook.show(Figure(p, shadow: true, legend: [{name: \"train\", color: \"#a7513f\"}]), id: \"live-scene\", live: true, throttle_ms: 0)\n"
      "p = p.line([[0, 0], [1, 2]], stroke: \"#245b73\")\n"
      "notebook.show(Figure(p, shadow: true, legend: [{name: \"validation\", color: \"#245b73\"}]), id: \"live-scene\", live: true, throttle_ms: 0)\n42\n");
  command(host, "run_all");
  const auto liveScene = displays(state(host));
  require(liveScene.find("\\\"legend\\\":[") != std::string::npos && liveScene.find("validation") != std::string::npos &&
          liveScene.find("\\\"kind\\\":\\\"line\\\"") != std::string::npos &&
          liveScene.find("\"id\":\"live-scene\"") == liveScene.rfind("\"id\":\"live-scene\""),
          "live updates replace one numerical scene while preserving its attached legend");
  command(host, "source", "from notebook.ui import Figure\n"
      "p = figure(width: 320, height: 240).line([[0, 0], [1, 1]])\n"
      "notebook.show(Figure(p.render(format: :png), shadow: true), id: \"live\", throttle_ms: 0)\n"
      "notebook.show(Figure(p.render(format: :png), shadow: false), id: \"live\", throttle_ms: 0)\n42\n");
  command(host, "run_all");
  require(displays(state(host)).find("\"shadow\":true") == std::string::npos &&
          displays(state(host)).find("\"shadow\":false") != std::string::npos,
          "live raster Figure replacement can remove the shadow");
  sputnik_notebook_destroy(host);
  scoped_plot_tests(directory, argv[1]);
  std::filesystem::remove_all(directory);
  std::cout << "notebook plot tests passed\n";
}
