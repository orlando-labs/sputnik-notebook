import { expect, test, type Page } from '@playwright/test'
import { moduleIDFromName, modulePathForID } from '../src/sources'

async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}
async function save(page: Page) {
  await page.getByRole('button', { name: 'Save notebook', exact: true }).click()
  await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved')
}

test('module namespace paths preserve extensions and legacy roots', () => {
  expect(moduleIDFromName(' models.image-encoder ')).toBe('models.image_encoder')
  for (const id of ['.bad', 'bad.', 'bad..name', 'bad.1name', 'bad/../name']) expect(moduleIDFromName(id)).toBeNull()
  expect(modulePathForID('modules/old.s', 'models.image.encoder')).toBe('modules/models/image/encoder.s')
  expect(modulePathForID('modules/models/image/encoder.s', 'models.image.encoder')).toBe('modules/models/image/encoder.s')
  expect(modulePathForID('modules/models/image/encoder.s', 'other.reader', 'models.image.encoder')).toBe('modules/other/reader.s')
  expect(modulePathForID('modules/models/image/encoder.s', 'image.reader', 'models.image.encoder')).toBe('modules/image/reader.s')
  expect(modulePathForID('lib/models/image/encoder.spu', 'flat', 'models.image.encoder')).toBe('lib/flat.spu')
  expect(modulePathForID('lib/technical.sputnik', 'models.image.encoder', 'legacy')).toBe('lib/models/image/encoder.sputnik')
})

test('alphabetic module folders create, collapse, move, reopen and execute nested imports', async ({ page }) => {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click()
  await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const project = (await (await request(page, '/api/projects', 'POST', { title: `Nested ${crypto.randomUUID()}` })).json()).project
  const endpoint = `/api/projects/${project.id}/notebook`
  await request(page, endpoint, 'POST', {})
  await page.goto(`/projects/${project.id}`)
  for (const id of ['zebra', 'models.image.encoder', 'Alpha', 'models.audio.encoder']) {
    await page.getByRole('button', { name: 'New module', exact: true }).click()
    await page.getByLabel('Module name', { exact: true }).fill(id)
    await page.getByRole('button', { name: 'Add to draft', exact: true }).click()
    await expect(page.getByLabel(`Module ${id}`, { exact: true })).toBeVisible()
  }
  const files = page.getByRole('navigation', { name: 'Project files', exact: true })
  await expect(files.getByRole('button')).toHaveCount(7)
  expect(await files.getByRole('button').evaluateAll(buttons => buttons.map(button => button.getAttribute('aria-label')))).toEqual(['Alpha', 'Module folder models', 'Module folder models.audio', 'models.audio.encoder', 'Module folder models.image', 'models.image.encoder', 'zebra'])
  await files.getByRole('button', { name: 'models.image.encoder', exact: true }).click()
  await page.getByLabel('Module models.image.encoder', { exact: true }).fill('package models.image.encoder\ndef answer(): 42\ndef _helper(): 0\n')
  await page.getByLabel('Auto-import into sheets').check()
  await files.getByRole('button', { name: 'Module folder models', exact: true }).click()
  await expect(files.getByRole('button', { name: 'models.image.encoder', exact: true })).toHaveCount(0)
  await files.getByRole('button', { name: 'Module folder models', exact: true }).click()
  await save(page)
  await page.screenshot({ path: '../build/module-folders-light.png', fullPage: true })
  await page.getByRole('button', { name: 'Rename or move…', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Rename or move module', exact: true })
  await dialog.getByLabel('New module name').fill('algorithms.deep.encoder')
  await expect(dialog).toContainText('modules/algorithms/deep/encoder.s')
  await dialog.getByRole('button', { name: 'Update notebook draft', exact: true }).click()
  await expect(page.getByLabel('Module algorithms.deep.encoder', { exact: true })).toHaveValue('package algorithms.deep.encoder\ndef answer(): 42\ndef _helper(): 0\n')
  await save(page)
  await page.reload()
  await files.getByRole('button', { name: 'algorithms.deep.encoder', exact: true }).click()
  await expect(page.getByLabel('Auto-import into sheets')).toBeChecked()
  const saved = (await (await request(page, endpoint)).json()).notebook
  expect(JSON.parse(saved.document).modules).toContainEqual({ id: 'algorithms.deep.encoder', path: 'modules/algorithms/deep/encoder.s' })
  const index = (await (await request(page, `${endpoint}/files?revision=${saved.revision}`)).json()).entries
  expect(index.some((file: { path: string }) => file.path === 'modules/models/image/encoder.s')).toBe(false)
  await page.getByRole('navigation', { name: 'Sheets', exact: true }).getByRole('button', { name: /Main/ }).click()
  await page.getByRole('textbox', { name: 'Code cell 1', exact: true }).fill('from algorithms.deep.encoder import answer as nested_answer\nnested_answer()\n')
  await save(page)
  await page.getByRole('button', { name: 'Run All', exact: true }).click()
  await expect(page.getByLabel('Cell result', { exact: true })).toHaveText('42', { timeout: 20_000 })
})
