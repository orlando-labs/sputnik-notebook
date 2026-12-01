package test.notebook_remote

from "./notebook_package_catalog_test" import PackageCatalogFixture
from "./notebook_remote_test_support" import check, eventually, document, reserve, close_process, signal, alive?, Harness
from notebook.core.common import digest, command_at
from notebook.core.host import ServiceProcess
import sqlite3
from net.http import Server
from "./notebook_remote_regression_tests" import inputs, config_inputs, actions, durable_restart
from "./notebook_remote_desktop_tests" import desktop_actions, targeted_commands

export main

def equal(left, right, message): check(digest(left) == digest(right), message)

def saved_artifacts(h):
  project = "saved-artifacts"
  route = "/v1/projects/" + project
  doc = document("score = 42\nnotebook.chart_point(\"loss\", 0, 0.25)\nnotebook.images(\"examples\", [{data: [255], width: 1, height: 1, format: :gray}])\nscore\n")
  doc[:sheets][0][:cells].push!({id: "2", kind: "code", mode: "manual", source: "score + 1\n"})
  saved = h.upload(project, doc)
  run = h.start(project, saved[:revision], null, {action: "run_all"})
  check(h.wait_run(run[:run_id])[:state] == "succeeded", "artifact fixture completes")
  heads = h.call("GET", route + "/registry")[:saved_artifacts]
  check(heads.count == 2 and heads.all? |head|: head[:run] == run[:run_id], "successful cells are indexed")
  h.call("POST", route + "/restart", {command_id: SecureRandom.hex(12), sheet_id: "main", runtime_epoch: run[:runtime_epoch]})
  equal(h.call("GET", route + "/registry")[:saved_artifacts], heads, "reset preserves saved artifacts")
  failed = h.start(project, saved[:revision], null, {cell_id: "2"})
  check(h.wait_run(failed[:run_id])[:state] == "failed", "saved locals are not injected into the new runtime")
  equal(h.call("GET", route + "/registry")[:saved_artifacts], heads, "failure preserves last successful cells")
  doc[:sheets][0][:cells][0][:source] = "score = 100\nscore\n"
  saved = h.upload(project, doc, {}, saved[:revision])
  newer = h.start(project, saved[:revision])
  check(h.wait_run(newer[:run_id])[:state] == "succeeded", "source edit runs successfully")
  heads = h.call("GET", route + "/registry")[:saved_artifacts]
  first = heads.find: $it[:cell] == "1"
  second = heads.find: $it[:cell] == "2"
  check(first[:run] == newer[:run_id], "edited cell updates its artifact even when source sync resets evaluation counters")
  check(second[:run] == run[:run_id], "single cell run keeps the other successful artifact")
  h.restart_agent()
  equal(h.call("GET", route + "/registry")[:saved_artifacts], heads, "artifacts survive an agent restart")
  # Simulate upgrading a database that already has immutable run artifacts.
  sqlite3.open(h.root + "/metadata.sqlite") |db|:
    db.exec("DELETE FROM artifact_migrations WHERE id='cell-artifacts-v1'")
    db.execute("DELETE FROM cell_artifact_heads WHERE project=?", params: [project])
  h.restart_agent()
  migrated = h.call("GET", route + "/registry")[:saved_artifacts]
  first = migrated.find: $it[:cell] == "1"
  check(migrated.count == 2 and first[:run] == newer[:run_id], "one-time migration indexes existing successful cell artifacts")
  doc[:retain_cell_results] = false
  saved = h.upload(project, doc, {}, saved[:revision])
  check(h.call("GET", route + "/registry")[:saved_artifacts].empty?, "opt-out clears artifact pointers")
  h.restart_agent()
  doc[:retain_cell_results] = true
  saved = h.upload(project, doc, {}, saved[:revision])
  check(h.call("GET", route + "/registry")[:saved_artifacts].empty?, "reenabling and restarting never revive cleared outputs")
  next = h.start(project, saved[:revision], null, {action: "run_all"})
  check(h.wait_run(next[:run_id])[:state] == "succeeded", "new successful run after opt-out")
  check(h.call("GET", route + "/registry")[:saved_artifacts].count == 2, "new run repopulates artifacts")
  h.delete(project)
  print "PASS saved artifacts: partial runs, source sync, failure, reset, agent restart, migration and opt-out"

