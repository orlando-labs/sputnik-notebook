#include "notebook/core/search.h"
#include "package/registry_json.h"
#include "runtime/regexp_engine.h"
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <set>
#include <sstream>

struct SputnikNotebookSearchControl { std::atomic<bool> cancelled{false}; };
namespace {
using JSON = sputnik::pkg::registry_json::Value;
using Clock = std::chrono::steady_clock;
constexpr std::size_t max_corpus = 64 * 1024 * 1024;
std::string quote(const std::string &s) {
  std::string out = "\"";
  const char *hex = "0123456789abcdef";
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { out += '\\'; out += char(c); }
    else if (c < 32) { out += "\\u00"; out += hex[c >> 4]; out += hex[c & 15]; }
    else out += char(c);
  }
  return out + '"';
}
char *copy(const std::string &s) {
  auto *p = static_cast<char *>(std::malloc(s.size() + 1));
  if (!p) throw std::bad_alloc();
  std::memcpy(p, s.c_str(), s.size() + 1); return p;
}
bool flag(const JSON &v, const char *key) {
  auto it = v.object.find(key);
  if (it == v.object.end()) return false;
  if (it->second.kind != JSON::Boolean) throw std::runtime_error(std::string("Expected boolean: ") + key);
  return it->second.truth();
}
std::size_t limit(const JSON &v, const char *key, std::size_t fallback, std::size_t max) {
  auto it = v.object.find(key);
  if (it == v.object.end()) return fallback;
  const auto &n = it->second;
  if (n.kind != JSON::Number || n.text.empty() || n.text.find_first_not_of("0123456789") != std::string::npos)
    throw std::runtime_error(std::string("Expected positive integer: ") + key);
  const auto value = std::stoull(n.text);
  if (!value || value > max) throw std::runtime_error(std::string("Search limit out of range: ") + key);
  return static_cast<std::size_t>(value);
}
struct Budget {
  SputnikNotebookSearchControl *control;
  Clock::time_point deadline;
  bool expired() const { return (control && control->cancelled.load()) || Clock::now() >= deadline; }
};
int callout(pcre2_callout_block *, void *data) {
  return static_cast<Budget *>(data)->expired() ? PCRE2_ERROR_CALLOUT : 0;
}
struct Position { std::size_t utf16 = 0, line = 1, column = 1; };
struct Text {
  std::string value;
  std::vector<std::size_t> crlf;
  explicit Text(const std::string &raw) {
    value.reserve(raw.size());
    for (std::size_t i = 0; i < raw.size(); ++i) {
      if (raw[i] == '\r') {
        value += '\n';
        if (i + 1 < raw.size() && raw[i + 1] == '\n') { ++i; crlf.push_back(value.size()); }
      } else value += raw[i];
    }
  }
  std::map<std::size_t, Position> positions(const std::set<std::size_t> &offsets) const {
    std::map<std::size_t, Position> result;
    Position p;
    std::size_t at = 0;
    for (auto wanted : offsets) {
      while (at < wanted) {
        const auto end = sputnik::regexp::next_cp(value, at);
        p.utf16 += end - at == 4 ? 2 : 1;
        if (value[at] == '\n') { ++p.line; p.column = 1; } else ++p.column;
        at = end;
      }
      result[wanted] = p;
    }
    return result;
  }
  std::size_t original(std::size_t byte, const Position &p) const {
    return p.utf16 + std::size_t(std::upper_bound(crlf.begin(), crlf.end(), byte) - crlf.begin());
  }
  std::size_t original_byte(std::size_t byte) const {
    return byte + std::size_t(std::upper_bound(crlf.begin(), crlf.end(), byte) - crlf.begin());
  }
};
std::size_t previous(const std::string &s, std::size_t at) {
  if (!at) return 0;
  do { --at; } while (at && (static_cast<unsigned char>(s[at]) & 0xc0) == 0x80);
  return at;
}
struct Hit { std::size_t start, end, preview_start, preview_end; std::string replacement; };
std::string run(const JSON &request, SputnikNotebookSearchControl *control) {
  if (request.kind != JSON::Object) throw std::runtime_error("Expected search object");
  const auto query = request.at("query").string();
  if (query.size() > 8192 || query.find('\0') != std::string::npos) throw std::runtime_error("Search query exceeds 8 KiB or contains NUL");
  const auto &fields = request.at("fields");
  if (fields.kind != JSON::Array || fields.array.size() > 65536) throw std::runtime_error("Too many search fields");
  const auto count_limit = limit(request, "maxMatches", 10000, 10000);
  Budget budget{control, Clock::now() + std::chrono::milliseconds(limit(request, "timeoutMs", 1000, 1000))};
  std::string pattern = flag(request, "regexp") ? query : sputnik::regexp::escape(query);
  const bool whole_word = flag(request, "wholeWord");
  std::uint32_t options = PCRE2_UTF | PCRE2_UCP | PCRE2_NEVER_BACKSLASH_C | PCRE2_MULTILINE | PCRE2_AUTO_CALLOUT;
  if (!flag(request, "matchCase")) options |= PCRE2_CASELESS;
  int code = 0; PCRE2_SIZE offset = 0;
  std::unique_ptr<pcre2_compile_context, decltype(&pcre2_compile_context_free)> compile_context(pcre2_compile_context_create(nullptr), pcre2_compile_context_free);
  if (!compile_context) throw std::bad_alloc();
  pcre2_set_parens_nest_limit(compile_context.get(), 128);
  auto *raw = pcre2_compile(reinterpret_cast<PCRE2_SPTR>(pattern.data()), pattern.size(), options, &code, &offset, compile_context.get());
  std::unique_ptr<pcre2_code, decltype(&pcre2_code_free)> program(raw, pcre2_code_free);
  if (!program) {
    const auto query_offset = std::min(query.size(), offset);
    std::size_t u16 = 0;
    for (std::size_t at = 0; at < query_offset;) { auto end = sputnik::regexp::next_cp(query, at); u16 += end - at == 4 ? 2 : 1; at = end; }
    return "{\"matches\":[],\"complete\":false,\"limitReasons\":[],\"error\":" + quote(sputnik::regexp::message(code)) + ",\"errorOffsetUtf16\":" + std::to_string(u16) + "}";
  }
  const auto replacement_arg = request.object.find("replacement");
  const bool replacing = replacement_arg != request.object.end();
  const std::string replacement = replacing ? replacement_arg->second.string() : "";
  if (replacement.size() > 8192 || replacement.find('\0') != std::string::npos)
    throw std::runtime_error("Replacement exceeds 8 KiB or contains NUL");
  std::vector<sputnik::regexp::ReplacementPart> replacement_parts;
  if (replacing && flag(request, "regexp")) {
    sputnik::regexp::Pattern metadata;
    pcre2_pattern_info(program.get(), PCRE2_INFO_CAPTURECOUNT, &metadata.group_count);
    std::uint32_t names = 0, entry_size = 0; PCRE2_SPTR table = nullptr;
    pcre2_pattern_info(program.get(), PCRE2_INFO_NAMECOUNT, &names);
    pcre2_pattern_info(program.get(), PCRE2_INFO_NAMEENTRYSIZE, &entry_size);
    pcre2_pattern_info(program.get(), PCRE2_INFO_NAMETABLE, &table);
    for (std::uint32_t i = 0; i < names; ++i, table += entry_size)
      metadata.names.emplace_back(reinterpret_cast<const char *>(table + 2), (table[0] << 8) | table[1]);
    replacement_parts = sputnik::regexp::replacement(metadata, replacement);
  } else if (replacing) replacement_parts.push_back({replacement, {}});
  std::unique_ptr<pcre2_match_context, decltype(&pcre2_match_context_free)> context(pcre2_match_context_create(nullptr), pcre2_match_context_free);
  std::unique_ptr<pcre2_match_data, decltype(&pcre2_match_data_free)> data(pcre2_match_data_create_from_pattern(program.get(), nullptr), pcre2_match_data_free);
  if (!context || !data) throw std::bad_alloc();
  pcre2_set_match_limit(context.get(), 1000000);
  pcre2_set_depth_limit(context.get(), 1000);
  pcre2_set_heap_limit(context.get(), 32768);
  pcre2_set_callout(context.get(), callout, &budget);
  // Check boundaries without rewriting the query. Wrapping it would change
  // extended-mode trailing comments, branch resets and some PCRE2 verbs.
  auto word = sputnik::regexp::compile("\\A[\\p{L}\\p{N}\\p{M}_]\\z");
  std::unique_ptr<pcre2_match_data, decltype(&pcre2_match_data_free)> word_data(pcre2_match_data_create_from_pattern(word.compiled.get(), nullptr), pcre2_match_data_free);
  if (!word_data) throw std::bad_alloc();
  const auto is_word = [&](const std::string &s, std::size_t at) {
    if (at >= s.size()) return false;
    return pcre2_match(word.compiled.get(), reinterpret_cast<PCRE2_SPTR>(s.data() + at), sputnik::regexp::next_cp(s, at) - at, 0, 0, word_data.get(), nullptr) >= 0;
  };
  std::string matches;
  std::size_t count = 0, bytes = 0, scanned = 0, replacement_bytes = 0;
  std::set<std::string> keys, reasons;
  for (const auto &field : fields.array) {
    if (budget.expired()) { reasons.insert(control && control->cancelled ? "cancelled" : "timeout"); break; }
    const auto key = field.at("key").string();
    const auto source = field.at("text").string();
    if (key.size() > 4096 || !keys.insert(key).second) throw std::runtime_error("Duplicate or oversized search field key");
    if (source.size() > max_corpus - bytes) { reasons.insert("corpus"); break; }
    bytes += source.size();
    if (query.empty()) { ++scanned; continue; }
    Text text(source);
    std::vector<Hit> hits;
    std::size_t at = 0;
    bool retry = false;
    while (true) {
      if (budget.expired()) { reasons.insert(control && control->cancelled ? "cancelled" : "timeout"); break; }
      const auto rc = pcre2_match(program.get(), reinterpret_cast<PCRE2_SPTR>(text.value.data()), text.value.size(), at,
          retry ? PCRE2_NOTEMPTY_ATSTART | PCRE2_ANCHORED : 0, data.get(), context.get());
      if (rc == PCRE2_ERROR_NOMATCH && retry && at < text.value.size()) { at = sputnik::regexp::next_cp(text.value, at); retry = false; continue; }
      if (rc == PCRE2_ERROR_NOMATCH) break;
      if (rc < 0) {
        if (budget.expired()) reasons.insert(control && control->cancelled ? "cancelled" : "timeout");
        else reasons.insert(rc == PCRE2_ERROR_MATCHLIMIT || rc == PCRE2_ERROR_DEPTHLIMIT || rc == PCRE2_ERROR_HEAPLIMIT ? "regexp-budget" : "invalid-text");
        break;
      }
      auto *range = pcre2_get_ovector_pointer(data.get());
      at = range[1]; retry = range[0] == range[1];
      if (whole_word && ((range[0] && is_word(text.value, previous(text.value, range[0]))) || is_word(text.value, range[1]))) continue;
      if (count == count_limit) { reasons.insert("matches"); break; }
      std::size_t left = range[0], right = range[0];
      // Keep ordinary source lines intact, including indentation. Bound very
      // long lines/matches, and omit unrelated lines after the match.
      for (int n = 0; n < 128 && left && text.value[left - 1] != '\n'; ++n) left = previous(text.value, left);
      int newlines = 0;
      for (int n = 0; n < 160 && right < text.value.size(); ++n) {
        if (text.value[right] == '\n' && (right >= range[1] || ++newlines > 3)) break;
        right = sputnik::regexp::next_cp(text.value, right);
      }
      std::string expanded;
      for (const auto &part : replacement_parts) {
        std::string value = part.text;
        if (part.group) {
          const auto start = range[*part.group * 2], end = range[*part.group * 2 + 1];
          if (start != PCRE2_UNSET && end != PCRE2_UNSET)
            value = source.substr(text.original_byte(start), text.original_byte(end) - text.original_byte(start));
        }
        if (value.size() > max_corpus - replacement_bytes)
          throw std::runtime_error("Expanded replacement exceeds 64 MiB");
        replacement_bytes += value.size(); expanded += value;
      }
      hits.push_back({range[0], range[1], left, right, std::move(expanded)});
      ++count;
    }
    std::set<std::size_t> offsets;
    for (const auto &hit : hits) { offsets.insert(hit.start); offsets.insert(hit.end); offsets.insert(hit.preview_start); offsets.insert(hit.preview_end); }
    const auto positions = text.positions(offsets);
    for (const auto &hit : hits) {
      const auto &start = positions.at(hit.start), &end = positions.at(hit.end), &preview = positions.at(hit.preview_start);
      const bool leading = hit.preview_start && text.value[hit.preview_start - 1] != '\n';
      const bool trailing = hit.preview_end < text.value.size() && (hit.preview_end < hit.end || text.value[hit.preview_end] != '\n');
      const auto snippet = (leading ? "…" : "") + text.value.substr(hit.preview_start, hit.preview_end - hit.preview_start) + (trailing ? "…" : "");
      const auto highlight_start = start.utf16 - preview.utf16 + (leading ? 1 : 0);
      const auto highlight_end = positions.at(std::min(hit.end, hit.preview_end)).utf16 - preview.utf16 + (leading ? 1 : 0);
      if (!matches.empty()) matches += ',';
      matches += "{\"fieldKey\":" + quote(key) + ",\"rangeUtf16\":{\"start\":" + std::to_string(text.original(hit.start, start)) +
        ",\"end\":" + std::to_string(text.original(hit.end, end)) + "},\"location\":{\"startLine\":" + std::to_string(start.line) +
        ",\"startColumn\":" + std::to_string(start.column) + ",\"endLine\":" + std::to_string(end.line) + ",\"endColumn\":" + std::to_string(end.column) +
        "},\"snippet\":" + quote(snippet) +
        ",\"snippetRangesUtf16\":[{\"start\":" + std::to_string(highlight_start) + ",\"end\":" + std::to_string(highlight_end) + "}]" +
        (replacing ? ",\"replacement\":" + quote(hit.replacement) : "") + "}";
    }
    ++scanned;
    if (!reasons.empty()) break;
  }
  std::string limits;
  for (const auto &reason : reasons) { if (!limits.empty()) limits += ','; limits += quote(reason); }
  return "{\"matches\":[" + matches + "],\"complete\":" + (reasons.empty() ? "true" : "false") +
    ",\"scannedFields\":" + std::to_string(scanned) + ",\"limitReasons\":[" + limits + "]}";
}
}
extern "C" SputnikNotebookSearchControl *sputnik_notebook_search_control_create() {
  try { return new SputnikNotebookSearchControl; } catch (...) { return nullptr; }
}
extern "C" void sputnik_notebook_search_cancel(SputnikNotebookSearchControl *p) { if (p) p->cancelled = true; }
extern "C" void sputnik_notebook_search_control_destroy(SputnikNotebookSearchControl *p) { delete p; }
extern "C" char *sputnik_notebook_search(const char *request, SputnikNotebookSearchControl *control, char **error) {
  if (error) *error = nullptr;
  try {
    if (!request || std::strlen(request) > max_corpus * 2 + 1024 * 1024) throw std::runtime_error("Search request too large");
    return copy(run(sputnik::pkg::registry_json::Parser(std::string(request)).parse(), control));
  } catch (const std::exception &e) {
    if (error) { try { *error = copy(e.what()); } catch (...) {} }
    return nullptr;
  }
}
