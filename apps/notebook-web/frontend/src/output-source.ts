import type { InjectionKey } from 'vue'
import type { CellResult } from './execution'
import type { NotebookDocument } from './notebook'
import type { SearchNavigation } from './search'
import { sourceLines } from './diagnostics'

export type OutputSource = { line: number; label: string } & (
  { kind: 'cell'; sheetId: string; cellId: string } |
  { kind: 'module'; moduleId: string; path: string })
export const outputNavigationKey: InjectionKey<{
  source: (event: CellResult['output'][number]) => OutputSource | undefined
  reveal: (source: OutputSource) => void
}> = Symbol('output-source')

export function outputSource(event: CellResult['output'][number], document: NotebookDocument | null, sheetId: string): OutputSource | undefined {
  const file = event.source_file, line = event.source_line
  if (!document || !file || !Number.isSafeInteger(line) || line! < 1) return
  const cellId = /^<isputnik-cell-([0-9]+)>$/.exec(file)?.[1]
  if (cellId) {
    const candidates = document.sheets.filter(sheet => sheet.cells.some(cell => cell.id === cellId))
    const sheet = candidates.find(sheet => sheet.id === sheetId) || (candidates.length === 1 ? candidates[0] : undefined)
    if (!sheet) return
    const index = sheet.cells.findIndex(cell => cell.id === cellId)
    return { kind: 'cell', sheetId: sheet.id, cellId, line: line!, label: `${sheet.id === sheetId ? '' : sheet.title + ' · '}Cell ${index + 1}:${line}` }
  }
  const module = document.modules?.find(module => module.path === file)
  if (module) return { kind: 'module', moduleId: module.id, path: module.path, line: line!, label: `${module.path}:${line}` }
}

export function outputSourceNavigation(target: OutputSource, documentId: string, text: string, id: number): SearchNavigation | undefined {
  const lines = sourceLines(text), line = target.line - 1
  if (line >= lines.starts.length) return
  const origin = target.kind === 'module'
    ? { kind: 'module' as const, ownerId: target.moduleId, modulePath: target.path }
    : { kind: 'sheet' as const, ownerId: target.sheetId, cellId: target.cellId }
  return { id, origin: { ...origin, documentId, title: target.label, panelPath: [], field: 'code' }, representation: 'source', text, range: { start: lines.starts[line]!, end: lines.ends[line]! } }
}