def sheet_transfers(h):
  project = "sheet-transfers"
  doc = document("sample[0] + sample[1]\n")
  doc[:version] = 5
  doc[:inputs] = []
  doc[:boards] = []
  doc[:dependencies] = []
  doc[:sheets][0][:cells][0][:mode] = "watch"
  doc[:sheets][0][:imports] = [{name: "sample", sheet: "dataset", cell: "2", "export": "data"}]
  doc[:sheets].push!({id: "dataset", title: "Dataset", cells: [
    {id: "2", kind: "code", mode: "watch", source: "values = [20, 21]\nexport values as data\nvalues.push!(1)\n42\n"}]})
  saved = h.upload(project, doc)
  started = h.start(project, saved[:revision])
  done = h.wait_run(started[:run_id])
  check(done[:state] == "succeeded" and done[:result][:cells][0][:result] == "41", Json.generate(done))
  check(done[:provenance][:sheet_imports].count == 1 and done[:provenance][:sheet_imports][0][:name] == "sample",
    "run history retains the imported value snapshot")
  eventually:
    registry = h.call("GET", "/v1/projects/" + project + "/registry")
    not registry[:runtimes].any? |runtime|: runtime[?:iteration_running]
  removed = Json.parse(Json.generate(doc))
  removed[:sheets] = removed[:sheets].take(1)
  reply = h.request("PUT", "/v1/projects/" + project, {command_id: "remove-source", base_revision: saved[:revision], document: Json.generate(removed), files: {}})
  check(reply[0] == 400, "connected source sheet cannot be deleted")
  h.delete(project)

  project = "sheet-feedback"
  doc = document("a = if notebook.input(\"bootstrap\") then 1 else back + 1\nexport a\na\n")
  doc[:version] = 5
  doc[:inputs] = [{id: "bootstrap", title: "Bootstrap", type: "boolean", default: true}]
  doc[:boards] = []
  doc[:dependencies] = []
  doc[:sheets][0][:cells][0][:mode] = "watch"
  doc[:sheets][0][:cells].push!({id: "3", kind: "code", mode: "watch", source: "back + 100\n"})
  doc[:sheets][0][:imports] = [{name: "back", sheet: "second", cell: "2", "export": "b"}]
  doc[:sheets].push!({id: "second", title: "Second", imports: [
    {name: "forward", sheet: "main", cell: "1", "export": "a"}], cells: [
    {id: "2", kind: "code", mode: "watch", source: "b = forward * 2\nexport b\nb\n"}]})
  saved = h.upload(project, doc)
  started = h.start(project, saved[:revision])
  check(h.wait_run(started[:run_id])[:state] == "succeeded", "cyclic root completes")
  eventually:
    registry = h.call("GET", "/v1/projects/" + project + "/registry")
    main = registry[:runtimes].find: $it[:sheet_id] == "main"
    main and (main[?:iteration_ready] or []).include?("1")
  registry = h.call("GET", "/v1/projects/" + project + "/registry")
  completed = registry[:runs].filter |run|: run[:sheet_id] == "main" and run[:state] == "succeeded"
  latest = h.call("GET", "/v1/runs/" + completed[-1][:id])
  returned = latest[:result][:cells].find |cell|: cell[:id] == "3"
  check(returned[:result] == "102", "cyclic return computes the next cell on the original sheet")
  count = registry[:runs].count
  task.sleep(0.3)
  check(h.call("GET", "/v1/projects/" + project + "/registry")[:runs].count == count, "feedback waits for a manual iteration")
  started = h.start(project, saved[:revision])
  check(h.wait_run(started[:run_id])[:state] == "succeeded", "explicit next iteration completes")
  eventually:
    registry = h.call("GET", "/v1/projects/" + project + "/registry")
    not registry[:runtimes].any? |runtime|: runtime[?:iteration_running]
  h.delete(project)
  print "PASS sheet transfers, prerequisite execution, deletion and manual feedback"

def catalog(h, origin):
  project = "catalog"
  saved, run, _result = h.value(project, "42\n")
  route = "/v1/projects/" + project + "/package-catalog"
  body = {command_id: "catalog-versions", query: "versions", source: "editor-probe"}
  check(h.request("POST", route, body, authenticated: false)[0] == 401, "catalog authentication")
  versions = h.call("POST", route, body)
  check(versions[:package_ref] == "test/editor-probe", "canonical package reference")
  equal(versions[:versions].map: $it[:version], ["3.0.0", "2.0.0-rc.1", "1.1.0", "1.0.0", "0.9.0"], "ordered versions")
  builds = h.call("POST", route, {command_id: "catalog-variants", query: "variants", source: "test/editor-probe@1.0.0"})
  check(builds[:recommended_variant] == "source", "portable variant recommendation")
  builds[:artifacts].each |artifact|:
    check(artifact[:host_selection][:compatible] == (artifact[:variant] == "source"), "execution-host compatibility")
    equal(artifact[:runtime_grants], ["fs.read=/package-fixture"], "catalog preserves the declared grant target")
  check(["macos", "linux"].include?(builds[:host][:os]), "catalog reports execution host")
  ["install", "--help", "missing"].each |value|:
    query = if value == "install" then "install" else "versions"
    reply = h.request("POST", route, {query: query, source: value})
    check(reply[0] == (if value == "missing" then 422 else 400), "catalog rejects invalid requests")
    check(reply[1][:error] == "Package 'missing' was not found in the registry.", "remote catalog preserves the missing package message") if value == "missing"
  inventory = h.call("GET", "/v1/projects/" + project + "/dependencies")
  check(inventory[:packages].empty? and inventory[:jobs].empty?, "catalog never installs")
  again = h.start(project, saved[:revision])
  check(h.wait_run(again[:run_id])[:state] == "succeeded", "worker remains usable")
  check(again[:runtime_epoch] == run[:runtime_epoch], "catalog never retires execution runtime")
  # Exercise the real native CLI adapter too.
  request = h.directory + "/catalog-request.json"
  fs.atomic_write_text(request, Json.generate({command_id: "cli-catalog", query: "variants", source: "test/editor-probe@1.0.0"}))
  checked = system.command(h.args[:core], "--mode", "cli", "--url", "http://127.0.0.1:" + h.port.to_str,
    "--token-file", h.root + "/token", "--command", "package_catalog", "--project", project, "--request-file", request).capture(timeout: 30.0)
  check(checked.success? and Json.parse(checked.stdout.to_str)[:recommended_variant] == "source", "native CLI catalog")
  # The desktop's local helper must preserve API messages across the native boundary.
  local = h.directory + "/local.sputnikbook"
  fs.mkdir_p(local)
  fs.atomic_write_text(local + "/project.json", Json.generate(document()))
  arguments = ["--mode", "dependencies", "--directory", local, "--command", "catalog",
    "--sputnik", h.args[:compiler], "--request-file", request]
  [{query: "versions", source: "missing"}, {query: "install", source: "editor-probe"}].each |params|:
    fs.atomic_write_text(request, Json.generate(params))
    checked = system.command(h.args[:core], *arguments, "--json-errors", env: {SPUTNIK_PKG_REGISTRY: origin, SPUTNIK_PKG_CREDENTIALS: ""}).capture(timeout: 30.0, check: false)
    check(checked.success? and checked.stderr.to_str == "", "local helper returns structured errors")
    error = Json.parse(checked.stdout.to_str)[:remote_error]
    missing = params[:source] == "missing"
    check(error[:status] == (if missing then 422 else 400), "local helper preserves API status")
    check(error[:message] == (if missing then "Package 'missing' was not found in the registry." else "unsupported package query"), "local helper preserves API message")
  checked = system.command(h.args[:core], *arguments).capture(timeout: 30.0, check: false)
  check(not checked.success? and checked.stderr.to_str.contains?("unsupported package query") and not checked.stderr.to_str.contains?("<instance"), "plain helper errors preserve their text")
  h.delete(project)
  print "PASS package catalog: authentication, versions, compatibility, CLI, no installation or worker retirement"

