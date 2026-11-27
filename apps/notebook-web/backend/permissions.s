package permissions

from notebook.core.common import decode
from models import InvalidInput

export permission_requests

# Portable requests are data. Importing or exporting them never grants access.
def permission_requests(files, actual, document):
  workers = {}
  if files[?"permissions.json"]:
    try:
      bytes = Base64.decode(files["permissions.json"])
      raise ValueError("too large") if bytes.count > 1048576
      value = decode(bytes.to_str)
      raise ValueError("invalid version") unless value[:version] == 1 and Map === value[:workers] and value[:workers].count <= 2048
      value[:workers].each |key, grants|:
        raise ValueError("invalid worker") unless Str === key and (key == "@book" or key.starts_with?("sheet:") or key.starts_with?("module:"))
        raise ValueError("invalid grants") unless Array === grants and grants.count <= 128 and grants.all? |grant|: Str === grant and not grant.contains?("\n") and not grant.contains?("\r") and not grant.contains?("\u{0}")
        raise ValueError("too large") if grants.join("\n").bytes.count > 32768
        workers[key] = grants
    rescue Exception: raise InvalidInput("Invalid notebook permission requests.")
  valid = ["@book"]
  document[:sheets].each |sheet|: valid.push!("sheet:" + sheet[:id])
  modules = document[?:modules] or []
  modules.each |item|: valid.push!("module:" + item[:id])
  configured = actual[?:workers] or {}
  configured.each |key, grants|:
    workers[key] = grants if valid.include?(key)
  workers.keys.each |key|:
    workers.delete!(key) unless valid.include?(key)
  {version: 1, workers: workers}
