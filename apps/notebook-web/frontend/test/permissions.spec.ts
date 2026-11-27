import { test, expect, type Page } from '@playwright/test'
import net from 'node:net'
import { mkdir, writeFile } from 'node:fs/promises'
import { inflateRawSync } from 'node:zlib'

test.beforeEach(() => test.skip(process.env.NOTEBOOK_WEB_TEST_ENVIRONMENTS !== '1', 'Requires the operator time.now/random.secure test policy'))
async function login(page: Page, user = 'Alice') {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click()
  await page.getByRole('button', { name: `Sign in as ${user}` }).click(); await expect(page.getByTestId('account-name')).toHaveText(user)
}
async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}
async function json(page: Page, path: string, method = 'GET', data?: unknown) {
  const response = await request(page, path, method, data); expect(response.ok(), await response.text()).toBe(true); return response.json()
}
async function rpc(method: string, params = {}): Promise<any> {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection(`${process.env.NOTEBOOK_WEB_TEST_CORE_ROOT}/agent.sock`); let body = ''
    socket.on('error', reject); socket.on('connect', () => socket.write(JSON.stringify({ method, params }) + '\n'))
    socket.on('data', chunk => { body += chunk; if (!body.includes('\n')) return; socket.end(); const response = JSON.parse(body.split('\n')[0]!); response.status === 200 ? resolve(response.data) : reject(new Error(JSON.stringify(response))) })
  })
}
async function setup(page: Page, two = false) {
  const { project } = await json(page, '/api/projects', 'POST', { title: 'Permissions ' + crypto.randomUUID() })
  let { notebook } = await json(page, `/api/projects/${project.id}/notebook`, 'POST', {})
  if (two) {
    const doc = JSON.parse(notebook.document); doc.sheets.push({ id: 'other', title: 'Other', cells: [{ id: '2', kind: 'code', source: '', mode: 'manual' }] })
    ;({ notebook } = await json(page, `/api/projects/${project.id}/notebook`, 'PUT', { command_id: crypto.randomUUID(), base_revision: notebook.revision, document: JSON.stringify(doc), changes: {} }))
  }
  const { projects } = await rpc('project.list')
  const core = projects.find((item: any) => item.title === project.title).id
  return { id: project.id as string, core: core as string, notebook }
}
async function grant(core: string, target: string, grants: string[]) {
  const book = target === '@book'
  const settings = await rpc(book ? 'worker.book_settings' : 'worker.settings', { project_id: core, ...(book ? {} : { sheet_id: target }) })
  await rpc(book ? 'worker.configure_book' : 'worker.configure', { project_id: core, command_id: crypto.randomUUID(), base_version: settings.version, grants,
    ...(book ? {} : { sheet_id: target, runtime_epoch: settings.runtime_epoch, environment_directory: '' }) })
}
function entries(zip: Buffer) {
  const result: Record<string, Buffer> = {}
  let end = zip.length - 22
  while (end >= 0 && zip.readUInt32LE(end) !== 0x06054b50) end--
  if (end < 0) throw new Error('Missing ZIP directory')
  let cursor = zip.readUInt32LE(end + 16)
  for (let i = 0; i < zip.readUInt16LE(end + 10); i++) {
    expect(zip.readUInt32LE(cursor)).toBe(0x02014b50)
    const method = zip.readUInt16LE(cursor + 10), size = zip.readUInt32LE(cursor + 20), length = zip.readUInt16LE(cursor + 28)
    const name = zip.subarray(cursor + 46, cursor + 46 + length).toString(), local = zip.readUInt32LE(cursor + 42)
    const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28), bytes = zip.subarray(start, start + size)
    result[name] = method === 8 ? inflateRawSync(bytes) : bytes
    cursor += 46 + length + zip.readUInt16LE(cursor + 30) + zip.readUInt16LE(cursor + 32)
  }
  return result
}
async function exported(page: Page, id: string, revision: string, draft = false) {
  const notebook = (await json(page, `/api/projects/${id}/notebook`)).notebook
  const response = await request(page, `/api/projects/${id}/notebook/${draft ? 'draft-archive' : 'archive?revision=' + revision}`, draft ? 'POST' : 'GET', draft ? { base_revision: revision, document: notebook.document, changes: {} } : undefined)
  expect(response.ok(), await response.text()).toBe(true)
  const archive = await response.body(), files = entries(archive)
  const path = Object.keys(files).find(path => path === 'permissions.json' || path.endsWith('/permissions.json'))
  return { archive, permissions: path ? JSON.parse(files[path]!.toString()) : null }
}
const review = (page: Page) => page.getByRole('dialog', { name: 'Notebook permissions', exact: true })