def snapshots(h):
  project = "snapshots"
  doc = document("answer()\n")
  doc[:modules] = [{id: "helpers", path: "modules/helpers.s"}]
  doc[:auto_imports] = ["helpers"]
  files = {"modules/helpers.s": Base64.encode("package helpers\nexport answer\ndef answer(): 42\n".bytes)}
  saved = h.upload(project, doc, files, null, "save")
  equal(h.upload(project, doc, files, null, "save"), saved, "snapshot receipt")
  check(h.request("GET", "/v1/projects/" + project, authenticated: false)[0] == 401, "HTTP authentication")
  check(h.request("PUT", "/v1/projects/" + project, {command_id: "conflict", base_revision: "missing", document: Json.generate(doc), files: files})[0] == 409, "snapshot conflict")
  rejected = h.request("PUT", "/v1/projects/" + project, {command_id: "unsafe", base_revision: saved[:revision], document: Json.generate(doc), files: {"../escape.s": Base64.encode("bad".bytes)}})
  check(rejected[0] == 400, "snapshot traversal")
  run = h.start(project, saved[:revision], "run")
  equal(h.start(project, saved[:revision], "run"), run, "run receipt")
  done = h.wait_run(run[:run_id])
  check(done[:state] == "succeeded" and done[:result][:cells][0][:result] == "42", "bundled module execution")
  receipt = h.call("GET", "/v1/projects/" + project + "/commands/run")
  check(receipt[:response][:run_id] == run[:run_id], "lost-response reattachment")
  registry = h.call("GET", "/v1/projects/" + project + "/registry")
  check(registry[:runs].count == 1, "receipt does not duplicate work")
  snapshot = h.call("GET", "/v1/projects/" + project + "/revisions/" + saved[:revision] + "/document")
  check(Json.generate(snapshot).contains?("сохранить"), "snapshot retains opaque Unicode metadata")
  presentation = h.request("GET", "/v1/runs/" + run[:run_id] + "/presentation", binary: true)
  check(presentation[0] == 200 and presentation[1].count > 0, "terminal presentation download")
  h.restart_gateway()
  check(h.call("GET", "/v1/runs/" + run[:run_id])[:state] == "succeeded", "gateway restart preserves run")
  h.restart_agent()
  check(h.call("GET", "/v1/projects/" + project)[:head] == saved[:revision], "agent restart preserves snapshot")
  check(h.call("GET", "/v1/runs/" + run[:run_id])[:state] == "succeeded", "agent restart preserves history")
  h.delete(project)
  print "PASS snapshots: opaque data, modules, conflicts, traversal, receipts, presentation, reconnect and restart"

