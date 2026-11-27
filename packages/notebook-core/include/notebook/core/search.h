#ifndef SPUTNIK_NOTEBOOK_SEARCH_H
#define SPUTNIK_NOTEBOOK_SEARCH_H

#ifdef __cplusplus
extern "C" {
#endif
typedef struct SputnikNotebookSearchControl SputnikNotebookSearchControl;
// Independent from notebook/worker handles. Cancel is thread safe. The caller
// retains the control until search returns, then destroys it exactly once.
SputnikNotebookSearchControl *sputnik_notebook_search_control_create(void);
void sputnik_notebook_search_cancel(SputnikNotebookSearchControl *);
void sputnik_notebook_search_control_destroy(SputnikNotebookSearchControl *);
// Stateless, inert PCRE2 search. JSON: {query, regexp?, matchCase?, wholeWord?,
// fields:[{key,text}], replacement?, maxMatches?, timeoutMs?}. No document or VM is opened.
// Optional replacement returns expanded text per match: literal in literal
// mode; regexp supports $0, $1..$99, ${name} and $$.
// Returned UTF-16 ranges address the ORIGINAL field text, including CRLF.
// Locations are one-based Unicode scalar columns; end positions are exclusive.
// JSON errors/partial coverage are distinct from zero matches. Free returned
// strings (including error) with sputnik_notebook_string_free or free().
char *sputnik_notebook_search(const char *request, SputnikNotebookSearchControl *, char **error);
#ifdef __cplusplus
}
#endif
#endif