test('web exports carry current grants and revocations without saves; imports offer bulk review without authorizing requests', async ({ page }) => {
  await login(page); const p = await setup(page, true)
  await grant(p.core, '@book', ['time.now=*']); await grant(p.core, 'main', ['fs.read=/private/operator-only']); await grant(p.core, 'other', ['random.secure=*'])
  const first = await exported(page, p.id, p.notebook.revision)
  expect(first.permissions.workers).toEqual({ '@book': ['time.now=*'], 'sheet:main': ['fs.read=/private/operator-only'], 'sheet:other': ['random.secure=*'] })
  expect((await json(page, `/api/projects/${p.id}/notebook`)).notebook.revision).toBe(p.notebook.revision)
  await grant(p.core, 'other', [])
  expect((await exported(page, p.id, p.notebook.revision, true)).permissions.workers['sheet:other']).toEqual([])
  await grant(p.core, 'other', ['random.secure=*'])
  const { archive } = await exported(page, p.id, p.notebook.revision)
  const previousProjects = new Set((await rpc('project.list')).projects.map((item: any) => item.id))
  const inspection = await json(page, '/api/imports/inspect', 'POST', { archive: archive.toString('base64') })
  const imported = await json(page, '/api/imports', 'POST', { command_id: crypto.randomUUID(), title: 'Received ' + crypto.randomUUID(), fingerprint: inspection.fingerprint, archive: archive.toString('base64') })
  const { projects } = await rpc('project.list'), core = projects.find((item: any) => !previousProjects.has(item.id)).id
  expect((await rpc('worker.settings', { project_id: core, sheet_id: 'other' })).grants).toEqual([])
  await page.goto(`/projects/${imported.project.id}`)
  await expect(review(page)).toBeVisible(); await expect(review(page)).not.toContainText('operator-only')
  await review(page).getByRole('button', { name: 'None', exact: true }).click(); await expect(review(page).getByRole('button', { name: 'Apply selected grants' })).toBeDisabled()
  expect((await rpc('worker.settings', { project_id: core, sheet_id: 'other' })).grants).toEqual([])
  await review(page).getByRole('button', { name: 'All', exact: true }).click(); await review(page).getByRole('button', { name: 'Apply selected grants' }).click()
  await expect(review(page)).toContainText('Selected permissions applied')
  expect((await rpc('worker.settings', { project_id: core, sheet_id: 'other' })).grants.sort()).toEqual(['random.secure=*', 'time.now=*'])
  expect((await rpc('worker.settings', { project_id: core, sheet_id: 'main' })).grants).toEqual(['time.now=*'])
  expect((await json(page, `/api/projects/${imported.project.id}/execution`)).runs).toEqual([])
  await page.setViewportSize({ width: 375, height: 900 }); expect(await review(page).evaluate(element => element.scrollWidth <= element.clientWidth)).toBe(true)
  await page.screenshot({ path: '../build/web-permissions-review.png' })
})