def execution(h):
  sources = [
    "raise ValueError(\"null coalescing\") unless [false ?? (1 // 0), null ?? 7, false or 7, 0 or 7] == [false, 7, 7, 0]\n42\n",
    "callback = &print\ncopied = &callback\nvalue = copied\nraise ValueError(\"reference\") unless value == null and (&callback) == (&print)\n42\n",
    "raise ValueError(\"membership\") unless 2 in [1, 2, 3]\n42\n",
    "raise ValueError(\"Unicode regexp\") unless r\"\\Aя+\\z\"i ~= \"ЯЯ\"\n42\n",
    "from system import cmd\ncommand = cmd\"/usr/bin/printf literal\"\nraise ValueError(\"argv\") unless command.argv == [\"/usr/bin/printf\", \"literal\"]\n42\n"
  ]
  sources.each_with_index |source, index|:
    project = "language_" + index.to_str
    h.value(project, source)
    h.delete(project)
  project = "live_heap"
  first = h.upload(project, document("import task\ntask.sleep(700)\n42\n"))
  run = h.start(project, first[:revision])
  h.wait_run(run[:run_id], "running")
  next_revision = h.upload(project, document("84\n"), {}, first[:revision])
  previous = h.wait_run(run[:run_id])
  check(previous[:result][:cells][0][:result] == "42", "accepted run keeps its frozen source")
  again = h.start(project, next_revision[:revision])
  result = h.wait_run(again[:run_id])
  check(result[:state] == "succeeded" and result[:result][:cells][0][:result] == "84", "next run sees edited source")
  check(again[:runtime_epoch] == run[:runtime_epoch], "edit retains live runtime")
  reset = h.call("POST", "/v1/projects/" + project + "/restart", {command_id: "restart", sheet_id: "main", runtime_epoch: again[:runtime_epoch]})
  after = h.start(project, next_revision[:revision])
  check(h.wait_run(after[:run_id])[:state] == "succeeded", "restarted runtime executes current revision")
  check(after[:runtime_epoch] != again[:runtime_epoch], "restart changes epoch")
  h.delete(project)
  print "PASS execution: function references, membership, Unicode, command argv, live heap and explicit restart"

def cancellation(h):
  project = "cancel"
  saved = h.upload(project, document("import task\ntask.sleep(60000)\n42\n"))
  run = h.start(project, saved[:revision])
  h.wait_run(run[:run_id], "running")
  route = "/v1/runs/" + run[:run_id] + "/stop"
  check(h.request("POST", route, {command_id: "stale-stop", runtime_epoch: "stale", force: true})[0] == 409, "stale stop epoch")
  h.call("POST", route, {command_id: "stop", runtime_epoch: run[:runtime_epoch], force: false})
  check(["cancelled", "force-stopped"].include?(h.wait_run(run[:run_id])[:state]), "cooperative cancellation")
  h.call("POST", "/v1/projects/" + project + "/restart", {command_id: "reset", sheet_id: "main", runtime_epoch: run[:runtime_epoch]})
  run = h.start(project, saved[:revision])
  h.wait_run(run[:run_id], "running")
  h.call("POST", "/v1/runs/" + run[:run_id] + "/stop", {command_id: "force", runtime_epoch: run[:runtime_epoch], force: true})
  check(h.wait_run(run[:run_id])[:state] == "force-stopped", "forced cancellation")
  h.delete(project)
  project = "owner_deleted"
  saved = h.upload(project, document("import task\ntask.sleep(60000)\n42\n"))
  run = h.start(project, saved[:revision])
  h.wait_run(run[:run_id], "running")
  h.delete(project)
  check(["cancelled", "force-stopped", "interrupted"].include?(h.wait_run(run[:run_id])[:state]), "owner deletion stops work")
  check(h.request("POST", "/v1/projects/" + project + "/runs", {command_id: "resurrect", revision: saved[:revision], sheet_id: "main", cell_id: "1"})[0] == 409, "deleted owner cannot be reused")
  print "PASS cancellation: stale epoch, cooperative stop, force stop and owner retirement"

def portable_packages(h):
  project = "portable-packages"
  book = h.directory + "/portable.sputnikbook"
  version = book + "/packages/test/editor-probe/1.0.0"
  source = book + "/packages/authored"
  foreign = h.directory + "/other-machine-package"
  fs.mkdir_p(version)
  fs.mkdir_p(source)
  fs.mkdir_p(foreign)
  fs.atomic_write_text(foreign + "/native-library", "machine-specific bytes")
  fs.atomic_write_text(source + "/library.s", "package library\n")
  fs.atomic_write_text(book + "/project.json", Json.generate(document("from editor_probe import answer\nanswer()\n")))
  permissions = Json.generate({version: 1, workers: {"@book": ["time.now=*"], "sheet:main": ["fs.read=/old-host/models"]}})
  fs.atomic_write_text(book + "/permissions.json", permissions)
  fs.atomic_write_text(book + "/packages/imports.index", "test/editor-probe\teditor_probe\ttest.editor_probe\n")
  system.command("/bin/ln", "-s", foreign, version + "/macos-aarch64-prebuilt-runtime").run()
  system.command("/bin/ln", "-s", foreign + "/missing", version + "/source").run()
  request = h.directory + "/portable-request.json"
  cli = ["--mode", "cli", "--url", "http://127.0.0.1:" + h.port.to_str, "--token-file", h.root + "/token",
    "--project", project, "--directory", book, "--request-file", request]
  system.command(h.args[:core], *cli, "--command", "prepare").capture(timeout: 20.0)
  files = Json.parse(fs.read_text(request))[:files]
  equal(files.keys.sorted, ["packages/authored/library.s", "packages/dependencies.index", "packages/imports.index", "permissions.json"],
    "prepared snapshot carries dependency inputs and excludes host builds")
  check(files["packages/dependencies.index"] == Base64.encode("test/editor-probe\t1.0.0\n".bytes), "retain name and version across linked variants")
  check(files["permissions.json"] == Base64.encode(permissions.bytes), "handoff carries permission requests")
  check(not fs.exists?(book + "/packages/dependencies.index"), "preparing leaves the source book untouched")
  system.command("/bin/ln", "-s", foreign + "/native-library", source + "/outside.s").run()
  rejected = system.command(h.args[:core], *cli, "--command", "prepare", "--json-errors").capture(timeout: 20.0)
  error = Json.parse(rejected.stdout.to_str)[:remote_error]
  check(error[:status] == 400 and error[:message].contains?("packages/authored/outside.s"), "reject an authored symlink under packages")
  saved = Json.parse(system.command(h.args[:core], *cli, "--command", "upload_prepared").capture(timeout: 20.0).stdout.to_str)
  settings = h.call("GET", "/v1/projects/" + project + "/worker-settings/main")
  equal(settings[:grants], [], "uploading permission requests never authorizes execution")
  route = "/v1/projects/" + project + "/dependencies"
  missing = h.call("GET", route)[:packages]
  check(missing.count == 1 and missing[0][:missing] and missing[0][:name] == "test/editor-probe" and missing[0][:version] == "1.0.0",
    "the target server returns the missing release")
  builds = h.call("POST", "/v1/projects/" + project + "/package-catalog", {query: "variants", source: "test/editor-probe@1.0.0"})
  check(builds[:recommended_variant] == "source", "the server resolves its own build for the release")
  job = h.call("POST", route, {command_id: "resolve-package", action: "install_sputnik", source: "test/editor-probe",
    version: "1.0.0", variant: builds[:recommended_variant]})
  terminal = eventually:
    value = h.call("GET", route + "/" + job[:id])
    value unless ["queued", "running"].include?(value[:state])
  check(terminal[:state] == "succeeded", Json.generate(terminal))
  installed = h.call("GET", route)[:packages]
  check(installed.count == 1 and not installed[0][?:missing] and installed[0][:variant] == "source", "resolved build satisfies the dependency")
  equal(installed[0][?:runtime_grants], ["fs.read=/package-fixture"], "restored inventory exposes required package grants for bulk review: " + Json.generate(installed))
  done = h.wait_run(h.start(project, saved[:revision])[:run_id])
  check(done[:state] == "succeeded" and done[:result][:cells][0][:result] == "42", Json.generate(done))
  h.delete(project)
  print "PASS portable packages: snapshot, target resolution, installation and execution"

