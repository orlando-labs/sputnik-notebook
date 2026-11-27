#include "notebook/core/saved_results.h"
#include "frontend/lexer/token.h"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sstream>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

namespace sputnik::notebook {
namespace {
constexpr std::size_t limit = worker::kMaxPresentationBytes + 1024 * 1024;
constexpr std::uintmax_t total_limit = 256ULL * 1024 * 1024;
constexpr const char *magic = "sputnik.saved-results.v1";
struct FD {
  int value = -1;
  explicit FD(int value) : value(value) {}
  ~FD() { if (value >= 0) ::close(value); }
  FD(const FD &) = delete;
};
bool regular(int fd) {
  struct stat st{};
  return fd >= 0 && ::fstat(fd, &st) == 0 && S_ISREG(st.st_mode);
}
int directory(const std::filesystem::path &root, bool create) {
  const auto path = root / ".notebook-results";
  if (create && ::mkdir(path.c_str(), 0700) && errno != EEXIST)
    throw std::runtime_error("Cannot create saved results directory");
  const int fd = ::open(path.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0 && errno != ENOENT) throw std::runtime_error("Saved results directory is unavailable or unsafe");
  return fd;
}
std::string filename(const std::string &owner) { return lexer::sha256_hex(owner) + ".bin"; }
bool ours(const std::string &name) {
  return name.size() == 68 && name.substr(64) == ".bin" &&
      std::all_of(name.begin(), name.begin() + 64, [](char c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'); });
}
SavedResults read(int dir, const std::string &owner) {
  if (dir < 0) return {};
  FD fd(::openat(dir, filename(owner).c_str(), O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC));
  if (fd.value < 0) {
    if (errno == ENOENT) return {};
    throw std::runtime_error("Saved results file is unavailable or unsafe");
  }
  struct stat st{};
  if (::fstat(fd.value, &st) || !S_ISREG(st.st_mode) || st.st_size < 0 || static_cast<std::uintmax_t>(st.st_size) > limit)
    throw std::runtime_error("Invalid or oversized saved results");
  std::string bytes(static_cast<std::size_t>(st.st_size), '\0');
  std::size_t done = 0;
  while (done < bytes.size()) {
    auto n = ::read(fd.value, bytes.data() + done, bytes.size() - done);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) throw std::runtime_error("Truncated saved results");
    done += n;
  }
  std::istringstream stream(bytes);
  std::string line;
  if (!std::getline(stream, line) || line != magic || !std::getline(stream, line) || line != owner)
    throw std::runtime_error("Unsupported saved results");
  SavedResults result;
  while (std::getline(stream, line) && !line.empty()) {
    if (result.sources.size() >= 4096 || line.size() > 90) throw std::runtime_error("Invalid saved result identities");
    std::istringstream entry(line);
    CellId id = 0;
    std::string hash, extra;
    if (!(entry >> id >> hash) || !id || !ours(hash + ".bin") || (entry >> extra) || !result.sources.emplace(id, hash).second)
      throw std::runtime_error("Invalid saved result identity");
  }
  const auto offset = stream.tellg();
  if (offset < 0 || static_cast<std::size_t>(offset) > 1024 * 1024) throw std::runtime_error("Truncated saved result header");
  result.presentation = worker::decode_presentation(bytes.substr(static_cast<std::size_t>(offset)));
  if (result.presentation.cells.size() != result.sources.size()) throw std::runtime_error("Saved result identity mismatch");
  for (const auto &cell : result.presentation.cells)
    if (!result.sources.count(cell.id)) throw std::runtime_error("Unknown saved result cell");
  return result;
}
void prune(const std::filesystem::path &root, int dir, const std::string &keep) {
  std::vector<std::pair<std::filesystem::file_time_type, std::filesystem::path>> files;
  std::uintmax_t total = 0;
  for (const auto &entry : std::filesystem::directory_iterator(root / ".notebook-results")) {
    const auto name = entry.path().filename().string();
    if (!ours(name) || !std::filesystem::is_regular_file(entry.symlink_status())) continue;
    total += entry.file_size();
    if (name != keep) files.push_back({entry.last_write_time(), entry.path()});
  }
  std::sort(files.begin(), files.end());
  for (const auto &[time, path] : files) {
    (void)time;
    if (total <= total_limit) break;
    const auto size = std::filesystem::file_size(path);
    if (::unlinkat(dir, path.filename().c_str(), 0) == 0) total -= size;
  }
}
}

bool retains_results(const ProjectDocument &document) {
  const auto found = document.extra.find("retain_cell_results");
  return found == document.extra.end() || found->second != "false";
}

SavedResults read_saved_results(const std::filesystem::path &root, const std::string &owner) {
  FD dir(directory(root, false));
  return read(dir.value, owner);
}

void clear_saved_results(const std::filesystem::path &root) {
  FD dir(directory(root, false));
  if (dir.value < 0) return;
  FD lock(::openat(dir.value, "cache.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600));
  if (!regular(lock.value) || ::flock(lock.value, LOCK_EX)) throw std::runtime_error("Cannot lock saved results");
  for (const auto &entry : std::filesystem::directory_iterator(root / ".notebook-results"))
    if (ours(entry.path().filename().string()) && ::unlinkat(dir.value, entry.path().filename().c_str(), 0))
      throw std::runtime_error("Cannot clear saved results");
}

bool save_results(const LoadedProject &project, const Session &session,
                  const std::map<CellId, std::uint64_t> &before) {
  if (!retains_results(project.document) || session.project_sheet_id.empty()) return false;
  auto presentation = worker::presentation_from_session(session, {}, false);
  std::vector<worker::CellPresentation> changed;
  for (auto &cell : presentation.cells) {
    const auto old = before.find(cell.id);
    if (!cell.ok || cell.dirty || !cell.evaluations || (old != before.end() && old->second == cell.evaluations)) continue;
    cell.exports.clear(); cell.import_reads.clear(); cell.evaluations = 0;
    cell.audio_controls.clear(); cell.error.clear(); cell.errors.clear(); cell.error_ranges.clear();
    cell.watch_epoch = cell.watch_event_count = 0;
    cell.timing_running = false;
    for (auto &timer : cell.stopwatches) timer.done = true;
    changed.push_back(std::move(cell));
  }
  if (changed.empty()) return false;
  FD dir(directory(project.directory, true));
  FD lock(::openat(dir.value, "cache.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600));
  if (!regular(lock.value) || ::flock(lock.value, LOCK_EX)) throw std::runtime_error("Cannot lock saved results");
  const auto owner = "sheet:" + session.project_sheet_id;
  SavedResults saved;
  try { saved = read(dir.value, owner); } catch (...) { /* A new successful run replaces an unreadable cache. */ }
  auto &cells = saved.presentation.cells;
  cells.erase(std::remove_if(cells.begin(), cells.end(), [&](const auto &cell) {
    return std::none_of(session.cells.begin(), session.cells.end(), [&](const auto &current) { return current.id == cell.id && current.kind == "code"; });
  }), cells.end());
  for (auto &cell : changed) {
    const auto current = std::find_if(session.cells.begin(), session.cells.end(), [&](const auto &c) { return c.id == cell.id; });
    if (current == session.cells.end() || current->kind != "code") continue;
    saved.sources[cell.id] = lexer::sha256_hex(current->source);
    const auto found = std::find_if(cells.begin(), cells.end(), [&](const auto &c) { return c.id == cell.id; });
    if (found == cells.end()) cells.push_back(std::move(cell)); else *found = std::move(cell);
  }
  std::string bytes = std::string(magic) + '\n' + owner + '\n';
  for (const auto &cell : cells) bytes += std::to_string(cell.id) + ' ' + saved.sources.at(cell.id) + '\n';
  bytes += '\n'; bytes += worker::encode_presentation(saved.presentation);
  if (bytes.size() > limit) throw std::runtime_error("Saved results exceed the 128 MiB limit");
  static std::atomic<unsigned> sequence{0};
  const auto target = filename(owner);
  const auto temp = target + ".tmp-" + std::to_string(::getpid()) + '-' + std::to_string(++sequence);
  FD file(::openat(dir.value, temp.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600));
  if (file.value < 0) throw std::runtime_error("Cannot create saved results");
  try {
    std::size_t done = 0;
    while (done < bytes.size()) {
      const auto n = ::write(file.value, bytes.data() + done, bytes.size() - done);
      if (n < 0 && errno == EINTR) continue;
      if (n <= 0) throw std::runtime_error("Cannot write saved results");
      done += n;
    }
    if (::fsync(file.value) || ::renameat(dir.value, temp.c_str(), dir.value, target.c_str())) throw std::runtime_error("Cannot commit saved results");
    prune(project.directory, dir.value, target);
    (void)::fsync(dir.value);
  } catch (...) { ::unlinkat(dir.value, temp.c_str(), 0); throw; }
  return true;
}
}
