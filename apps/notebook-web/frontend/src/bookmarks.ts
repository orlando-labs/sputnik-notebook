import { sourceLines } from './diagnostics'
import type { InjectionKey, Ref } from 'vue'

export interface BookmarkTarget { kind: 'sheet' | 'module'; ownerId: string; cellId?: string }
export interface CodeBookmark extends BookmarkTarget {
  id: string; line: number; text: string; before: string; after: string
}
export interface BookmarkContext {
  entries: Ref<CodeBookmark[]>
  canEdit(): boolean
  toggle(target: BookmarkTarget, source: string, line: number): void
  lines(target: BookmarkTarget, source: string): number[]
}
export const notebookBookmarksKey: InjectionKey<BookmarkContext> = Symbol('notebook-bookmarks')
export const bookmarkTargetKey = (target: BookmarkTarget) => JSON.stringify([target.kind, target.ownerId, target.cellId || ''])
const rows = (source: string) => source.split(/\r\n|[\r\n]/)
const excerpt = (text = '') => text.slice(0, 240).replace(/[\uD800-\uDBFF]$/, '')

export function bookmarkAt(target: BookmarkTarget, source: string, line: number, id: string): CodeBookmark {
  const lines = rows(source)
  line = Math.max(0, Math.min(Math.trunc(line), lines.length - 1))
  return { ...target, id, line, text: excerpt(lines[line]), before: excerpt(lines[line - 1]), after: excerpt(lines[line + 1]) }
}
// Context distinguishes repeated code lines without storing a second source copy.
export function resolveBookmark(bookmark: CodeBookmark, source: string): number {
  const lines = rows(source), expected = Math.min(bookmark.line, lines.length - 1)
  let best = expected, score = -Infinity
  for (let line = 0; line < lines.length; line++) {
    if (excerpt(lines[line]) !== bookmark.text) continue
    const context = Number(excerpt(lines[line - 1]) === bookmark.before) + Number(excerpt(lines[line + 1]) === bookmark.after)
    const candidate = context * (lines.length + 1) - Math.abs(line - expected)
    if (candidate > score) { best = line; score = candidate }
  }
  return best
}
export function rebaseBookmark(bookmark: CodeBookmark, oldSource: string | undefined, source: string): CodeBookmark {
  if (oldSource === undefined) return bookmarkAt(bookmark, source, resolveBookmark(bookmark, source), bookmark.id)
  if (oldSource === source) return bookmark
  const old = rows(oldSource), next = rows(source)
  let prefix = 0, suffix = 0
  while (prefix < Math.min(old.length, next.length) && old[prefix] === next[prefix]) prefix++
  while (suffix < Math.min(old.length, next.length) - prefix && old[old.length - 1 - suffix] === next[next.length - 1 - suffix]) suffix++
  let line = bookmark.line
  if (line >= old.length - suffix) line += next.length - old.length
  else if (line >= prefix) {
    const end = next.length - suffix
    line = Math.min(line, Math.max(prefix, end - 1))
    const candidates = next.slice(prefix, end).flatMap((text, index) => excerpt(text) === bookmark.text ? [prefix + index] : [])
    if (candidates.length) line = candidates.reduce((a, b) => Math.abs(a - line) <= Math.abs(b - line) ? a : b)
  }
  return bookmarkAt(bookmark, source, line, bookmark.id)
}
export function bookmarkRange(bookmark: CodeBookmark, source: string) {
  const line = resolveBookmark(bookmark, source), { starts, ends } = sourceLines(source)
  return { start: starts[line]!, end: ends[line]! }
}
export function parseBookmarks(value: string | null): CodeBookmark[] {
  try {
    const entries: unknown = JSON.parse(value || '[]')
    if (!Array.isArray(entries)) return []
    const ids = new Set<string>(), locations = new Set<string>()
    return entries.filter((item): item is CodeBookmark => {
      if (!item || !['sheet', 'module'].includes(item.kind) || typeof item.ownerId !== 'string' || !item.ownerId ||
          (item.kind === 'sheet' && (typeof item.cellId !== 'string' || !item.cellId)) || typeof item.id !== 'string' || !item.id ||
          !Number.isSafeInteger(item.line) || item.line < 0 || !['text', 'before', 'after'].every(key => typeof item[key] === 'string' && item[key].length <= 240)) return false
      const location = bookmarkTargetKey(item) + ':' + item.line
      if (ids.has(item.id) || locations.has(location)) return false
      ids.add(item.id); locations.add(location); return true
    }).slice(0, 2000)
  } catch { return [] }
}
