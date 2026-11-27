#include "notebook/core/search.h"
#include "package/registry_json.h"
#include <cassert>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <thread>
using JSON = sputnik::pkg::registry_json::Value;
static std::string encode(const JSON &v) {
  if (v.kind == JSON::String) {
    std::string result = "\"";
    for (unsigned char c : v.text) {
      if (c == '"' || c == '\\') { result += '\\'; result += char(c); }
      else if (c < 32) { const char *hex = "0123456789abcdef"; result += "\\u00"; result += hex[c >> 4]; result += hex[c & 15]; }
      else result += char(c);
    }
    return result + '"';
  }
  if (v.kind == JSON::Object) {
    std::string result = "{";
    for (const auto &entry : v.object) { if (result.size() > 1) result += ','; JSON key; key.kind = JSON::String; key.text = entry.first; result += encode(key) + ':' + encode(entry.second); }
    return result + '}';
  }
  if (v.kind == JSON::Array) { std::string result = "["; for (const auto &entry : v.array) { if (result.size() > 1) result += ','; result += encode(entry); } return result + ']'; }
  return v.text.empty() ? "null" : v.text;
}
static JSON search(const std::string &request, SputnikNotebookSearchControl *control = nullptr) {
  char *error = nullptr;
  char *raw = sputnik_notebook_search(request.c_str(), control, &error);
  if (!raw) { std::cerr << (error ? error : "search failed") << '\n'; std::free(error); std::abort(); }
  std::string text(raw); std::free(raw);
  return sputnik::pkg::registry_json::Parser(text).parse();
}
static std::size_t number(const JSON &v) { return std::stoull(v.text); }
static JSON search_text(const std::string &query, const std::string &text, bool regexp = false) {
  auto request = sputnik::pkg::registry_json::Parser(R"({"query":"","regexp":false,"fields":[{"key":"source","text":""}]})").parse();
  request.object["query"].text = query;
  request.object["regexp"].text = regexp ? "true" : "false";
  request.object["fields"].array[0].object["text"].text = text;
  const auto result = search(encode(request));
  assert(result.at("complete").truth());
  assert(result.at("matches").array.size() == 1);
  return result.at("matches").array[0];
}
int main(int argc, char **argv) {
  std::ifstream file(argc > 1 ? argv[1] : "tests/fixtures/notebook-search/matches.json");
  assert(file.good()); std::stringstream input; input << file.rdbuf();
  const auto cases = sputnik::pkg::registry_json::Parser(input.str()).parse();
  for (const auto &fixture : cases.array) {
    const auto result = search(encode(fixture));
    const auto &actual = result.at("matches").array, &expected = fixture.at("expected").array;
    if (actual.size() != expected.size()) { std::cerr << fixture.at("name").string() << " match count " << actual.size() << " != " << expected.size() << '\n'; return 1; }
    assert(result.at("complete").truth());
    for (std::size_t i = 0; i < actual.size(); ++i) {
      assert(actual[i].at("fieldKey").string() == expected[i].at("fieldKey").string());
      assert(number(actual[i].at("rangeUtf16").at("start")) == number(expected[i].at("start")));
      assert(number(actual[i].at("rangeUtf16").at("end")) == number(expected[i].at("end")));
      assert(number(actual[i].at("location").at("startLine")) == number(expected[i].at("line")));
      assert(number(actual[i].at("location").at("startColumn")) == number(expected[i].at("column")));
    }
  }
  // A match late in an ordinary source line retains its beginning and does
  // not pull unrelated following lines into the result card.
  const std::string line = "    progress = ProgressBar(total: batches.count, desc: \"CAM → train-псевдомаски\", id: \"cifar-masks\", throttle: 0.1)";
  const auto preview = search_text("cifar-masks", "# previous\n" + line + "\n    batches.each |(x, y)|:\n");
  assert(preview.at("snippet").string() == line);
  assert(number(preview.at("location").at("startLine")) == 2);
  assert(number(preview.at("location").at("startColumn")) > 48);
  // Snippet highlights use normalized UTF-16, while navigation keeps CRLF
  // and surrogate pairs in the original field coordinates.
  const auto unicode = search_text("needle", "before\r\n😀я needle конец\r\nafter");
  assert(unicode.at("snippet").string() == "😀я needle конец");
  assert(number(unicode.at("rangeUtf16").at("start")) == 12);
  const auto &unicode_range = unicode.at("snippetRangesUtf16").array[0];
  assert(number(unicode_range.at("start")) == 4 && number(unicode_range.at("end")) == 10);
  const auto multiline = search_text("alpha\\nbeta", "before\n  alpha\r\nbeta suffix\r\nafter", true);
  assert(multiline.at("snippet").string() == "  alpha\nbeta suffix");
  const auto &multiline_range = multiline.at("snippetRangesUtf16").array[0];
  assert(number(multiline_range.at("start")) == 2 && number(multiline_range.at("end")) == 12);
  const auto line_end = search_text("(?<=abc)$", "abc\n", true);
  assert(line_end.at("snippet").string() == "abc");
  assert(number(line_end.at("snippetRangesUtf16").array[0].at("start")) == 3);
  // Pathological lines stay bounded and explicitly mark omitted text. The
  // ellipsis must be accounted for in the highlight, not navigation offsets.
  const auto long_line = search_text("needle", std::string(2000, 'a') + "needle" + std::string(2000, 'z'));
  const auto snippet = long_line.at("snippet").string();
  assert(snippet.size() < 1024 && snippet.substr(0, 3) == "…" && snippet.substr(snippet.size() - 3) == "…");
  const auto &long_range = long_line.at("snippetRangesUtf16").array[0];
  assert(snippet.substr(number(long_range.at("start")) + 2, number(long_range.at("end")) - number(long_range.at("start"))) == "needle");
  assert(number(long_line.at("rangeUtf16").at("start")) == 2000);
  const auto long_match = search_text("a+", std::string(2000, 'a'), true);
  const auto &clipped_range = long_match.at("snippetRangesUtf16").array[0];
  assert(number(clipped_range.at("end")) < number(long_match.at("rangeUtf16").at("end")));
  assert(long_match.at("snippet").string().substr(number(clipped_range.at("end"))) == "…");
  auto invalid = search(R"({"query":"[","regexp":true,"fields":[]})");
  assert(!invalid.at("error").string().empty());
  assert(!invalid.at("complete").truth());
  auto limited = search(R"({"query":"a","maxMatches":2,"fields":[{"key":"a","text":"aaaa"}]})");
  assert(limited.at("matches").array.size() == 2 && !limited.at("complete").truth());
  auto *control = sputnik_notebook_search_control_create(); assert(control);
  sputnik_notebook_search_cancel(control);
  assert(!search(R"({"query":"a","fields":[{"key":"a","text":"a"}]})", control).at("complete").truth());
  sputnik_notebook_search_control_destroy(control);
  // A hostile expression is stopped by the PCRE2 budget, rather than hanging
  // the editor or reporting a complete empty result.
  JSON hard = sputnik::pkg::registry_json::Parser(R"({"query":"(*NO_START_OPT)(a+)+$","regexp":true,"fields":[{"key":"a","text":""}]})").parse();
  hard.object["fields"].array[0].object["text"].text = std::string(50000, 'a') + "!";
  const auto bounded = search(encode(hard)); assert(!bounded.at("complete").truth());
  char *error = nullptr;
  auto *duplicate = sputnik_notebook_search(R"({"query":"a","fields":[{"key":"a","text":"a"},{"key":"a","text":"b"}]})", nullptr, &error);
  assert(!duplicate && error); std::free(error);
  // Replacement expansion uses the same PCRE2 match, including captures
  // outside the matched span. Captured CRLF retains its original bytes.
  const auto replacement = search(R"json({"query":"(?<word>needle)([0-9])","regexp":true,"replacement":"${word}:$2:$$:$0","fields":[{"key":"a","text":"😀 needle1 needle2"}]})json");
  assert(replacement.at("matches").array.size() == 2);
  assert(replacement.at("matches").array[0].at("replacement").string() == "needle:1:$:needle1");
  assert(replacement.at("matches").array[1].at("replacement").string() == "needle:2:$:needle2");
  const auto lookbehind = search(R"({"query":"(?<=(a\\nb))needle","regexp":true,"replacement":"$1","fields":[{"key":"a","text":"a\r\nbneedle"}]})");
  assert(lookbehind.at("matches").array[0].at("replacement").string() == "a\r\nb");
  const auto literal = search(R"({"query":"needle","replacement":"$1\\x","fields":[{"key":"a","text":"needle"}]})");
  assert(literal.at("matches").array[0].at("replacement").string() == "$1\\x");
  const auto deletion = search(R"({"query":"needle","replacement":"","fields":[{"key":"a","text":"needle"}]})");
  assert(deletion.at("matches").array[0].at("replacement").string().empty());
  const auto empty_hit = search(R"json({"query":"(?=😀)","regexp":true,"replacement":"x","fields":[{"key":"a","text":"😀"}]})json");
  assert(number(empty_hit.at("matches").array[0].at("rangeUtf16").at("end")) == 0);
  assert(empty_hit.at("matches").array[0].at("replacement").string() == "x");
  error = nullptr;
  auto *bad_replacement = sputnik_notebook_search(R"({"query":"needle","regexp":true,"replacement":"$1","fields":[{"key":"a","text":"needle"}]})", nullptr, &error);
  assert(!bad_replacement && error); std::free(error);
  std::cout << "notebook_search_tests: ok (" << cases.array.size() << " shared fixtures)\n";
}