test('new web sheets show package grants, keep All and None in drafts, and apply the selection on ordinary Save', async ({ page }) => {
  await login(page); const p = await setup(page)
  const checked = page.waitForResponse(response => new URL(response.url()).pathname === `/api/projects/${p.id}/permissions`)
  await page.goto(`/projects/${p.id}`); await expect(page.getByLabel('Code cell 1', { exact: true })).toBeVisible(); await checked
  const folder = `${process.env.NOTEBOOK_WEB_TEST_CORE_ROOT}/projects/${p.core}/packages/permission-probe/1.0.0/source`
  await mkdir(folder, { recursive: true })
  await writeFile(folder + '/modules.index', 'sputnik.package.index.v2\npermission-probe\n1.0.0\nsha256:fixture\nsource\npermission_probe\n')
  await writeFile(folder + '/sputnik.build.json', JSON.stringify({ capabilities: { 'time.now': true, 'random.secure': true, 'fs.read': ['/private/operator-only'] }, native_extensions: [] }))
  const modal = page.getByRole('dialog', { name: 'New sheet', exact: true })
  for (const [name, select] of [['No permissions', 'None'], ['All permissions', 'All']] as const) {
    await page.getByRole('button', { name: 'New sheet', exact: true }).click()
    await expect(modal.getByRole('checkbox', { name: 'time.now=*', exact: true })).toBeVisible()
    await expect(modal).not.toContainText('/private/operator-only')
    if (select === 'None') {
      await page.setViewportSize({ width: 375, height: 900 })
      expect(await modal.evaluate(element => element.scrollWidth <= element.clientWidth)).toBe(true)
      await page.screenshot({ path: '../build/web-new-sheet-grants.png' })
      await page.setViewportSize({ width: 1280, height: 900 })
    }
    await modal.getByRole('textbox', { name: 'Sheet name', exact: true }).fill(name)
    await modal.getByRole('button', { name: select, exact: true }).click()
    await modal.getByRole('button', { name: 'Create sheet', exact: true }).click()
    expect(JSON.parse((await json(page, `/api/projects/${p.id}/notebook`)).notebook.document).sheets.some((sheet: any) => sheet.title === name)).toBe(false)
    // Draft selections survive a page reload through the existing recovery journal.
    if (select === 'All') {
      await expect(page.getByTestId('draft-journal-status')).toContainText('Local recovery copy saved')
      page.once('dialog', dialog => dialog.accept()); await page.reload()
      await page.getByTestId('draft-recovery').locator('summary').click()
      await page.getByRole('button', { name: 'Restore local draft', exact: true }).click()
    }
    await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
    await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
    const saved = (await json(page, `/api/projects/${p.id}/notebook`)).notebook, sheet = JSON.parse(saved.document).sheets.find((sheet: any) => sheet.title === name)
    expect((await rpc('worker.settings', { project_id: p.core, sheet_id: sheet.id })).grants.sort()).toEqual(select === 'All' ? ['random.secure=*', 'time.now=*'] : [])
    if (select === 'All') expect((await exported(page, p.id, saved.revision)).permissions.workers['sheet:' + sheet.id].sort()).toEqual(['random.secure=*', 'time.now=*'])
  }
})

test('web permission APIs retain operator and owner boundaries', async ({ page, browser, baseURL }) => {
  await login(page); const p = await setup(page)
  const other = await browser.newContext({ baseURL }), bob = await other.newPage(); await login(bob, 'Bob')
  const account = (await json(bob, '/api/session')).account.id
  await json(page, `/api/projects/${p.id}/memberships`, 'POST', { account_id: account, role: 'editor' })
  expect((await request(bob, `/api/projects/${p.id}/permissions`)).status()).toBe(403)
  expect((await request(bob, `/api/projects/${p.id}/book-worker-settings`)).status()).toBe(403)
  const settings = await json(page, `/api/projects/${p.id}/book-worker-settings`)
  expect((await request(page, `/api/projects/${p.id}/book-worker-settings`, 'PUT', { command_id: crypto.randomUUID(), revision: settings.revision, sheet_id: '@book', base_version: settings.version, runtime_epoch: null, environment_id: 'keep', grants: ['fs.read=/'] })).status()).toBe(422)
  await grant(p.core, 'main', ['fs.read=/private/operator-only'])
  expect((await exported(bob, p.id, p.notebook.revision)).permissions).toBeNull()
  expect(JSON.stringify(await json(page, `/api/projects/${p.id}/permissions`))).not.toContain('operator-only')
  expect((await rpc('worker.settings', { project_id: p.core, sheet_id: 'main' })).grants).toEqual(['fs.read=/private/operator-only'])
  await other.close()
})
