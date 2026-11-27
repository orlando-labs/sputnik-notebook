import { expect, test, type Page } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { collectSearchFields, validSearchTarget } from '../src/search'
import type { NotebookDocument } from '../src/notebook'
import { emptyPresentation } from '../src/boards'
import { prepareSearchReplacement } from '../src/search-replacement'

async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}
async function setup(page: Page) {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click()
  await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const project = (await (await request(page, '/api/projects', 'POST', { title: `Search ${crypto.randomUUID()}` })).json()).project
  const endpoint = `/api/projects/${project.id}/notebook`
  await request(page, endpoint, 'POST', {})
  const initial = (await (await request(page, endpoint)).json()).notebook
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Search', active_sheet: 'main',
    sheets: [{ id: 'main', title: 'Same title', cells: [{ id: '9007199254740993', kind: 'code', source: 'answer = 42\n', mode: 'manual' }] }, { id: 'other', title: 'Same title', cells: [{ id: '1', kind: 'code', source: 'other = 42\n', mode: 'manual' }] }],
    modules: [{ id: 'models.reader', path: 'modules/reader.spu' }], auto_imports: [], inputs: [], dependencies: [],
    boards: [{ id: 'dashboard', title: 'Dashboard', sheet: 'main', columns: 1, rows: [{ id: 'r' }], components: [{ id: 'tabs', kind: 'tabs', title: 'Workspace', row: 'r', span: 12,
      panels: [{ id: 'one', title: 'First', rows: [], components: [] }, { id: 'two', title: 'Hidden panel', rows: [{ id: 'inside' }], components: [{ id: 'note', kind: 'rich_text', title: 'Explanation', row: 'inside', span: 12, text_content: { source: 'deep_needle in inactive panel' } }] }] }] }] }
  const saved = await request(page, endpoint, 'PUT', { command_id: crypto.randomUUID(), base_revision: initial.revision, document: JSON.stringify(document), changes: { 'modules/reader.spu': { encoding: 'utf8', data: 'package models.reader\r\n# module_needle\r\n' } } })
  expect(saved.status(), await saved.text()).toBe(200)
  return { project, endpoint, notebook: (await saved.json()).notebook, document }
}
test('origin retains IDs, field identity and nested panel ancestry', () => {
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Book', sheets: [{ id: 'a', title: 'Same', cells: [{ id: '9007199254740993', kind: 'code', source: 'needle' }] }, { id: 'b', title: 'Same', cells: [{ id: '1', kind: 'code', source: 'needle' }] }],
    boards: [{ id: 'board', title: 'Board', sheet: 'a', columns: 1, components: [{ id: 'tabs', kind: 'tabs', title: 'Tabs', panels: [{ id: 'hidden', title: 'Hidden', rows: [], components: [{ id: 'note', kind: 'rich_text', title: 'Note', text_content: { source: 'needle' } }] }] }] }] }
  const fields = collectSearchFields(document, 'project').fields.filter(field => field.text === 'needle')
  expect(fields).toHaveLength(3); expect(new Set(fields.map(field => field.key)).size).toBe(3)
  expect(fields[0]!.origin.cellId).toBe('9007199254740993')
  expect(fields[2]!.origin.panelPath).toEqual([{ componentId: 'tabs', panelId: 'hidden', title: 'Hidden' }])
  const match = { fieldKey: fields[0]!.key, rangeUtf16: { start: 0, end: 6 }, location: { startLine: 1, startColumn: 1, endLine: 1, endColumn: 7 }, snippet: 'needle', snippetRangesUtf16: [{ start: 0, end: 6 }] }
  expect(validSearchTarget(fields[0]!, { ...fields[0]!, text: 'edited' }, match)).toBe(false)
  document.sheets[0]!.cells[0]!.source = ''
  expect(collectSearchFields(document, 'project').fields.some(field => field.origin.cellId === '9007199254740993' && field.text === '')).toBe(true)
})
test('rendered Markdown and published tables retain their text and row origin', () => {
  const state = emptyPresentation('snapshot'); state.ok = true
  state.text_values = [{ name: 'rate', value: 'a+b[0]', initialized: true, truncated: false }]
  state.rich.displays = [{ id: 'data', mime: 'application/vnd.sputnik.table+json', caption: 'Rows', width: 0, height: 0, table: { columns: [{ id: 'label', title: 'Label', type: 'text' }], rows: [{ id: 'stable-row', values: [{ kind: 'text', text: 'target' }] }], total_rows: '1', truncated: false } }]
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Text', sheets: [{ id: 'main', title: 'Main', cells: [{ id: '1', kind: 'code', source: 'rate = 1' }] }], boards: [{ id: 'board', title: 'Board', sheet: 'main', columns: 1, components: [{ id: 'note', kind: 'rich_text', title: 'Note', text_mode: 'markdown', text_content: { source: '**Rate** {{rate}}' } }, { id: 'data', kind: 'table', title: 'Data', cell: '1', table_id: 'data' }] }] }
  const fields = collectSearchFields(document, 'project', { main: { '1': state } }).fields
  expect(fields.find(field => field.representation === 'rendered')?.text).toBe('Rate a+b[0]')
  const target = fields.find(field => field.text === 'target')!
  expect(target.origin.componentId).toBe('data'); expect(target.origin.table?.rowID).toBe('stable-row'); expect(target.origin.table?.rowNumber).toBe(1)
  expect(target.origin.table?.snapshot.length).toBeLessThan(50)
})
test('shared PCRE2 fixtures through the real read-only endpoint', async ({ page }) => {
  const { project, endpoint, notebook, document } = await setup(page)
  const fixtures = JSON.parse(readFileSync(new URL('../../../../tests/fixtures/notebook-search/matches.json', import.meta.url), 'utf8'))
  for (const fixture of fixtures) {
    const fields = fixture.fields.map((field: { key: string; text: string }) => ({ ...field, origin: { documentId: project.id, kind: 'sheet', ownerId: 'main', title: fixture.name, panelPath: [], field: 'code' }, representation: 'source' }))
    const response = await request(page, endpoint + '/search', 'POST', { revision: notebook.revision, document: JSON.stringify(document), changes: {}, request: JSON.stringify({ ...fixture, fields, includeModules: false }) })
    expect(response.status(), await response.text()).toBe(200)
    const result = await response.json()
    expect(result.complete, fixture.name).toBe(true)
    expect(result.matches.map((match: any) => ({ fieldKey: match.fieldKey, start: match.rangeUtf16.start, end: match.rangeUtf16.end, line: match.location.startLine, column: match.location.startColumn })), fixture.name).toEqual(fixture.expected)
  }
  expect((await (await request(page, endpoint)).json()).notebook.revision).toBe(notebook.revision)
  const overlay = await request(page, endpoint + '/search', 'POST', { revision: notebook.revision, document: JSON.stringify(document), changes: { 'modules/reader.spu': { encoding: 'utf8', data: '# draft_module_needle\n' } }, request: JSON.stringify({ query: 'draft_module_needle', fields: [], includeModules: true }) })
  expect(overlay.status(), await overlay.text()).toBe(200)
  const overlayResult = await overlay.json()
  expect(overlayResult.matches).toHaveLength(1)
  expect(overlayResult.fields[0].origin.modulePath).toBe('modules/reader.spu')
  const forbidden = await request(page, endpoint + '/search', 'POST', { revision: notebook.revision, document: JSON.stringify({ ...document, modules: [{ id: 'private', path: 'permissions.json' }] }), changes: {}, request: JSON.stringify({ query: 'grants', fields: [] }) })
  expect(forbidden.status()).toBe(422)
  const requestId = crypto.randomUUID()
  const cancelled = await request(page, endpoint + '/search-cancel', 'POST', { request_id: requestId })
  expect(cancelled.status(), await cancelled.text()).toBe(200)
  const afterCancel = await request(page, endpoint + '/search', 'POST', { revision: notebook.revision, document: JSON.stringify(document), changes: {}, request: JSON.stringify({ requestId, query: 'needle', fields: [{ key: 'cancel', text: 'needle', origin: { documentId: project.id, kind: 'sheet', ownerId: 'main', title: 'Cancelled', panelPath: [], field: 'code' } }], includeModules: false }) })
  expect(afterCancel.status(), await afterCancel.text()).toBe(200)
  const cancelledResult = await afterCancel.json()
  expect(cancelledResult.complete).toBe(false); expect(cancelledResult.limitReasons).toContain('cancelled')
})
test('regexp reveals draft source, unopened module and inactive board panel', async ({ page }) => {
  const { project, endpoint, notebook } = await setup(page)
  await page.goto(`/projects/${project.id}`)
  const code = page.getByLabel('Code cell 1', { exact: true })
  await code.fill('# 😀я\nalpha = 42\nneedle = 5\n')
  await page.getByRole('button', { name: 'Find in Notebook', exact: true }).click()
  const panel = page.getByTestId('notebook-search-panel'), query = panel.getByLabel('Find text or regular expression', { exact: true })
  await panel.getByLabel('Regular expression', { exact: true }).check()
  await query.fill('needle\\s*=\\s*\\d+')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  const sourceMatch = panel.getByRole('listitem').first()
  await expect(sourceMatch).toContainText('Sheet · Same title'); await expect(sourceMatch).toContainText('ID 9007199254740993'); await expect(sourceMatch).toContainText('Line 3, column 1')
  await sourceMatch.click()
  expect(await code.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('needle = 5')
  await query.fill('(?<=# )module_needle')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await expect(panel.getByRole('listitem')).toContainText('modules/reader.spu')
  await panel.getByRole('listitem').click()
  const module = page.getByLabel('Module models.reader', { exact: true })
  await expect(module).toBeVisible()
  expect(await module.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('module_needle')
  await query.fill('deep_needle')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await expect(panel.getByRole('listitem')).toContainText('Hidden panel › Explanation')
  await panel.getByRole('listitem').click()
  await expect(page.getByRole('tab', { name: 'Hidden panel', exact: true })).toHaveAttribute('aria-selected', 'true')
  await expect(page.locator('[data-board-component="note"]')).toBeVisible()
  await expect(page.locator('[data-board-component="note"]')).toHaveClass(/search-target/)
  await query.fill('[')
  await expect(panel.getByRole('alert')).toBeVisible(); await expect(panel.getByRole('listitem')).toHaveCount(0)
  await expect(page.getByTestId('notebook-save-status')).toHaveText('Unsaved changes')
  expect((await (await request(page, endpoint)).json()).notebook.revision).toBe(notebook.revision)
})
test('value search opens the captured table page and exact stable row', async ({ page }) => {
  const { project, endpoint, notebook, document } = await setup(page)
  const rows = Array.from({ length: 120 }, (_, i) => [i === 119 ? 'table_target' : `item_${i}`])
  document.sheets[0]!.cells[0]!.id = '7'
  document.sheets[0]!.cells[0]!.source = JSON.stringify(rows.map(row => ({ label: row[0] }))) + '\n'
  document.boards![0]!.rows!.push({ id: 'table_row' })
  document.boards![0]!.components.push({ id: 'metrics', kind: 'table', title: 'Metrics', cell: '7', row: 'table_row', span: 12 })
  const saved = await request(page, endpoint, 'PUT', { command_id: crypto.randomUUID(), base_revision: notebook.revision, document: JSON.stringify(document), changes: {} })
  expect(saved.status(), await saved.text()).toBe(200)
  await page.goto(`/projects/${project.id}`)
  await page.getByRole('button', { name: 'Run All', exact: true }).click()
  await expect(page.getByTestId('rich-table').first()).toBeVisible({ timeout: 30_000 })
  await page.getByRole('navigation', { name: 'Boards', exact: true }).getByRole('button', { name: 'Dashboard', exact: true }).click()
  await page.getByRole('button', { name: 'Find in Notebook', exact: true }).click()
  const panel = page.getByTestId('notebook-search-panel')
  await panel.getByLabel('Search scope', { exact: true }).selectOption('page')
  await panel.getByLabel('Code', { exact: true }).uncheck(); await panel.getByLabel('Values', { exact: true }).check()
  await panel.getByLabel('Find text or regular expression').fill('table_target')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await expect(panel.getByRole('listitem')).toContainText('Snapshot row 120')
  await panel.getByRole('listitem').click()
  const row = page.locator('[data-board-component="metrics"] tr[aria-selected="true"]')
  await expect(row).toHaveText('table_target')
  await expect(panel.getByLabel('Find text or regular expression')).toBeInViewport()
  await panel.getByRole('button', { name: 'Toggle Replace', exact: true }).click()
  await expect(panel.getByRole('listitem')).toContainText('Read-only')
  await expect(panel.getByRole('button', { name: 'Replace', exact: true })).toBeDisabled()
  await expect(panel.getByRole('button', { name: 'Replace All', exact: true })).toBeDisabled()
  await page.screenshot({ path: '../build/notebook-search-table.png', fullPage: false })
})
test('unopened source beyond the editor preview reveals a read-only exact range', async ({ page }) => {
  const { project, endpoint, notebook, document } = await setup(page)
  const source = 'package large\n' + '# pad\n'.repeat(180000) + '# large_needle\n'
  document.modules!.push({ id: 'large', path: 'modules/large.s' })
  const saved = await request(page, endpoint, 'PUT', { command_id: crypto.randomUUID(), base_revision: notebook.revision, document: JSON.stringify(document), changes: { 'modules/large.s': { encoding: 'base64', data: Buffer.from(source).toString('base64') } } })
  expect(saved.status(), await saved.text()).toBe(200)
  await page.goto(`/projects/${project.id}`)
  await page.getByRole('button', { name: 'Find in Notebook', exact: true }).click()
  const panel = page.getByTestId('notebook-search-panel')
  await panel.getByLabel('Find text or regular expression').fill('large_needle')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await panel.getByRole('listitem').click()
  const editor = page.getByLabel('Module large', { exact: true })
  await expect(editor).toHaveAttribute('readonly', '')
  expect(await editor.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('large_needle')
})

test('replacement plans reject stale buffers and keep Unicode, CRLF and rich text spans', () => {
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Book', sheets: [{ id: 'a', title: 'Sheet', cells: [{ id: '1', kind: 'text', source: '😀 needle bold\r\n', formatting: { version: 1, runs: [{ start: 3, length: 11, bold: true }] } }] }] }
  const fields = collectSearchFields(document, 'project').fields, field = fields[0]!
  const match = { fieldKey: field.key, rangeUtf16: { start: 3, end: 9 }, location: { startLine: 1, startColumn: 3, endLine: 1, endColumn: 9 }, snippet: field.text, snippetRangesUtf16: [], replacement: 'replacement' }
  const prepared = prepareSearchReplacement(document, [{ field, match }], fields, {})
  expect(prepared.document.sheets[0]!.cells[0]!.source).toBe('😀 replacement bold\r\n')
  expect(prepared.document.sheets[0]!.cells[0]!.formatting).toMatchObject({ runs: [{ start: 3, length: 16, bold: true }] })
  expect(document.sheets[0]!.cells[0]!.source).toBe('😀 needle bold\r\n')
  expect(() => prepareSearchReplacement(document, [{ field, match }], [{ ...field, text: 'newer' }], {})).toThrow(/Match changed/)
  expect(() => prepareSearchReplacement(document, [{ field, match: { ...match, rangeUtf16: { start: 1, end: 2 } } }], fields, {})).toThrow(/Match changed/)
})

test('replace one navigates forward and back, retains focus and deletes all remaining matches', async ({ page }) => {
  const { project, endpoint, notebook } = await setup(page)
  await page.goto(`/projects/${project.id}`)
  const code = page.getByLabel('Code cell 1', { exact: true })
  await code.fill('# 😀 needle needle\n# needle\n')
  await code.focus(); await page.keyboard.press('Control+h')
  const panel = page.getByTestId('notebook-search-panel'), query = panel.getByLabel('Find text or regular expression'), replacement = panel.getByLabel('Replace with', { exact: true })
  await query.fill('needle'); await replacement.fill('next')
  await expect(panel.getByTestId('search-count')).toHaveText('3 matches')
  await replacement.press('Enter')
  await expect(code).toHaveValue('# 😀 next needle\n# needle\n')
  await expect(panel.getByTestId('search-count')).toHaveText('2 matches')
  await expect(replacement).toBeFocused()
  expect(await code.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('needle')
  await panel.getByRole('button', { name: 'Previous match', exact: true }).click()
  await replacement.focus(); await replacement.press('Shift+Enter')
  await expect(code).toHaveValue('# 😀 next needle\n# next\n')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await expect(replacement).toBeFocused()
  await replacement.fill('')
  await expect(panel.getByRole('button', { name: 'Replace All', exact: true })).toBeEnabled()
  await panel.getByRole('button', { name: 'Replace All', exact: true }).click()
  await expect(code).toHaveValue('# 😀 next \n# next\n')
  await expect(panel.getByTestId('search-count')).toHaveText('0 matches')
  expect((await (await request(page, endpoint)).json()).notebook.revision).toBe(notebook.revision)
  await code.fill('# 😀\n')
  await panel.getByLabel('Regular expression', { exact: true }).check()
  await query.fill('(?=😀)'); await replacement.fill('x')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await panel.getByRole('button', { name: 'Replace All', exact: true }).click()
  await expect(code).toHaveValue('# x😀\n')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await code.fill('a'.repeat(10001))
  await panel.getByLabel('Regular expression', { exact: true }).uncheck()
  await query.fill('a')
  await expect(panel.getByTestId('search-count')).toHaveText('10000+ matches')
  await expect(panel.getByRole('button', { name: 'Replace All', exact: true })).toBeDisabled()
})

test('regexp Replace All updates unopened modules and nested board text as one unsaved draft', async ({ page }) => {
  const { project, endpoint, notebook } = await setup(page)
  await page.goto(`/projects/${project.id}`)
  await page.getByLabel('Code cell 1', { exact: true }).fill('# sheet_needle sheet_needle\n')
  await page.getByRole('button', { name: 'Find in Notebook', exact: true }).click()
  const panel = page.getByTestId('notebook-search-panel')
  await panel.getByRole('button', { name: 'Toggle Replace', exact: true }).click()
  await panel.getByLabel('Regular expression', { exact: true }).check()
  await panel.getByLabel('Find text or regular expression').fill('(?<prefix>sheet|module|deep)_needle')
  await panel.getByLabel('Replace with', { exact: true }).fill('${prefix}_done')
  await expect(panel.getByTestId('search-count')).toHaveText('4 matches')
  await panel.getByRole('button', { name: 'Replace All', exact: true }).click()
  await expect(panel.getByTestId('search-count')).toHaveText('0 matches')
  await expect(page.getByTestId('notebook-save-status')).toHaveText('Unsaved changes')
  expect((await (await request(page, endpoint)).json()).notebook.revision).toBe(notebook.revision)
  await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
  const stored = (await (await request(page, endpoint)).json()).notebook
  const saved = JSON.parse(stored.document) as NotebookDocument
  expect(saved.sheets[0]!.cells[0]!.source).toBe('# sheet_done sheet_done\n')
  expect(saved.boards![0]!.components[0]!.panels![1]!.components[0]!.text_content!.source).toBe('deep_done in inactive panel')
  const module = await request(page, endpoint + `/file?revision=${stored.revision}&path=modules%2Freader.spu`)
  expect((await module.json()).text).toBe('package models.reader\r\n# module_done\r\n')
})

test('form designer never embeds notebook search or opens it with a shortcut', async ({ page }) => {
  const { project } = await setup(page)
  await page.goto(`/projects/${project.id}`)
  await page.getByRole('button', { name: 'Find in Notebook', exact: true }).click()
  const panel = page.getByTestId('notebook-search-panel')
  await panel.getByLabel('Find text or regular expression').fill('deep_needle')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
  await panel.getByRole('listitem').click()
  await page.getByRole('button', { name: 'Design board Dashboard', exact: true }).click()
  const designer = page.getByRole('dialog', { name: 'Board Designer', exact: true })
  await expect(designer).toBeVisible()
  await expect(designer.getByTestId('notebook-search-panel')).toHaveCount(0)
  await page.keyboard.press('Control+Shift+f')
  await page.keyboard.press('Control+h')
  await expect(designer.getByTestId('notebook-search-panel')).toHaveCount(0)
  await expect(designer.getByLabel('Search components', { exact: true })).toBeVisible()
  await designer.getByRole('button', { name: 'Cancel', exact: true }).click()
  await expect(designer).not.toBeVisible()
  await expect(panel.getByLabel('Find text or regular expression')).toHaveValue('deep_needle')
  await expect(panel.getByTestId('search-count')).toHaveText('1 matches')
})
