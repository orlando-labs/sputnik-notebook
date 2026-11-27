import { expect, test, type Page } from '@playwright/test'
import { outputSource, outputSourceNavigation } from '../src/output-source'
import { logEntries } from '../src/runtime-observation'
import type { NotebookDocument } from '../src/notebook'
import { outputDisplayText } from '../src/output-text'

test('output origins retain exact cell IDs, module paths, line boundaries and log provenance', () => {
  expect(outputDisplayText('line\n')).toBe('line')
  expect(outputDisplayText('line\r\n')).toBe('line')
  expect(outputDisplayText('line\r')).toBe('line')
  expect(outputDisplayText('line\n\n')).toBe('line\n')
  expect(outputDisplayText('\n')).toBe('')
  const document: NotebookDocument = { format: 'sputnik-notebook', version: 4, title: 'Output', sheets: [{ id: 'main', title: 'Main', cells: [{ id: '9007199254740993', kind: 'code', source: '# 😀\r\nprint("я")\n' }] }], modules: [{ id: 'printer', path: 'modules/printer.s' }] }
  const output = { stream: 'stdout', text: 'я\n', source_file: '<isputnik-cell-9007199254740993>', source_line: 2 }
  const source = outputSource(output, document, 'main')!
  expect(source).toMatchObject({ kind: 'cell', cellId: '9007199254740993', line: 2 })
  const text = document.sheets[0]!.cells[0]!.source
  const navigation = outputSourceNavigation(source, 'project', text, 1)!
  expect(text.slice(navigation.range.start, navigation.range.end)).toBe('print("я")')
  expect(outputSource({ ...output, source_file: 'modules/printer.s' }, document, 'main')).toMatchObject({ kind: 'module', path: 'modules/printer.s' })
  expect(outputSource({ ...output, source_file: '/private/unknown.s' }, document, 'main')).toBeUndefined()
  expect(outputSource({ ...output, source_line: 0 }, document, 'main')).toBeUndefined()
  expect(outputSource({ ...output, source_line: NaN }, document, 'main')).toBeUndefined()
  expect(outputSourceNavigation({ ...source, line: 999 }, 'project', text, 2)).toBeUndefined()
  expect(logEntries([output, { ...output, text: 'next', source_line: 3 }])).toHaveLength(2)
  expect(logEntries([output, { ...output, text: 'same' }])[0]!.text).toBe('я\nsame')
})

async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}

