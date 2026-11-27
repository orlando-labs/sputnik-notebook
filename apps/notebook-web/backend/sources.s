package sources

from notebook.core.common import decode
from notebook.core.package_index import package_requirements_index
from notebook.core.host import book_text, book_pack, book_base64?
from models import InvalidInput, NotFound, WebError
from permissions import permission_requests

export Sources, member_path, revision_id, command_id, apply_changes, file_bytes, check_guest_base64

def command_id(value):
  raise InvalidInput("Invalid command ID.") unless Str === value and value.length > 0 and value.length <= 128 and value.chars.all? |c|:
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-".contains?(c)
  value

def revision_id(value):
  raise InvalidInput("Invalid notebook revision.") unless Str === value and value.length == 64 and value.chars.all? |c|: "abcdef0123456789".contains?(c)
  value

def member_path(value):
  raise InvalidInput("Invalid project file path.") unless Str === value and value.bytes.count > 0 and value.bytes.count <= 1024
  invalid = value.starts_with?("/") or value.ends_with?("/") or value.downcase == "project.json" or value.contains?("\\") or value.contains?(":")
  invalid = invalid or value.chars.any? |c|: c.bytes[0] < 32 or c.bytes[0] == 127
  invalid = invalid or value.split("/").any? |part|: ["", ".", ".."].include?(part)
  raise InvalidInput("Use a relative project file path without traversal or control characters.") if invalid
  value

def file_bytes(value):
  raise InvalidInput("Invalid file encoding.") unless Str === value and book_base64?(value)
  Base64.decode(value)

def check_guest_file(size):
  raise WebError(413, "public_file_too_large", "The public demo accepts files up to 256 KiB each.") if size > 262144

