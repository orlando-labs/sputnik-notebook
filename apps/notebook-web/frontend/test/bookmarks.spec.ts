import { expect, test, type Page } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { bookmarkAt, bookmarkRange, bookmarkTargetKey, parseBookmarks, rebaseBookmark, resolveBookmark } from '../src/bookmarks'
import type { NotebookDocument } from '../src/notebook'
import { parseNotebook } from '../src/notebook'

const target = { kind: 'sheet' as const, ownerId: 'main', cellId: '9007199254740993' }
test('bookmarks follow edits and restore UTF-16 selections from shared fixtures', () => {
  const fixtures = JSON.parse(readFileSync(new URL('../../../../tests/fixtures/notebook-bookmarks/anchors.json', import.meta.url), 'utf8'))
  for (const fixture of fixtures) {
    const bookmark = bookmarkAt(target, fixture.source, fixture.line, fixture.name)
    const updated = rebaseBookmark(bookmark, fixture.source, fixture.edited)
    expect(updated.line, fixture.name).toBe(fixture.expectedLine)
    expect(updated.text, fixture.name).toBe(fixture.expectedText)
    const range = bookmarkRange(updated, fixture.edited)
    expect(fixture.edited.slice(range.start, range.end), fixture.name).toBe(fixture.expectedText)
    expect(parseBookmarks(JSON.stringify([updated]))).toEqual([updated])
  }
  const duplicate = bookmarkAt(target, 'a\nrepeat\nb\nrepeat\nc', 3, 'duplicate')
  expect(resolveBookmark(duplicate, 'intro\na\nrepeat\nb\nrepeat\nc')).toBe(4)
  expect(bookmarkTargetKey(target)).not.toBe(bookmarkTargetKey({ ...target, ownerId: 'other' }))
  expect(parseBookmarks('{broken')).toEqual([])
  expect(parseBookmarks(JSON.stringify([{ ...duplicate, line: -1 }, duplicate, duplicate]))).toEqual([duplicate])
  const portable = readFileSync(new URL('../../../../tests/fixtures/notebook-bookmarks/portable.json', import.meta.url), 'utf8')
  const parsed = parseNotebook({ revision: 'a'.repeat(64), document: portable })
  expect(parsed.bookmarks?.map(item => item.id)).toEqual(['bookmark_web_cell', '3EACF6B2-C8DB-4C59-93BE-B068551207D3'])
  expect(bookmarkAt(target, 'x'.repeat(239) + '😀', 0, 'unicode').text).toBe('x'.repeat(239))
})

async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}
async function setup(page: Page) {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click()
  await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const project = (await (await request(page, '/api/projects', 'POST', { title: `Bookmarks ${crypto.randomUUID()}` })).json()).project
  const endpoint = `/api/projects/${project.id}/notebook`
  await request(page, endpoint, 'POST', {})
  const initial = (await (await request(page, endpoint)).json()).notebook
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Bookmarks', active_sheet: 'main',
    sheets: [{ id: 'main', title: 'Main', cells: [{ id: '9007199254740993', kind: 'code', source: 'head = 1\n# 😀 target\ntail = 2\n', mode: 'manual' }] }, { id: 'other', title: 'Other', cells: [{ id: '1', kind: 'code', source: '# other sheet\n', mode: 'manual' }] }],
    modules: [{ id: 'models.reader', path: 'modules/reader.spu' }], auto_imports: [], inputs: [], dependencies: [], boards: [] }
  const saved = await request(page, endpoint, 'PUT', { command_id: crypto.randomUUID(), base_revision: initial.revision, document: JSON.stringify(document), changes: { 'modules/reader.spu': { encoding: 'utf8', data: 'package models.reader\n# module target\n' } } })
  expect(saved.status(), await saved.text()).toBe(200)
  await page.goto(`/projects/${project.id}`)
  return { project, endpoint, revision: (await saved.json()).notebook.revision }
}