def dependencies(h, fixture):
  project = "packages"
  saved = h.upload(project, document("from editor_probe import answer\nanswer()\n"))
  route = "/v1/projects/" + project + "/dependencies"
  body = {command_id: "install", action: "install_sputnik", source: "editor-probe", version: "1.0.0", variant: "source"}
  job = h.call("POST", route, body)
  equal(h.call("POST", route, body), job, "install receipt")
  installed = eventually:
    value = h.call("GET", route + "/" + job[:id])
    value unless ["queued", "running"].include?(value[:state])
  check(installed[:state] == "succeeded", Json.generate(installed))
  inventory = h.call("GET", route)[:packages]
  check(inventory.count == 1 and inventory[0][:version] == "1.0.0", "exact registry installation")
  check(inventory[0][:display_name] == "editor-probe" and inventory[0][:scope] == "shared" and fs.metadata(inventory[0][:directory]).symlink?, "book holds a shared package reference with a short display name")
  catalog = h.call("POST", "/v1/projects/" + project + "/package-catalog", {query: "variants", source: "editor-probe@1.0.0"})
  cached = catalog[:artifacts].find |item|: item[:variant] == "source" and item[:shared_installed]
  check(cached != null, "catalog marks the installed shared build")
  foreign = h.directory + "/foreign-package"
  fs.mkdir_p(foreign)
  fs.atomic_write_text(foreign + "/modules.index", "sputnik.package.index.v2\nevil/private\n1.0.0\n" + inventory[0][:digest] + "\nsource\nevil.private\n")
  foreign_link = h.root + "/projects/" + project + "/packages/foreign"
  system.command("/bin/ln", "-s", foreign, foreign_link).run()
  try: check(h.call("GET", route)[:packages].count == 1, "inventory follows shared references but never an arbitrary symlink outside the package store")
  ensure: fs.remove(foreign_link)
  run = h.start(project, saved[:revision])
  done = h.wait_run(run[:run_id])
  check(done[:state] == "succeeded" and done[:result][:cells][0][:result] == "42", "installed worker import")
  other = "packages-other"
  other_saved = h.upload(other, document("from editor_probe import answer\nanswer()\n"))
  downloads = fixture.downloads.count
  second_route = "/v1/projects/" + other + "/dependencies"
  second = h.call("POST", second_route, body.merge({command_id: "install-other", source: "test/editor-probe"}))
  reused = eventually:
    value = h.call("GET", second_route + "/" + second[:id])
    value unless ["queued", "running"].include?(value[:state])
  check(reused[:state] == "succeeded" and fixture.downloads.count == downloads, "second book reuses verified installation without downloading")
  local_project = "packages-local"
  local_saved = h.upload(local_project, document("from editor_probe import answer\nanswer()\n"))
  local_route = "/v1/projects/" + local_project + "/dependencies"
  local_job = h.call("POST", local_route, body.merge({command_id: "install-private", scope: "local"}))
  copied = eventually:
    value = h.call("GET", local_route + "/" + local_job[:id])
    value unless ["queued", "running"].include?(value[:state])
  check(copied[:state] == "succeeded" and fixture.downloads.count == downloads + 1, Json.generate(copied))
  private_package = h.call("GET", local_route)[:packages][0]
  check(private_package[:scope] == "local" and not fs.metadata(private_package[:directory]).symlink?, "notebook-only install keeps a private copy")
  check(fs.metadata(inventory[0][:directory]).symlink?, "notebook-only install leaves other shared references intact")
  local_run = h.wait_run(h.start(local_project, local_saved[:revision])[:run_id])
  check(local_run[:state] == "succeeded" and local_run[:result][:cells][0][:result] == "42", "notebook-only package resolves in its worker")
  h.delete(local_project)
  removed = h.call("POST", route, {command_id: "remove", action: "remove_sputnik", source: "test/editor-probe"})
  terminal = eventually:
    value = h.call("GET", route + "/" + removed[:id])
    value unless ["queued", "running"].include?(value[:state])
  check(terminal[:state] == "succeeded" and h.call("GET", route)[:packages].empty?, "remove installation")
  registry = h.call("GET", "/v1/projects/" + project + "/registry")
  check(registry[:reset_epochs].include?(run[:runtime_epoch]), "dependency changes retire runtime")
  other_run = h.start(other, other_saved[:revision])
  other_result = h.wait_run(other_run[:run_id])
  check(other_result[:state] == "succeeded" and other_result[:result][:cells][0][:result] == "42", "removing a book reference preserves another book's short import")
  missing = h.start(project, saved[:revision])
  missing_result = h.wait_run(missing[:run_id])
  check(missing_result[:state] == "failed", "the removed package can no longer be imported")
  error = missing_result[:result][:environment_error]
  check(error.contains?("Cannot import module 'editor_probe': module is not available in this notebook.") and not error.contains?(h.root),
    "missing import identifies the unavailable module without server paths: " + error)
  damaged = "packages-damaged-cache"
  h.upload(damaged)
  other_inventory = h.call("GET", second_route)[:packages]
  archive = fs.entries(other_inventory[0][:directory]).find: $it.to_str.ends_with?(".sputnikpkg")
  original = fs.read_bytes(archive)
  try:
    # A different valid archive must not be trusted using the old index hash.
    fs.atomic_write_bytes(archive, fixture.archive("1.1.0"))
    rejected = h.call("POST", "/v1/projects/" + damaged + "/dependencies", body.merge({command_id: "damaged-cache"}))
    rejected_job = eventually:
      value = h.call("GET", "/v1/projects/" + damaged + "/dependencies/" + rejected[:id])
      value unless ["queued", "running"].include?(value[:state])
    check(rejected_job[:state] == "failed" and rejected_job[:error].contains?("failed verification"), "reuse verifies actual archive identity and digest instead of trusting the cached index")
  ensure: fs.atomic_write_bytes(archive, original)
  h.delete(damaged)
  h.delete(other)
  h.delete(project)
  print "PASS dependencies: registry install, receipts, isolated worker import, removal and runtime retirement"

