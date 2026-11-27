import { documentJSON, parseDocumentJSON } from './document-json'
import type { NotebookDocument } from './notebook'
import type { BoardComponent } from './boards'
import { replaceText, scalarBoundary, type TextContent } from './rich-text'
import { replaceableField, validSearchTarget, type SearchField, type SearchReplacement } from './search'

// Prepare a full draft before publishing any mutation. Offsets refer to the
// original UTF-16 buffer, so descending edits never move another match.
export function prepareSearchReplacement(document: NotebookDocument, entries: SearchReplacement[], currentFields: SearchField[], modules: Record<string, string>) {
  const next = parseDocumentJSON(documentJSON(document)) as NotebookDocument
  const fields = new Map(currentFields.map(field => [field.key, field])), groups = new Map<string, SearchReplacement[]>()
  const moduleChanges: Record<string, string> = Object.create(null)
  for (const entry of entries) {
    if (!replaceableField(entry.field)) throw new Error('This match is read-only.')
    const group = groups.get(entry.field.key) || []; group.push(entry); groups.set(entry.field.key, group)
  }
  for (const hits of groups.values()) {
    const field = hits[0]!.field, origin = field.origin
    const current = origin.kind === 'module' && origin.modulePath && modules[origin.modulePath] !== undefined ? { ...field, text: modules[origin.modulePath]! } : fields.get(field.key)
    hits.sort((a, b) => a.match.rangeUtf16.start - b.match.rangeUtf16.start || a.match.rangeUtf16.end - b.match.rangeUtf16.end)
    let end = 0
    for (const { match } of hits) {
      const range = match.rangeUtf16
      if (!validSearchTarget(field, current, match) || typeof match.replacement !== 'string' || range.start < end || !scalarBoundary(field.text, range.start) || !scalarBoundary(field.text, range.end))
        throw new Error('Match changed. Refresh search before replacing.')
      end = range.end
    }
    const replace = (content: TextContent): TextContent => {
      for (const { match } of [...hits].reverse()) {
        const { start, end } = match.rangeUtf16
        content = content.formatting ? replaceText(content, { start, length: end - start }, match.replacement!) : { ...content, source: content.source.slice(0, start) + match.replacement + content.source.slice(end) }
      }
      return content
    }
    if (origin.kind === 'module') {
      if (!next.modules?.some(module => module.id === origin.ownerId && module.path === origin.modulePath)) throw new Error('Module changed. Refresh search.')
      moduleChanges[origin.modulePath!] = replace({ source: field.text }).source
    } else if (origin.kind === 'sheet') {
      const cell = next.sheets.find(sheet => sheet.id === origin.ownerId)?.cells.find(cell => cell.id === origin.cellId)
      if (!cell || !['code', 'text'].includes(cell.kind)) throw new Error('This cell is not editable.')
      const changed = replace({ source: cell.source, ...(cell.kind === 'text' ? { formatting: cell.formatting } : {}) })
      cell.source = changed.source
      if (cell.kind === 'text') { if (changed.formatting === undefined) delete cell.formatting; else cell.formatting = changed.formatting }
    } else {
      const board = next.boards?.find(board => board.id === origin.ownerId)
      if (!board) throw new Error('Board changed. Refresh search.')
      if (!origin.componentId) { board.title = replace({ source: board.title }).source; continue }
      let components = board.components
      for (const step of origin.panelPath) {
        const panel = components.find(component => component.id === step.componentId)?.panels?.find(panel => panel.id === step.panelId)
        if (!panel) throw new Error('Panel changed. Refresh search.')
        components = panel.components
      }
      const component = components.find(component => component.id === origin.componentId)
      if (!component) throw new Error('Component changed. Refresh search.')
      if (field.representation === 'source') {
        if (!component.text_content) throw new Error('Component text changed. Refresh search.')
        component.text_content = replace(component.text_content)
      } else {
        const panel = component.panels?.find(panel => `panel.${panel.id}.title` === origin.field)
        if (panel) panel.title = replace({ source: panel.title }).source
        else replaceLabel(component, origin.field.split('.'), replace({ source: field.text }).source)
      }
    }
  }
  return { document: next, modules: moduleChanges }
}

function replaceLabel(component: BoardComponent, path: string[], value: string) {
  let object: any = component
  for (const key of path.slice(0, -1)) {
    if (!object || !Object.hasOwn(object, key)) throw new Error('Search field changed. Refresh search.')
    object = object[key]
  }
  const key = path.at(-1)!
  if (!object || !Object.hasOwn(object, key) || typeof object[key] !== 'string') throw new Error('Search field changed. Refresh search.')
  object[key] = value
}