def check_guest_base64(data):
  padding = if data.ends_with?("==") then 2 else if data.ends_with?("=") then 1 else 0
  check_guest_file(data.bytes.count // 4 * 3 - padding)

def apply_changes(original, changes, guest: false):
  # A move can replace every member, with a deletion and an addition per file.
  raise InvalidInput("Invalid project file changes.") unless Map === changes and changes.count <= 4096
  files = {}
  uploaded = 0
  original.each |path, data|:
    files[path] = data
  changes.each |path, change|:
    member_path(path)
    raise InvalidInput("Notebook permission requests are maintained automatically.") if path == "permissions.json"
    if change == null:
      raise NotFound() unless files[?path]
      files.delete!(path)
    else:
      raise InvalidInput("Invalid file content.") unless Map === change and change.keys.all? |key|: ["encoding", "data"].include?(key.to_str)
      raise InvalidInput("Invalid file content.") unless Str === change[?:data] and ["utf8", "base64"].include?(change[?:encoding])
      check_guest_base64(change[:data]) if guest and change[:encoding] == "base64"
      bytes = null
      try: bytes = if change[:encoding] == "utf8" then change[:data].bytes else file_bytes(change[:data])
      rescue Exception: raise InvalidInput("Invalid file encoding.")
      limit = if change[:encoding] == "utf8" then 1048576 else 16777216
      raise WebError(413, "file_too_large", "Text files are limited to 1 MiB; binary members to 16 MiB.") if bytes.count > limit
      if guest:
        check_guest_file(bytes.count)
        uploaded += bytes.count
        raise WebError(413, "public_upload_too_large", "The public demo accepts up to 1 MiB of file changes per save or draft export.") if uploaded > 1048576
      files[path] = Base64.encode(bytes)
  raise WebError(413, "bundle_too_large", "A notebook accepts up to 2048 files and 64 MiB of bundled data.") if files.count > 2048
  names = files.keys.map: $it.downcase
  raise InvalidInput("Project file paths must be unique without case differences.") unless names.uniq.count == names.count
  names.each |name|:
    parts = name.split("/")
    prefix = ""
    parts.take(parts.count - 1).each |part|:
      prefix = if prefix == "" then part else prefix + "/" + part
      raise InvalidInput("A file cannot also contain other files.") if names.include?(prefix)
  files

class Sources:
  def init(@catalog, @notebooks)

  def snapshot(current, id, revision):
    project = @catalog.require_project(current, id)
    @notebooks.call("revision.get", {project_id: project[:core_project_id], revision: revision_id(revision)})

  def index(current, id, revision):
    source = snapshot(current, id, revision)
    document = decode(source[:document])
    paths = source[:files].keys.filter: $it != "permissions.json"
    entries = paths.sorted.map |path|:
      bytes = Base64.decode(source[:files][path])
      linked = (document[?:modules] or []).find: $it[:path] == path
      kind = if linked then "module" else if ["requirements.txt", "requirements.lock", "Gemfile", "Gemfile.lock"].include?(path) then "dependency" else "resource"
      {path: path, size: bytes.count, digest: Digest.sha256(bytes).hex, kind: kind, module_id: if linked then linked[:id] else null}
    {revision: revision, entries: entries}

  def read(current, id, revision, path):
    raise NotFound() if path == "permissions.json"
    source = snapshot(current, id, revision)
    data = source[:files][?member_path(path)]
    raise NotFound() unless data
    bytes = Base64.decode(data)
    full = if bytes.count <= 1048576 then book_text(bytes) else null
    preview = full
    if preview == null:
      length = if bytes.count > 65536 then 65536 else bytes.count
      preview = book_text(bytes.slice(0, length))
      [1, 2, 3].each |tail|:
        preview = book_text(bytes.slice(0, length - tail)) if preview == null and length >= tail
    {revision: revision, path: path, size: bytes.count, text: full, preview: preview, editable: full != null,
      truncated: full == null and preview != null and bytes.count > 65536}

  def download(current, id, revision, path):
    raise NotFound() if path == "permissions.json"
    source = snapshot(current, id, revision)
    data = source[:files][?member_path(path)]
    raise NotFound() unless data
    Base64.decode(data)

  def diagnostics(current, id, source):
    project = @catalog.require_project(current, id)
    raise InvalidInput("Module source is limited to 1 MiB.") if source.bytes.count > 1048576
    @notebooks.call("module.diagnostics", {project_id: project[:core_project_id], source: source}, execution: true)

  def cell_exports(current, id, params):
    project = @catalog.require_project(current, id, capability: :write)
    request = {project_id: project[:core_project_id], source: params[:source]}
    request[:exports] = params[:exports] if params[?:exports] != null
    @notebooks.call("cell.exports", request)

  def search(current, id, params):
    project = @catalog.require_project(current, id)
    raise InvalidInput("Search request too large.") if params[:request].bytes.count > 16777216 or params[:document].bytes.count > 16777216
    request = decode(params[:request])
    document = decode(params[:document])
    raise InvalidInput("Invalid search fields.") unless Map === request and Array === request[?:fields] and request[:fields].count <= 65536
    raise InvalidInput("Search queries are limited to 8 KiB.") unless Str === request[?:query] and request[:query].bytes.count <= 8192
    raise InvalidInput("Invalid notebook search document.") unless Map === document and document[?:format] == "sputnik-notebook" and Array === (document[?:modules] or [])
    source = snapshot(current, id, params[:revision])
    files = apply_changes(source[:files], params[?:changes] or {}, guest: @catalog.guest?(current))
    fields = request[:fields]
    request[:fields] = fields.map |field|:
      raise InvalidInput("Invalid search field.") unless Map === field and Str === field[?:key] and Str === field[?:text] and Map === field[?:origin]
      field
    missing = []
    if request[?:includeModules] != false:
      modules = document[?:modules] or []
      raise InvalidInput("Too many search modules.") if modules.count > 2048
      modules.each |module|:
        raise InvalidInput("Invalid search module.") unless Map === module and Str === module[?:id] and Str === module[?:path]
        next if request[?:moduleId] != null and request[:moduleId] != module[:id]
        path = member_path(module[:path])
        raise InvalidInput("Search modules must be source files.") unless path.ends_with?(".s") or path.ends_with?(".spu") or path.ends_with?(".sputnik")
        data = files[?path]
        text = if data then book_text(Base64.decode(data)) else null
        if text == null:
          missing.push!(path)
        else:
          fields.push!({key: "module:" + module[:id], text: text, representation: "source", contentVersion: Digest.sha256(text.bytes).hex,
            origin: {documentId: id, kind: "module", ownerId: module[:id], title: module[:id], modulePath: path, panelPath: [], field: "code"}})
    request[:fields] = fields
    response = @notebooks.call("document.search", {project_id: project[:core_project_id], request: request})
    keys = response[:matches].map: $it[:fieldKey]
    response[:fields] = fields.filter |field|: keys.include?(field[:key])
    response[:missingSources] = missing
    unless missing.empty?:
      response[:complete] = false
      response[:limitReasons].push!("unavailable-sources")
    response

  def cancel_search(current, id, request_id):
    project = @catalog.require_project(current, id)
    @notebooks.call("document.search.cancel", {project_id: project[:core_project_id], request_id: command_id(request_id)})

  def archive(current, id, revision):
    source = snapshot(current, id, revision)
    project = @catalog.require_project(current, id)
    entries = archive_entries(current, source[:project_id], source[:document], source[:files], owner: @catalog.role(current, project) == "owner")
    try: book_pack(entries)
    rescue Exception: raise InvalidInput("This notebook bundle cannot be exported within the supported limits.")

  def draft_archive(current, id, base, document, changes):
    source = snapshot(current, id, base)
    files = apply_changes(source[:files], changes, guest: @catalog.guest?(current))
    project = @catalog.require_project(current, id)
    entries = archive_entries(current, source[:project_id], document, files, owner: @catalog.role(current, project) == "owner")
    try: book_pack(entries)
    rescue Exception: raise InvalidInput("This draft cannot be exported within the supported bundle limits.")

  def archive_entries(current, project, document, files, owner: false):
    unless @catalog.guest?(current):
      status = @notebooks.call("dependency.status", {project_id: project})
      if owner:
        requests = permission_requests(files, status[?:permission_requests] or {}, decode(document))
        files["permissions.json"] = Base64.encode(Json.generate(requests).bytes) unless requests[:workers].empty?
      installed = status[:packages].filter: not $it[?:missing]
      unless installed.empty?:
        path = "packages/dependencies.index"
        previous = if files[?path] then book_text(Base64.decode(files[path])) else null
        requirements = package_requirements_index(installed, existing: previous or "")
        files[path] = Base64.encode(requirements.bytes) if requirements != ""
    files.delete!("permissions.json") unless owner
    entries = [["project.json", document.bytes]]
    files.each |path, data|: entries.push!([path, Base64.decode(data)])
    entries

  def history(current, id, before):
    project = @catalog.require_project(current, id)
    params = {project_id: project[:core_project_id]}
    params[:before] = revision_id(before) if before
    source = @notebooks.call("revision.list", params)
    {head: source[:head], revisions: source[:revisions].map |item|: {revision: item[:revision], title: item[:title]}, next: source[:next]}