def grants(h):
  project = "grants"
  saved = h.upload(project, document("from system import cmd\ncmd\"/usr/bin/printf allowed\".output\n"))
  run = h.start(project, saved[:revision])
  check(h.wait_run(run[:run_id])[:state] == "failed", "spawn is denied without grant")
  route = "/v1/projects/" + project + "/worker-settings/main"
  state = h.call("GET", route)
  h.call("PUT", route, {command_id: "grant", grants: ["process.spawn=/usr/bin/printf"], base_version: state[:version], runtime_epoch: run[:runtime_epoch]})
  check(h.request("PUT", route, {command_id: "stale", grants: [], base_version: state[:version], runtime_epoch: null})[0] == 409, "stale settings")
  run = h.start(project, saved[:revision])
  check(h.wait_run(run[:run_id])[:state] == "succeeded", "scoped spawn grant")
  h.restart_agent()
  check(h.call("GET", route)[:grants] == ["process.spawn=/usr/bin/printf"], "grants persist across restart")
  h.delete(project)
  print "PASS worker settings: deny, scoped grant, stale version and durable settings"

def book_grants(h):
  project = "book-grants"
  source = "from system import cmd\ncmd\"/usr/bin/printf inherited\".output\n"
  doc = document(source)
  saved = h.upload(project, doc)
  route = "/v1/projects/" + project + "/book-worker-settings"
  sheet_route = "/v1/projects/" + project + "/worker-settings/main"
  state = h.call("GET", sheet_route)
  h.call("PUT", sheet_route, {command_id: "own-grants", grants: ["time.now=*"], base_version: state[:version], runtime_epoch: null})
  state = h.call("GET", route)
  body = {command_id: "book-grant", grants: ["process.spawn=/usr/bin/printf"], base_version: state[:version]}
  check(h.request("PUT", route, body, authenticated: false)[0] == 401, "book permissions require authentication")
  changed = h.call("PUT", route, body)
  equal(h.call("PUT", route, body), changed, "book permission command is idempotent")
  check(h.request("PUT", route, body.merge({command_id: "stale-book-grant", grants: []}))[0] == 409, "stale book permission version")
  effective = h.call("GET", sheet_route)
  equal(effective[:own_grants], ["time.now=*"], "book permissions preserve individual grants")
  equal(effective[:inherited_grants], body[:grants], "sheet reports inherited book permissions")
  run = h.start(project, saved[:revision])
  check(h.wait_run(run[:run_id])[:state] == "succeeded", "existing sheet executes with inherited permissions")
  doc[:sheets].push!({id: "future", title: "Future", cells: [{id: "2", kind: "code", source: source, mode: "manual"}]})
  saved = h.upload(project, doc, {}, saved[:revision])
  run = h.start(project, saved[:revision], null, {sheet_id: "future", cell_id: "2"})
  check(h.wait_run(run[:run_id])[:state] == "succeeded", "future sheet executes with inherited permissions")
  h.restart_agent()
  equal(h.call("GET", route)[:grants], body[:grants], "book permissions survive agent restart")
  effective = h.call("GET", "/v1/projects/" + project + "/worker-settings/future")
  equal(effective[:own_grants], [], "future sheet has no copied explicit grants")
  # Updating its own policy must not make inherited grants permanent.
  h.call("PUT", "/v1/projects/" + project + "/worker-settings/future", {command_id: "own-future", grants: [], base_version: effective[:version], runtime_epoch: effective[:runtime_epoch]})
  state = h.call("GET", route)
  h.call("PUT", route, {command_id: "revoke-book-grant", grants: [], base_version: state[:version]})
  run = h.start(project, saved[:revision], null, {sheet_id: "future", cell_id: "2"})
  check(h.wait_run(run[:run_id])[:state] == "failed", "revoking book grants removes access from future sheets")
  equal(h.call("GET", sheet_route)[:grants], ["time.now=*"], "revocation preserves unrelated individual grants")
  checked = system.command(h.args[:core], "--mode", "cli", "--url", "http://127.0.0.1:" + h.port.to_str,
    "--token-file", h.root + "/token", "--command", "book_worker_settings", "--project", project).capture(timeout: 30.0)
  check(checked.success? and Json.parse(checked.stdout.to_str)[:grants].empty?, "native CLI reads notebook permissions")
  request = h.directory + "/book-worker-settings.json"
  state = h.call("GET", route)
  fs.atomic_write_text(request, Json.generate({command_id: "cli-book-grants", base_version: state[:version], grants: body[:grants]}))
  checked = system.command(h.args[:core], "--mode", "cli", "--url", "http://127.0.0.1:" + h.port.to_str,
    "--token-file", h.root + "/token", "--command", "configure_book_worker", "--project", project, "--request-file", request).capture(timeout: 30.0)
  check(checked.success? and h.call("GET", route)[:grants] == body[:grants], "native CLI writes persistent notebook permissions")
  h.delete(project)
  print "PASS notebook permissions: existing and future workers, preservation, receipts, stale versions, restart, revocation and CLI"