test('gutter and shortcuts persist cell and module bookmarks in the notebook and transfer through archives', async ({ page, browser }) => {
  const { endpoint, revision } = await setup(page)
  const code = page.getByLabel('Code cell 1', { exact: true })
  await expect(code).toBeVisible()
  await page.getByRole('button', { name: 'Add bookmark at line 2', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('Unsaved changes')
  await expect(page.getByRole('button', { name: 'Remove bookmark at line 2', exact: true })).toHaveAttribute('aria-pressed', 'true')
  const list = page.getByRole('list', { name: 'Code bookmarks', exact: true })
  await page.getByText('Bookmarks (1)', { exact: true }).click()
  await expect(list.getByRole('listitem')).toHaveCount(1)
  await code.fill('intro = 0\nhead = 1\n# 😀 target\ntail = 2\n')
  await expect(list).toContainText('Line 3')
  await page.getByRole('navigation', { name: 'Sheets', exact: true }).getByRole('button', { name: /Other/ }).click()
  await expect(page.getByRole('button', { name: 'Remove bookmark at line 1', exact: true })).toHaveCount(0)
  await list.getByRole('button', { name: /^Main.*Line 3/ }).click()
  await expect(code).toBeFocused()
  expect(await code.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('# 😀 target')
  await page.getByRole('navigation', { name: 'Project files', exact: true }).getByRole('button', { name: 'models.reader', exact: true }).click()
  const module = page.getByLabel('Module models.reader', { exact: true })
  await module.focus()
  await module.evaluate((node: HTMLTextAreaElement) => { node.setSelectionRange(node.value.indexOf('#'), node.value.indexOf('#')) })
  await page.keyboard.press('Control+F2')
  await expect(list.getByRole('listitem')).toHaveCount(2)
  await module.fill('package models.reader\n# inserted\n# module target\n')
  await expect(list).toContainText('models.reader · Line 3')
  await page.keyboard.press('F2')
  await expect(code).toBeFocused()
  await page.keyboard.press('Shift+F2')
  await expect(module).toBeFocused()
  expect(await module.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('# module target')
  expect((await (await request(page, endpoint)).json()).notebook.revision).toBe(revision)
  await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
  const saved = (await (await request(page, endpoint)).json()).notebook
  const savedDocument = JSON.parse(saved.document)
  expect(savedDocument.bookmarks).toHaveLength(2)
  expect(savedDocument.bookmarks[0]).toMatchObject({ kind: 'sheet', ownerId: 'main', cellId: '9007199254740993', line: 2 })
  expect(savedDocument.bookmarks[1]).toMatchObject({ kind: 'module', ownerId: 'models.reader', line: 2 })
  const archiveResponse = await request(page, endpoint + '/archive?revision=' + saved.revision)
  expect(archiveResponse.ok()).toBe(true)
  const archive = (await archiveResponse.body()).toString('base64')
  const inspection = await request(page, '/api/imports/inspect', 'POST', { archive })
  expect(inspection.ok()).toBe(true)
  const { fingerprint } = await inspection.json()
  const imported = await request(page, '/api/imports', 'POST', { command_id: crypto.randomUUID(), title: 'Transferred bookmarks', fingerprint, archive })
  expect(imported.ok(), await imported.text()).toBe(true)
  const copy = (await imported.json()).project
  const freshContext = await browser.newContext({ baseURL: new URL(page.url()).origin })
  try {
    const fresh = await freshContext.newPage()
    await fresh.goto('/'); await fresh.getByRole('button', { name: 'Continue with GitHub' }).click(); await fresh.getByRole('button', { name: 'Sign in as Bob' }).click()
    await expect(fresh.getByTestId('account-name')).toHaveText('Bob')
    const bob = (await (await request(fresh, '/api/session')).json()).account
    const shared = await request(page, `/api/projects/${copy.id}/memberships`, 'POST', { account_id: bob.id, role: 'viewer' })
    expect(shared.ok()).toBe(true)
    await fresh.goto(`/projects/${copy.id}`)
    await fresh.getByText('Bookmarks (2)', { exact: true }).click()
    const freshList = fresh.getByRole('list', { name: 'Code bookmarks', exact: true })
    await freshList.getByRole('button', { name: /^models.reader.*Line 3/ }).click()
    const freshModule = fresh.getByLabel('Module models.reader', { exact: true })
    await expect(freshModule).toBeFocused()
    expect(await freshModule.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('# module target')
    await expect(fresh.getByTestId('notebook-save-status')).toHaveText('All changes saved')
    await expect(freshList.getByRole('button', { name: /^Remove bookmark:/ })).toHaveCount(0)
    await expect(fresh.getByRole('button', { name: 'Add bookmark at line 1', exact: true })).toBeDisabled()
  } finally { await freshContext.close() }
  await page.reload()
  await page.getByText('Bookmarks (2)', { exact: true }).click()
  await expect(list.getByRole('listitem')).toHaveCount(2)
  await list.getByRole('button', { name: /^models.reader.*Line 3/ }).click()
  await expect(module).toBeFocused()
  await page.screenshot({ path: '/private/tmp/sputnik-bookmarks-web.png', fullPage: true })
  await page.keyboard.press('Control+F2')
  await expect(list.getByRole('listitem')).toHaveCount(1)
  await list.getByRole('button', { name: /Remove bookmark:/ }).click()
  await expect(list.getByRole('listitem')).toHaveCount(0)
  await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
  await page.reload()
  await expect(page.getByText('Bookmarks (0)', { exact: true })).toBeVisible()
})

test('legacy local bookmarks migrate into the saved notebook once', async ({ page }) => {
  const { project, endpoint } = await setup(page)
  const legacy = bookmarkAt(target, 'head = 1\n# 😀 target\ntail = 2\n', 1, 'legacy_bookmark')
  const account = (await (await request(page, '/api/session')).json()).account
  const storageKey = `sputnik:code-bookmarks:v1:${encodeURIComponent(account.id)}:${encodeURIComponent(project.id)}`
  await page.evaluate(({ storageKey, legacy }) => localStorage.setItem(storageKey, JSON.stringify([legacy])), { storageKey, legacy })
  await page.reload()
  await expect(page.getByText('Bookmarks (1)', { exact: true })).toBeVisible()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('Unsaved changes')
  await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
  expect(JSON.parse((await (await request(page, endpoint)).json()).notebook.document).bookmarks[0].id).toBe('legacy_bookmark')
  expect(await page.evaluate(key => localStorage.getItem(key), storageKey)).toBeNull()
})