test('stdout and stderr links reveal collapsed cells and imported modules, including board logs', async ({ page }, info) => {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click()
  await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const project = (await (await request(page, '/api/projects', 'POST', { title: 'Output links ' + crypto.randomUUID() })).json()).project
  const endpoint = `/api/projects/${project.id}/notebook`, execution = `/api/projects/${project.id}/execution`
  const initial = (await (await request(page, endpoint, 'POST', {})).json()).notebook
  const document = JSON.parse(initial.document), cellId = '9007199254740993'
  document.version = 4; document.inputs = []; document.dependencies = []
  document.sheets[0].cells = [{ id: cellId, kind: 'code', mode: 'manual', source: '# header\n'.repeat(80) + 'print("from cell")\nprint("warning", to: io.stderr())\nannounce()\nvalue = 1\n', cell_ui: { inputs: [], pre: [], post: [{ id: 'value', kind: 'metric', title: 'Value', binding: 'value' }] } }]
  document.modules = [{ id: 'printer', path: 'modules/printer.s' }]; document.auto_imports = ['printer']
  document.boards = [{ id: 'logs', title: 'Logs', sheet: document.sheets[0].id, columns: 1, rows: [{ id: 'r' }], components: [{ id: 'log', kind: 'log', title: 'Output log', cell: cellId, row: 'r', span: 12 }] }]
  const saved = await request(page, endpoint, 'PUT', { command_id: crypto.randomUUID(), base_revision: initial.revision, document: JSON.stringify(document), changes: { 'modules/printer.s': { encoding: 'utf8', data: 'package printer\nexport announce\n' + '# header\n'.repeat(70) + 'def announce():\n  print("from module")\n' } } })
  expect(saved.status(), await saved.text()).toBe(200)
  await page.goto(`/projects/${project.id}`)
  await page.getByRole('button', { name: 'Run All', exact: true }).click()
  let run: any
  await expect.poll(async () => {
    const state = await (await request(page, execution)).json(), id = state.runs.at(-1)?.id
    if (!id) return ''
    run = (await (await request(page, `${execution}/runs/${id}`)).json()).run
    return run.state
  }, { timeout: 20000 }).toBe('succeeded')
  expect(run.cells[0].output).toEqual([
    { stream: 'stdout', text: 'from cell\n', source_file: `<isputnik-cell-${cellId}>`, source_line: 81 },
    { stream: 'stderr', text: 'warning\n', source_file: `<isputnik-cell-${cellId}>`, source_line: 82 },
    { stream: 'stdout', text: 'from module\n', source_file: 'modules/printer.s', source_line: 74 },
  ])
  const cell = page.getByTestId('notebook-cell').first(), input = page.getByLabel('Code cell 1', { exact: true })
  const stdout = cell.getByRole('button', { name: 'Open source Cell 1:81', exact: true })
  await expect(stdout).toBeVisible()
  expect(await stdout.evaluate(node => node.getBoundingClientRect().height)).toBeLessThan(20)
  await expect(cell.getByLabel('Cell output', { exact: true }).first()).toHaveText('from cell')
  await page.screenshot({ path: info.outputPath('output-source-links.png'), fullPage: true })
  await cell.getByRole('button', { name: 'View as text', exact: true }).click()
  const combined = cell.getByLabel('Combined cell output', { exact: true })
  await expect(combined).toHaveText('from cell\nwarning\nfrom module')
  const fragment = await combined.evaluate(node => {
    const range = window.document.createRange()
    range.setStart(node.firstChild!, 5); range.setEnd(node.firstChild!, 17)
    window.getSelection()!.removeAllRanges(); window.getSelection()!.addRange(range)
    return window.getSelection()!.toString()
  })
  expect(fragment).toBe('cell\nwarning')
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write'])
  const previousClipboard = await page.evaluate(() => navigator.clipboard.readText())
  try {
    await cell.getByRole('button', { name: 'Copy all', exact: true }).click()
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('from cell\nwarning\nfrom module\n')
  } finally { await page.evaluate(text => navigator.clipboard.writeText(text), previousClipboard) }
  await cell.getByRole('button', { name: 'Separate events', exact: true }).click()
  await page.getByRole('button', { name: 'Collapse source for cell 1' }).click()
  await stdout.click(); await expect(input).toBeVisible(); await expect(input).toBeFocused()
  expect(await input.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('print("from cell")')
  await cell.getByRole('button', { name: 'Open source Cell 1:82', exact: true }).click()
  expect(await input.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('print("warning", to: io.stderr())')
  await cell.getByRole('button', { name: 'Open source modules/printer.s:74', exact: true }).click()
  const module = page.getByLabel('Module printer', { exact: true })
  await expect(module).toBeFocused()
  expect(await module.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('  print("from module")')
  expect(await module.evaluate(node => node.scrollTop)).toBeGreaterThan(0)
  await page.getByRole('navigation', { name: 'Boards', exact: true }).getByRole('button', { name: 'Logs', exact: true }).click()
  await page.getByRole('button', { name: 'View as text', exact: true }).click()
  await expect(page.getByLabel('Combined cell output', { exact: true })).toHaveText('from cell\nwarning\nfrom module')
  await page.getByRole('button', { name: 'Separate events', exact: true }).click()
  await page.getByRole('button', { name: 'Open source modules/printer.s:74', exact: true }).click()
  await expect(module).toBeFocused()
  expect(await module.evaluate((node: HTMLTextAreaElement) => node.value.slice(node.selectionStart, node.selectionEnd))).toBe('  print("from module")')
  const state = await (await request(page, execution)).json()
  for (const runtime of state.runtimes) if (!state.reset_epochs.includes(runtime.runtime_epoch))
    expect((await request(page, execution + '/restart', 'POST', { command_id: crypto.randomUUID(), sheet_id: runtime.sheet_id, runtime_epoch: runtime.runtime_epoch })).status()).toBe(200)
})