def interrupted(h):
  project = "interrupted"
  saved = h.upload(project, document("import task\ntask.sleep(60000)\n42\n"))
  run = h.start(project, saved[:revision], "once")
  h.wait_run(run[:run_id], "running")
  signal(h.agent, "KILL")
  eventually: not h.agent.running?
  h.restart_agent()
  done = h.wait_run(run[:run_id])
  check(done[:state] == "interrupted" and done[:error].contains?("not replayed"), "agent loss is interrupted without replay")
  check(h.start(project, saved[:revision], "once")[:run_id] == run[:run_id], "receipt survives interruption")
  h.delete(project)
  print "PASS agent failure: interrupted durable run, no replay and preserved receipt"

def serve_tests(args, root):
  h = Harness(args, root + "/lifecycle", serve: true, host: "0.0.0.0")
  try:
    saved, run, _result = h.value("serve", "40 + 2\n")
    check(h.request("GET", "/v1/health", authenticated: false)[0] == 401, "serve authentication")
    token = h.token
    agent = h.call("GET", "/v1/health")[:agent_pid]
    registry = h.call("GET", "/v1/projects/serve/registry")
    worker = registry[:runtimes].filter: $it[?:worker_pid] .first[:worker_pid]
    h.restart_agent()
    check(h.token == token and h.call("GET", "/v1/runs/" + run[:run_id])[:state] == "succeeded", "serve restart token and history")
    eventually: not alive?(agent) and not alive?(worker)
    duplicate = h.spawn("serve")
    try:
      eventually: not duplicate.running?
      check(h.agent.running? and h.call("GET", "/v1/health")[:agent_pid] != agent, "second service cannot adopt running agent")
    ensure: close_process(duplicate)
    agent = h.call("GET", "/v1/health")[:agent_pid]
    system.command("/bin/sh", "-c", "kill -KILL \"$1\"", "kill", agent.to_str).run()
    eventually: not h.agent.running?
    h.restart_agent()
    h.delete("serve")
  ensure: h.close!()
  occupied = Server(host: "0.0.0.0", port: 0, workers: 1, reuse_addr: false)
  occupied_port = occupied.port
  check(occupied_port > 0, "exclusive listener has an assigned port")
  process = ServiceProcess(args[:core], ["--mode", "serve", "--host", "0.0.0.0", "--port", occupied_port.to_str,
    "--root", root + "/bind-failure/new/state", "--worker", args[:worker], "--sputnik", args[:compiler]])
  try: eventually: not process.running?
  ensure:
    close_process(process)
    occupied.close!()
  retry = Harness(args, root + "/bind-failure", serve: true, port: occupied_port)
  retry.close!()
  print "PASS serve: SIGTERM cleanup, durable restart, duplicate ownership, agent failure and bind failure"

