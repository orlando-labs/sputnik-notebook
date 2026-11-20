package notebook.core.package_index

export remember_package, package_install_identity, package_requirements_index

def package_part?(part):
  return false if part == "" or part.bytes.count > 128 or part.contains?("..")
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".contains?(part[0]) and part.contains_only?("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")

def package_name?(name):
  parts = name.split("/")
  not name.ends_with?("/") and parts.count <= 2 and parts.all?: package_part?($it)

def remember_package(requirements, name, version):
  return unless package_name?(name)
  requirements[name] = version if package_part?(version)
  requirements[name] = "" unless requirements.has_key?(name)

def package_version?(part):
  return false unless package_part?(part)
  numbers = part.split("-")[0].split(".")
  numbers.count >= 2 and numbers.all? |number|: number != "" and number.contains_only?("0123456789")

# The store has legacy name/version leaves and current name/version/variant
# leaves. A registry name can contain one scope component.
def package_install_identity(relative):
  parts = relative.split("/")
  return null unless (2..4).include?(parts.count) and parts.all?: package_part?($it)
  version_index = parts.count - 1
  version_index -= 1 if parts.count == 4 or (parts.count == 3 and package_version?(parts[1]))
  version = parts[version_index]
  return null unless package_version?(version)
  {name: parts.take(version_index).join("/"), version: version}

def package_requirements_index(packages, existing: "", prefer_existing: false):
  requirements = {}
  existing.split("\n").each |line|:
    parts = line.split("\t")
    remember_package(requirements, parts[0], parts[1]) if parts.count == 2
  explicit = if prefer_existing then requirements.keys else []
  packages.each |item|:
    remember_package(requirements, item[:name], item[:version]) unless explicit.include?(item[:name])
  lines = requirements.keys.sorted.map |name|: name + "\t" + requirements[name] + "\n"
  lines.join("")
