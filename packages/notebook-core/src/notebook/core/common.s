package notebook.core.common

from notebook.core.package_index import package_install_identity, package_requirements_index

export APIError, fail, identifier, decode, canonical, digest, terminal?, project_files, command_at

class APIError < Exception:
  attr status
  attr message
  def init(@status, @message)

def fail(status, message): raise APIError(status, message)

# posix_spawn chdir actions are unavailable on the target glibc 2.28 host.
# The script is constant; directory, executable and arguments remain literal
# positional arguments. exec preserves PID, process-group and timeout handling.
def command_at(directory, program, arguments, env = {}):
  system.command("/bin/sh", "-c", "cd -- \"$1\" && shift && exec \"$@\"", "notebook-command", directory, program, *arguments, env: env)

def identifier(value):
  valid = Str === value and value.length > 0 and value.length <= 128
  valid = valid and value.chars.all? |c|: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-".contains?(c)
  fail(400, "invalid identifier") unless valid
  value

def decode(text): Json.parse(text, duplicate_keys: :reject)

def canonical(value):
  case value:
    when (Map | StrictMap):
      result = StrictMap{}
      value.keys.map: $it.to_str .sorted.each |key|:
        result[key] = canonical(value[key])
      result
    when Array:
      value.map: canonical($it)
    else:
      value

def digest(value): Digest.sha256(Json.generate(canonical(value)).bytes).hex

def terminal?(state): ["succeeded", "failed", "cancelled", "force-stopped", "interrupted"].include?(state)

# A snapshot carries package identities while the execution host supplies builds.
def project_files(directory):
  files = {}
  requirements = []
  collect_files(directory, "", files, requirements)
  unless requirements.empty?:
    path = "packages/dependencies.index"
    existing = if files[?path] then Base64.decode(files[path]).to_str else ""
    contents = package_requirements_index(requirements, existing: existing, prefer_existing: true)
    fail(413, "too many project members") if not files[?path] and files.count >= 2048
    files[path] = Base64.encode(contents.bytes)
  cache = directory + "/vendor/cache"
  if fs.exists?(cache):
    fail(400, "refusing symlink gem cache") if fs.metadata(directory + "/vendor").symlink? or fs.metadata(cache).symlink?
    collect_files(directory, "vendor/cache/", files, requirements) if fs.dir?(cache)
  config = directory + "/.bundle/config"
  if fs.exists?(config):
    fail(400, "refusing symlink bundle configuration") if fs.metadata(directory + "/.bundle").symlink? or fs.metadata(config).symlink?
    files[".bundle/config"] = Base64.encode(fs.read_bytes(config, limit: 1048576))
  files

def collect_files(root, prefix, files, requirements):
  paths = fs.entries(root + "/" + prefix).map: $it.to_str
  paths.sorted.each |entry|:
    path = fs.Path(entry)
    name = path.basename
    next if name.starts_with?(".") or (prefix == "" and ["venv", "vendor"].include?(name))
    relative = prefix + name
    info = fs.metadata(path)
    identity = if prefix.starts_with?("packages/") then package_install_identity(relative[9..]) else null
    if info.symlink?:
      fail(400, "refusing symlink project member: " + relative) unless identity
      requirements.push!(identity)
      next
    if info.dir?:
      installed = prefix.starts_with?("packages/") and fs.exists?(path.to_str + "/modules.index") and (fs.exists?(path.to_str + "/manifest.json") or fs.exists?(path.to_str + "/sputnik.build.json"))
      if installed:
        requirements.push!(identity) if identity
      else: collect_files(root, relative + "/", files, requirements)
    elif info.file? and relative != "project.json":
      fail(413, "too many project members") if files.count >= 2048
      files[relative] = Base64.encode(fs.read_bytes(path, limit: 16777216))
