<script setup lang="ts">
import { computed, nextTick, onUnmounted, ref, watch } from 'vue'
import { api } from './api'
import { documentJSON } from './document-json'
import type { NotebookDocument } from './notebook'
import type { FileEdit } from './sources'
import { replaceableField, searchFieldLabel, searchMatchPosition, searchSegments, valueField, type SearchField, type SearchMatch, type SearchPage, type SearchResponse, type SearchReplacement } from './search'
const props = defineProps<{ projectId: string; revision: string; document: NotebookDocument; changes: Record<string, FileEdit | null>; fields: SearchField[]; notices: string[]; page: SearchPage; initialScope: string; initialReplace?: boolean; focusToken: number; canReplace: boolean; applyReplacement: (entries: SearchReplacement[]) => Promise<void> }>()
const emit = defineEmits<{ close: []; reveal: [match: SearchMatch, field: SearchField, focus: boolean]; refresh: [] }>()
const query = ref(''), regexp = ref(false), matchCase = ref(false), wholeWord = ref(false), scope = ref(props.initialScope)
const code = ref(true), text = ref(true), values = ref(props.page.kind === 'board'), busy = ref(false), error = ref(''), selected = ref(0)
const replaceOpen = ref(!!props.initialReplace), replacement = ref(''), replacing = ref(false), replacementStatus = ref('')
const result = ref<SearchResponse>(), input = ref<HTMLInputElement>(), root = ref<HTMLElement>(), preview = ref<{ match: SearchMatch; field: SearchField }>()
const scroller = ref<HTMLElement>(), scrollTop = ref(0), rowHeight = 132
const fieldIndex = computed(() => new Map((result.value?.fields || []).map(field => [field.key, field])))
const visibleMatches = computed(() => {
  const first = Math.max(0, Math.floor(scrollTop.value / rowHeight) - 3)
  return (result.value?.matches || []).slice(first, first + 18).map((match, offset) => ({ match, index: first + offset }))
})
const matchingFields = computed(() => props.fields.filter(field => {
  if (valueField(field) ? !values.value : field.representation === 'source' && field.origin.field === 'code' ? !code.value : !text.value) return false
  return scope.value === 'notebook' || field.origin.kind === props.page.kind && field.origin.ownerId === props.page.ownerId && (scope.value !== 'cell' || field.origin.cellId === props.page.cellId)
}))
const replaceEnabled = computed(() => props.canReplace && replaceOpen.value && !busy.value && !replacing.value && !error.value)
const editableMatches = computed(() => (result.value?.matches || []).filter(match => { const field = fieldIndex.value.get(match.fieldKey); return field && replaceableField(field) }))
const currentEditable = computed(() => { const match = result.value?.matches[selected.value], field = match && fieldIndex.value.get(match.fieldKey); return !!field && replaceableField(field) })
const matchID = (match?: SearchMatch) => match ? `${match.fieldKey}:${match.rangeUtf16.start}:${match.rangeUtf16.end}` : ''
let generation = 0, timer: ReturnType<typeof setTimeout> | undefined, controller: AbortController | undefined, activeRequestId = '', pendingSelection = ''
function cancelActive() {
  controller?.abort()
  if (activeRequestId) { void api(`/api/projects/${encodeURIComponent(props.projectId)}/notebook/search-cancel`, 'POST', { request_id: activeRequestId }).catch(() => {}); activeRequestId = '' }
}
function schedule(preserve = false, after?: () => void, immediate = false) {
  if (replacing.value) return
  pendingSelection = preserve ? matchID(result.value?.matches[selected.value]) || pendingSelection : ''
  const previous = pendingSelection
  const own = ++generation; clearTimeout(timer); cancelActive(); result.value = undefined; error.value = ''; selected.value = 0; preview.value = undefined; scrollTop.value = 0
  if (scroller.value) scroller.value.scrollTop = 0
  busy.value = !!query.value
  if (!query.value) return
  timer = setTimeout(async () => {
    const request = controller = new AbortController()
    const requestId = activeRequestId = crypto.randomUUID()
    try {
      const response = await api<SearchResponse>(`/api/projects/${encodeURIComponent(props.projectId)}/notebook/search`, 'POST', {
        revision: props.revision, document: documentJSON(props.document), changes: props.changes,
        request: JSON.stringify({ requestId, query: query.value, regexp: regexp.value, matchCase: matchCase.value, wholeWord: wholeWord.value,
          ...(replaceOpen.value ? { replacement: replacement.value } : {}),
          fields: matchingFields.value, includeModules: code.value && (scope.value === 'notebook' || props.page.kind === 'module'),
          ...(scope.value !== 'notebook' && props.page.kind === 'module' ? { moduleId: props.page.ownerId } : {}) }),
      }, request.signal)
      if (own !== generation) return
      result.value = response
      if (response.error) error.value = `${response.error}${response.errorOffsetUtf16 === undefined ? '' : ` · position ${response.errorOffsetUtf16 + 1}`}`
      if (previous) selected.value = Math.max(0, response.matches.findIndex(match => matchID(match) === previous))
      pendingSelection = ''
      after?.()
      scrollToSelected()
    } catch (cause) { if (own === generation && !request.signal.aborted) error.value = cause instanceof Error ? cause.message : 'Search failed' }
    finally { if (own === generation) { busy.value = false; activeRequestId = '' } }
  }, immediate ? 0 : 150)
}
function scrollToSelected() {
  if (scroller.value) scroller.value.scrollTop = selected.value * rowHeight
  scrollTop.value = selected.value * rowHeight
}
function step(delta: number, openTarget = true) {
  const matches = result.value?.matches || []; if (busy.value || replacing.value || !matches.length) return
  selected.value = (selected.value + delta + matches.length) % matches.length
  if (scroller.value) scroller.value.scrollTop = selected.value * rowHeight
  scrollTop.value = selected.value * rowHeight
  void nextTick(() => root.value?.querySelector<HTMLElement>(`[data-search-index="${selected.value}"]`)?.scrollIntoView({ block: 'nearest' }))
  if (openTarget) reveal(matches[selected.value]!, selected.value, false)
}
function reveal(match: SearchMatch, index: number, focus = true) {
  const field = fieldIndex.value.get(match.fieldKey)
  if (!field) return
  selected.value = index; preview.value = { match, field }; emit('reveal', match, field, focus)
}
async function replace(all = false, backwards = false) {
  if (!replaceEnabled.value || !result.value || all && !result.value.complete || !all && !currentEditable.value) return
  const matches = all ? editableMatches.value : [result.value.matches[selected.value]!]
  if (!matches.length) return
  const entries = matches.map(match => ({ match, field: fieldIndex.value.get(match.fieldKey)! }))
  const anchor = entries[0]!, order = new Map(result.value.fields.map((field, index) => [field.key, index]))
  const focused = window.document.activeElement as HTMLElement | null
  replacing.value = true; replacementStatus.value = ''
  try {
    await props.applyReplacement(entries)
    await nextTick()
    replacing.value = false
    replacementStatus.value = `Replaced ${entries.length} occurrence${entries.length === 1 ? '' : 's'}.`
    schedule(false, () => {
      if (!all && result.value?.matches.length) {
        const empty = anchor.match.rangeUtf16.start === anchor.match.rangeUtf16.end
        const offset = backwards ? anchor.match.rangeUtf16.start - (empty ? 1 : 0) : anchor.match.rangeUtf16.start + anchor.match.replacement!.length + (empty ? 1 : 0)
        const next = result.value.matches.map((match, index) => ({ match, index })).filter(({ match }) => {
          if (match.fieldKey === anchor.field.key) return backwards ? match.rangeUtf16.end <= offset : match.rangeUtf16.start >= offset
          return backwards ? (order.get(match.fieldKey) ?? 0) < order.get(anchor.field.key)! : (order.get(match.fieldKey) ?? 0) > order.get(anchor.field.key)!
        })
        selected.value = backwards ? next.at(-1)?.index ?? result.value.matches.length - 1 : next[0]?.index ?? 0
        reveal(result.value.matches[selected.value]!, selected.value, false)
      }
    }, true)
    await nextTick(); focused?.focus({ preventScroll: true })
  } catch (cause) { replacing.value = false; error.value = cause instanceof Error ? cause.message : 'Replacement failed' }
}
watch([query, regexp, matchCase, wholeWord, scope, code, text, values, () => props.revision, () => props.document, () => props.changes, () => props.fields], () => { if (!replacing.value) { replacementStatus.value = ''; schedule() } }, { deep: true })
watch([replacement, replaceOpen], () => { replacementStatus.value = ''; schedule(true) })
watch(() => props.focusToken, () => { scope.value = props.initialScope; if (props.initialReplace) replaceOpen.value = true; void nextTick(() => input.value?.focus()) }, { immediate: true })
onUnmounted(() => { generation++; clearTimeout(timer); cancelActive() })
defineExpose({ step, fail: (message: string) => { error.value = message } })
</script>
<template>
  <aside ref="root" class="notebook-search" :inert="replacing" aria-label="Notebook search" data-testid="notebook-search-panel" @keydown.esc.stop="!replacing && emit('close')">
    <header><strong>{{ replaceOpen ? 'Replace in Notebook' : 'Find in Notebook' }}</strong><div><button class="plain" aria-label="Toggle Replace" :aria-expanded="replaceOpen" @click="replaceOpen = !replaceOpen">{{ replaceOpen ? '▾ Replace' : '▸ Replace' }}</button><button class="plain" aria-label="Close search" @click="emit('close')">×</button></div></header>
    <label>Find text<input ref="input" v-model="query" type="search" aria-label="Find text or regular expression" @keydown.enter.prevent="step($event.shiftKey ? -1 : 1)" @keydown.down.prevent="step(1)" @keydown.up.prevent="step(-1)"></label>
    <div v-if="replaceOpen" class="search-replacement">
      <label>Replace with<input v-model="replacement" type="text" aria-label="Replace with" @keydown.enter.prevent="replace(false, $event.shiftKey)" @keydown.down.prevent="step(1)" @keydown.up.prevent="step(-1)"></label>
      <div class="search-options"><button :disabled="!replaceEnabled || !currentEditable" title="Replace and find next (Enter); find previous with Shift+Enter" @click="replace()">Replace</button><button :disabled="!replaceEnabled || !result?.complete || !editableMatches.length" @click="replace(true)">Replace All</button></div>
      <small v-if="regexp">Groups: $1, $2, ${name} · Entire match: $0 · Dollar: $$</small>
    </div>
    <div class="search-options"><label><input v-model="matchCase" type="checkbox">Match case</label><label><input v-model="wholeWord" type="checkbox">Whole word</label><label><input v-model="regexp" type="checkbox">Regular expression</label></div>
    <label>Search scope<select v-model="scope" aria-label="Search scope"><option value="notebook">Notebook</option><option value="page">Current page</option><option v-if="page.kind === 'sheet'" value="cell">Current cell</option></select></label>
    <div class="search-options"><label><input v-model="code" type="checkbox">Code</label><label><input v-model="text" type="checkbox">Text</label><label><input v-model="values" type="checkbox">Values</label></div>
    <div class="search-controls"><span role="status" data-testid="search-count">{{ busy ? 'Searching…' : !query ? 'Enter a search query' : `${result?.matches.length || 0}${result && !result.complete ? '+' : ''} matches` }}</span><button aria-label="Previous match" :disabled="!result?.matches.length" @click="step(-1)">↑</button><button aria-label="Next match" :disabled="!result?.matches.length" @click="step(1)">↓</button><button aria-label="Refresh search values" @click="emit('refresh'); schedule()">↻</button></div>
    <small v-if="result?.matches.length" aria-label="Current match">{{ selected + 1 }} of {{ result.matches.length }}</small>
    <p v-if="replacementStatus" class="source-note" role="status">{{ replacementStatus }}</p>
    <p v-if="error" class="source-error" role="alert">{{ error }}</p>
    <p v-else-if="result && !result.complete" class="source-note" role="status">Partial search: {{ result.limitReasons.join(', ') }}. Refine query or scope.</p>
    <details v-if="notices.length"><summary>Search coverage</summary><p v-for="notice in notices" :key="notice" class="source-note">{{ notice }}</p></details>
    <div ref="scroller" class="search-results" role="list" aria-label="Search matches" @scroll="scrollTop = ($event.target as HTMLElement).scrollTop">
      <div class="search-results-spacer" :style="{ height: (result?.matches.length || 0) * rowHeight + 'px' }">
      <button v-for="{ match, index } in visibleMatches" :key="match.fieldKey + ':' + match.rangeUtf16.start + ':' + match.rangeUtf16.end" class="plain search-match" :class="{ selected: selected === index }" :style="{ top: index * rowHeight + 'px' }" :data-search-index="index" role="listitem" @click="reveal(match, index)" @keydown.down.prevent="step(1)" @keydown.up.prevent="step(-1)">
        <strong>{{ searchFieldLabel(fieldIndex.get(match.fieldKey)!) }}</strong>
        <small>{{ fieldIndex.get(match.fieldKey)!.representation }} · {{ searchMatchPosition(fieldIndex.get(match.fieldKey)!, match) }}<template v-if="replaceOpen && !replaceableField(fieldIndex.get(match.fieldKey)!)"> · Read-only</template></small>
        <code><template v-for="(segment, i) in searchSegments(match.snippet, match.snippetRangesUtf16)" :key="i"><mark v-if="segment.match">{{ segment.caret ? '▏' : segment.text }}</mark><template v-else>{{ segment.text }}</template></template></code>
      </button>
      </div>
    </div>
    <div v-if="preview" class="search-preview"><strong>Matched text · {{ preview.field.representation }}</strong><pre><template v-for="(segment, i) in searchSegments(preview.field.text.slice(0, 16384), [preview.match.rangeUtf16])" :key="i"><mark v-if="segment.match">{{ segment.caret ? '▏' : segment.text }}</mark><template v-else>{{ segment.text }}</template></template></pre></div>
  </aside>
</template>