def command_test(root):
  directory = root + "/space ; $(touch SHOULD_NOT_EXIST) ' quoted"
  fs.mkdir_p(directory)
  literal = "literal $(touch ALSO_NOT_CREATED); \"quotes\""
  result = command_at(directory, "/bin/sh", ["-c", "printf '%s\\n%s\\n' \"$PWD\" \"$1\"", "child", literal], {LAUNCHER_TEST: "literal"}).capture(timeout: 10.0)
  check(result.stdout.to_str == directory + "\n" + literal + "\n", "literal cwd and argv")
  environment = command_at(directory, "/bin/sh", ["-c", "printf %s \"$LAUNCHER_TEST\""], {LAUNCHER_TEST: literal}).capture(timeout: 10.0)
  check(environment.stdout.to_str == literal, "literal environment")
  failed = command_at(directory + "/missing", "/usr/bin/printf", ["must not run"]).capture(timeout: 10.0, check: false)
  check(not failed.success? and not failed.stdout.to_str.contains?("must not run"), "missing cwd never runs command")
  check(not fs.exists?(directory + "/SHOULD_NOT_EXIST") and not fs.exists?(directory + "/ALSO_NOT_CREATED"), "no shell expansion")
  print "PASS command launcher: literal cwd, argv, environment and missing-directory rejection"

def main():
  parser = ArgParser()
  parser.arg("--core", required: true)
  parser.arg("--worker", required: true)
  parser.arg("--compiler", required: true)
  parser.arg("--root", required: true)
  parser.arg("--mode", default: "remote", choices: ["remote", "serve", "catalog", "catalog-ui", "command", "restart", "desktop-actions", "grants", "transfers", "artifacts", "handoff", "language", "config"])
  parser.arg("--ui-test")
  args = parser.parse_or_raise
  root = args[:root]
  fs.mkdir_p(root)
  if args[:mode] == "config":
    h = Harness(args, root + "/config")
    try: config_inputs(h)
    ensure: h.close!()
    return 0
  if args[:mode] == "language":
    h = Harness(args, root + "/language")
    try: execution(h)
    ensure: h.close!()
    return 0
  if args[:mode] == "artifacts":
    h = Harness(args, root + "/artifacts")
    try:
      saved_artifacts(h)
      if args[?:ui_test]:
        result = system.command(args[:ui_test], "--remote-saved-results", "--core", args[:core], "--url", "http://127.0.0.1:" + h.port.to_str, "--token", h.root + "/token").capture(timeout: 120.0, check: false)
        print result.stdout.to_str
        print result.stderr.to_str unless result.stderr.empty?
        check(result.success?, "Swift remote saved artifacts regression failed")
    ensure: h.close!()
    return 0
  if args[:mode] == "transfers":
    h = Harness(args, root + "/transfers")
    try: sheet_transfers(h)
    ensure: h.close!()
    return 0
  if args[:mode] == "desktop-actions":
    desktop_actions(args, root)
    return 0
  if args[:mode] == "command":
    command_test(root)
    return 0
  if args[:mode] == "serve":
    serve_tests(args, root)
    return 0
  if args[:mode] == "restart":
    h = Harness(args, root + "/restart")
    try: durable_restart(h)
    ensure: h.close!()
    return 0
  if args[:mode] == "grants":
    h = Harness(args, root + "/grants")
    try:
      grants(h)
      book_grants(h)
    ensure: h.close!()
    return 0
  fixture = PackageCatalogFixture(args[:compiler], root + "/registry")
  try:
    if args[:mode] == "catalog-ui":
      checked = system.command(args[:ui_test], args[:core], env: {SPUTNIK_PKG_REGISTRY: fixture.origin, SPUTNIK_TEST_PACKAGE_CATALOG: "1", SPUTNIK_PKG_CREDENTIALS: ""}).capture(timeout: 180.0, check: false)
      check(checked.success?, checked.stdout.to_str + checked.stderr.to_str)
      equal(fixture.downloads, ["1.0.0", "1.1.0"], "editor downloads only the selected installation and its confirmed update")
      print checked.stdout.to_str
    else:
      h = Harness(args, root + "/remote", fixture.origin)
      try:
        catalog(h, fixture.origin)
        if args[:mode] == "handoff":
          portable_packages(h)
          if args[?:ui_test]:
            checked = system.command(args[:ui_test], args[:core], env: {SPUTNIK_TEST_PERMISSION_HANDOFF: "1", SPUTNIK_TEST_PERMISSION_URL: "http://127.0.0.1:" + h.port.to_str, SPUTNIK_TEST_PERMISSION_TOKEN: h.root + "/token"}).capture(timeout: 180.0, check: false)
            check(checked.success?, checked.stdout.to_str + checked.stderr.to_str)
            print checked.stdout.to_str
        elif args[:mode] != "catalog":
          snapshots(h)
          execution(h)
          cancellation(h)
          dependencies(h, fixture)
          portable_packages(h)
          grants(h)
          book_grants(h)
          inputs(h)
          config_inputs(h)
          actions(h)
          durable_restart(h)
          targeted_commands(h)
          interrupted(h)
      ensure: h.close!()
  ensure: fixture.close!()
  print "PASS native Sputnik remote integration"
  0
