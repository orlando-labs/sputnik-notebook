import type { NotebookDocument } from './notebook'
import type { BoardComponent, BoardContext } from './boards'
import { boardPresentation, referenceID } from './boards'
import { markdownNodes, type MarkdownNode } from './markdown'
import { inlineText } from './rich-text'
import { interpolateInline, textVariables, type TextVariable } from './text-variables'
import type { CellPresentation } from './execution'
import type { TableSnapshot } from './rich'
import { displayTables, metricValue } from './displays'
import type { InputState } from './inputs'
import type { InjectionKey, Ref } from 'vue'

export interface SearchOrigin {
  documentId: string; kind: 'module' | 'sheet' | 'board'; ownerId: string; title: string
  modulePath?: string; cellId?: string; cellOrdinal?: number
  panelPath: { componentId: string; panelId: string; title: string }[]
  componentId?: string; componentTitle?: string; field: string
  table?: { snapshot: string; rowID?: string; columnID: string; rowNumber?: number }
}
export interface SearchField { key: string; origin: SearchOrigin; representation: 'source' | 'rendered' | 'label' | 'value' | 'log' | 'table'; text: string; contentVersion?: string; provenance?: { sheetId: string; cellId: string; binding?: string; previousRun?: boolean; stale?: boolean } }
export interface SearchRange { start: number; end: number }
export interface SearchMatch {
  fieldKey: string; rangeUtf16: SearchRange
  location: { startLine: number; startColumn: number; endLine: number; endColumn: number }
  snippet: string; snippetRangesUtf16: SearchRange[]
  replacement?: string
}
export interface SearchResponse { matches: SearchMatch[]; fields: SearchField[]; complete: boolean; limitReasons: string[]; error?: string; errorOffsetUtf16?: number; missingSources?: string[] }
export interface SearchNavigation { id: number; origin: SearchOrigin; representation: string; text: string; range: SearchRange; focus?: boolean }
export interface SearchReplacement { match: SearchMatch; field: SearchField }
export const replaceableField = (field: SearchField) => field.representation === 'source' && (field.origin.kind !== 'module' || new TextEncoder().encode(field.text).length <= 1048576) || field.origin.kind === 'board' && field.representation === 'label' && field.origin.field !== 'input.title'
export interface SearchPage { kind: string; ownerId: string; cellId?: string }
export const searchNavigationKey: InjectionKey<Ref<SearchNavigation | undefined>> = Symbol('notebook-search')
export function searchTableVersion(table: TableSnapshot) {
  const text = JSON.stringify([table.columns.map(column => column.id), table.rows.map(row => [row.id, row.values.map(value => value.text)])])
  let a = 0x811c9dc5, b = 0x9e3779b9
  for (let i = 0; i < text.length; i++) { a = Math.imul(a ^ text.charCodeAt(i), 16777619); b = Math.imul(b ^ text.charCodeAt(i), 2246822519) }
  return `${text.length}:${(a >>> 0).toString(16)}:${(b >>> 0).toString(16)}`
}
export const valueField = (field: SearchField) => ['value', 'log', 'table'].includes(field.representation)
export function searchOriginLabel(origin: SearchOrigin) {
  return [`${origin.kind[0]!.toUpperCase() + origin.kind.slice(1)} · ${origin.title}`, origin.modulePath,
    origin.cellId && `Cell ${origin.cellOrdinal ?? origin.cellId} · ID ${origin.cellId}`,
    ...origin.panelPath.map(panel => panel.title), origin.componentTitle || origin.componentId, origin.table ? 'Table' : origin.field].filter(Boolean).join(' › ')
}
export function searchFieldLabel(field: SearchField) {
  const p = field.provenance
  return searchOriginLabel(field.origin) + (p ? ` ← Sheet ${p.sheetId} · Cell ${p.cellId}${p.binding ? ` · ${p.binding}` : ''}${p.previousRun ? ' · Previous run' : p.stale ? ' · Stale' : ''}` : '')
}
export function searchMatchPosition(field: SearchField, match: SearchMatch) {
  if (field.origin.table) return `${field.origin.table.rowNumber ? `Snapshot row ${field.origin.table.rowNumber} · ` : ''}Column ${field.origin.table.columnID}`
  if (['label', 'value'].includes(field.representation) && !/[\r\n]/.test(field.text)) return `Field ${field.origin.field}`
  return `Line ${match.location.startLine}, column ${match.location.startColumn}`
}
export function searchSegments(text: string, ranges: SearchRange[]) {
  const parts: { text: string; match: boolean; caret?: boolean }[] = []; let at = 0
  for (const range of ranges) {
    if (range.start < at || range.end > text.length || range.start < 0 || range.end < range.start) continue
    if (range.start > at) parts.push({ text: text.slice(at, range.start), match: false })
    parts.push({ text: text.slice(range.start, range.end), match: true, caret: range.start === range.end }); at = range.end
  }
  if (at < text.length) parts.push({ text: text.slice(at), match: false })
  return parts
}
function rendered(source: string, formatting: unknown, markdown: boolean, variables: TextVariable[]) {
  if (markdown) {
    const flatten = (node: MarkdownNode): string => node.text ?? (node.formula?.source || (node.tag === 'br' ? '\n' : (node.children || []).map(flatten).join('')))
    return markdownNodes(source, variables).map(flatten).join('\n')
  }
  return interpolateInline(inlineText({ source, formatting }, { start: 0, length: source.length }), variables).map(span => span.text).join('')
}
// The model is authoritative: inactive tabs and unmounted cells are included.
// Published values are immutable, already-loaded snapshots, never evaluated.
export function collectSearchFields(document: NotebookDocument, documentId: string, presentations: Record<string, Record<string, CellPresentation>> = {}, inputs?: InputState) {
  const fields: SearchField[] = [], notices: string[] = []
  const add = (origin: SearchOrigin, representation: SearchField['representation'], text: string, provenance?: SearchField['provenance']) => {
    if (!text && representation !== 'source') return
    const key = JSON.stringify([origin.kind, origin.ownerId, origin.cellId || '', origin.componentId || '', origin.field, representation])
    fields.push({ key, origin: { ...origin }, representation, text, provenance })
  }
  const table = (value: TableSnapshot | null | undefined, origin: SearchOrigin) => {
    if (!value) return
    const snapshot = searchTableVersion(value)
    for (const column of value.columns) add({ ...origin, field: `${origin.field}.table.column.${column.id}`, table: { snapshot, columnID: column.id } }, 'table', column.title)
    for (const [index, row] of value.rows.entries()) row.values.forEach((value, i) => add({ ...origin, field: `${origin.field}.table.row.${row.id}.column.${valueColumn(i)}`, table: { snapshot, rowID: row.id, columnID: valueColumn(i), rowNumber: index + 1 } }, 'table', value.text))
    function valueColumn(index: number) { return value!.columns[index]?.id || String(index) }
    if (value.truncated) notices.push(`${origin.title}: table snapshot is truncated`)
  }
  for (const sheet of document.sheets) for (const [index, cell] of sheet.cells.entries()) {
    const origin: SearchOrigin = { documentId, kind: 'sheet', ownerId: sheet.id, title: sheet.title, cellId: cell.id, cellOrdinal: index + 1, panelPath: [], field: cell.kind === 'code' ? 'code' : 'text' }
    add(origin, 'source', cell.source)
    if (cell.kind === 'text') {
      try {
        const plain = rendered(cell.source, cell.formatting, false, textVariables(sheet, presentations[sheet.id] || {}, cell.id))
        if (plain !== cell.source) add(origin, 'rendered', plain)
      } catch { notices.push(`${sheet.title}: rendered text unavailable`) }
    }
    const state = presentations[sheet.id]?.[cell.id]
    if (state) {
      add({ ...origin, field: 'result' }, 'value', state.result, { sheetId: sheet.id, cellId: cell.id, previousRun: state.previous_run, stale: state.stale })
      add({ ...origin, field: 'error' }, 'value', state.error)
      for (const [i, output] of state.output.entries()) add({ ...origin, field: `log.${i}.${output.stream}` }, 'log', output.text)
      table(state.rich.table, origin)
      if (state.result_format?.truncated) notices.push(`${sheet.title}: result snapshot is truncated`)
    }
  }
  const labelKeys = new Set(['title', 'label', 'caption', 'placeholder', 'help', 'unit', 'x_label', 'y_label', 'audio_name', 'image_series_caption', 'transcript'])
  function authored(value: unknown, origin: SearchOrigin, path = '') {
    if (Array.isArray(value)) value.forEach((child, i) => authored(child, origin, `${path}${i}.`))
    else if (value && typeof value === 'object') for (const key of Object.keys(value).sort()) {
      if (key === 'panels' || key === 'text_content') continue
      const child = (value as Record<string, unknown>)[key]
      if (labelKeys.has(key) && typeof child === 'string') add({ ...origin, field: path + key }, 'label', child)
      else if (child && typeof child === 'object') authored(child, origin, `${path}${key}.`)
    }
  }
  for (const board of document.boards || []) {
    const sheet = document.sheets.find(item => item.id === board.sheet), snapshots = presentations[board.sheet] || {}
    const variables = textVariables(sheet, snapshots)
    const base: SearchOrigin = { documentId, kind: 'board', ownerId: board.id, title: board.title, panelPath: [], field: 'title' }
    add(base, 'label', board.title)
    function walk(components: BoardComponent[], panelPath: SearchOrigin['panelPath']) {
      for (const component of components) {
        const origin: SearchOrigin = { ...base, panelPath, componentId: component.id, componentTitle: component.title, field: 'title' }
        authored(component, origin)
        const input = document.inputs?.find(item => item.id === component.input)
        if (input) {
          add({ ...origin, field: 'input.title' }, 'label', input.title)
          const raw = inputs?.values[input.id] ?? input.default_json
          if (raw !== undefined) { let displayed = raw; try { const value = JSON.parse(raw); if (typeof value === 'string') displayed = value } catch { /* Keep captured scalar spelling. */ }; add({ ...origin, field: 'input.value' }, 'value', displayed) }
        }
        if (component.text_content) {
          add({ ...origin, field: 'text' }, 'source', component.text_content.source)
          try {
            const plain = rendered(component.text_content.source, component.text_content.formatting, component.text_mode === 'markdown', variables)
            if (plain !== component.text_content.source) add({ ...origin, field: 'text' }, 'rendered', plain)
          } catch { notices.push(`${board.title} / ${component.title}: rendered text unavailable`) }
        }
        if (sheet) {
          const context = { sheet, presentations: snapshots, definitions: document.inputs || [], disabled: true, canRun: false, canExecute: false, identity: 'search', onApply: async () => false, onDirty: () => {}, onRun: () => {} } as BoardContext
          const state = boardPresentation(component, context)
          if (['text', 'metric', 'result'].includes(component.kind)) {
            const local = component.binding && state.text_values?.find(item => item.name === component.binding)
            const raw = local && local.value !== null ? local.value : state.result
            add({ ...origin, field: 'value' }, 'value', component.kind === 'metric' ? metricValue(raw, component.p1).text : raw, { sheetId: sheet.id, cellId: referenceID(component.cell), binding: component.binding, previousRun: state.previous_run, stale: state.stale })
          }
          if (component.kind === 'log') state.output.forEach((event, i) => add({ ...origin, field: `log.${i}.${event.stream}` }, 'log', event.text))
          if (component.kind === 'table') for (const item of displayTables(component, state.rich)) table(item.table, { ...origin, field: `published.${item.id}` })
          else if (component.kind === 'result') table(state.rich.table, origin)
          for (const item of state.rich.images) { add({ ...origin, field: `image.${item.id}.caption` }, 'value', item.caption); item.images.forEach((image, i) => add({ ...origin, field: `image.${item.id}.${i}.caption` }, 'value', image.caption)) }
          state.rich.progress.forEach(item => add({ ...origin, field: `progress.${item.id}` }, 'value', item.description))
          add({ ...origin, field: 'error' }, 'value', state.error)
        }
        if (component.package_component) notices.push(`${board.title} / ${component.title}: package internal text is unavailable; labels are searchable`)
        for (const panel of component.panels || []) {
          add({ ...origin, field: `panel.${panel.id}.title` }, 'label', panel.title)
          walk(panel.components, [...panelPath, { componentId: component.id, panelId: panel.id, title: panel.title }])
        }
      }
    }
    walk(board.components, [])
  }
  return { fields, notices }
}
export function validSearchTarget(field: SearchField, current: SearchField | undefined, match: SearchMatch) {
  return !!current && current.key === field.key && current.origin.documentId === field.origin.documentId && current.text === field.text &&
    match.rangeUtf16.start >= 0 && match.rangeUtf16.end >= match.rangeUtf16.start && match.rangeUtf16.end <= current.text.length
}
