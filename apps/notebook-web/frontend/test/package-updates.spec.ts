import { expect, test, type Page } from '@playwright/test'

async function request(page: Page, path: string, method = 'GET', data?: unknown) {
  const token = (await page.context().cookies()).find(cookie => cookie.name === 'orbit-csrf')?.value
  return page.request.fetch(path, { method, data, headers: { Accept: 'application/json', Origin: new URL(page.url()).origin, ...(token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {}) } })
}
async function setup(page: Page) {
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click(); await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const { project } = await (await request(page, '/api/projects', 'POST', { title: `Package updates ${crypto.randomUUID()}` })).json()
  await request(page, `/api/projects/${project.id}/notebook`, 'POST', {})
  const base = `/api/projects/${project.id}/dependencies`
  const packages = [{ name: 'test/web-probe', display_name: 'web-probe', version: '1.0.0', variant: 'source', digest: 'fixture', scope: 'local' }]
  const commands: any[] = []
  let fail = false, withdrawn = false, newer = false
  await page.route(`**${base}`, async route => {
    if (route.request().method() === 'POST') {
      const command = route.request().postDataJSON(); commands.push(command)
      packages[0].version = command.version
      await route.fulfill({ json: { job: { id: command.command_id, action: command.action, state: 'succeeded', message: '' } } })
    } else await route.fulfill({ json: { can_manage: true, native_allowed: true, package_scopes: ['shared', 'local'], packages, jobs: [] } })
  })
  await page.route(`**${base}/catalog?*`, route => {
    if (fail) return route.fulfill({ status: 503, json: { error: { message: 'Registry unavailable' } } })
    const version = new URL(route.request().url()).searchParams.get('version')
    return route.fulfill({ json: version ? { version, yanked: withdrawn, recommended_variant: 'source', artifacts: [{ variant: 'source', target: { os: 'any', arch: 'any' }, runtime_grants: [], host_selection: { compatible: true, reason: '', allow_native: false, build_from_source: false } }] }
      : { versions: [{ version: '3.0.0', yanked: true }, { version: '2.0.0-rc.1', yanked: false }, ...(newer ? [{ version: '1.1.0', yanked: withdrawn }] : []), { version: '1.0.0', yanked: false }] } })
  })
  await page.goto(`/projects/${project.id}`); await page.getByRole('button', { name: 'Dependencies…', exact: true }).click()
  return { project, commands, dialog: page.getByRole('dialog', { name: 'Dependencies', exact: true }), setFailure(value: boolean) { fail = value }, setNewer() { newer = true }, withdraw() { withdrawn = true } }
}

test('package row checks updates, retries failures and opens the newer release for explicit installation', async ({ page }) => {
  const fixture = await setup(page), { dialog, commands } = fixture
  const row = dialog.getByRole('list', { name: 'Notebook packages' }).getByRole('listitem')
  const check = row.getByRole('button', { name: 'Check for Updates to test/web-probe', exact: true })
  await dialog.getByLabel('Registry package', { exact: true }).fill('unrelated draft')
  await check.click(); await expect(row.getByRole('status')).toHaveText('Up to date')
  await expect(dialog.getByLabel('Registry package', { exact: true })).toHaveValue('unrelated draft')
  fixture.setFailure(true)
  await check.click(); await expect(row.getByRole('alert')).toContainText('Update check failed:')
  await expect(check).toBeEnabled(); expect(commands).toEqual([])
  fixture.setFailure(false); fixture.setNewer()
  await check.click(); await row.getByRole('button', { name: 'Update to 1.1.0…', exact: true }).click()
  await expect(dialog.getByLabel('Version', { exact: true })).toHaveValue('1.1.0')
  await expect(dialog.getByLabel('Package storage', { exact: true })).toHaveValue('local')
  await expect(dialog.getByLabel('Build', { exact: true })).toHaveValue('source')
  expect(commands).toEqual([])
  await dialog.getByRole('button', { name: 'Install package', exact: true }).click()
  await expect.poll(() => commands.length).toBe(1)
  expect(commands[0]).toMatchObject({ action: 'install_sputnik', name: 'test/web-probe', version: '1.1.0', variant: 'source', scope: 'local', allow_native: false })
  await expect(row).toContainText('1.1.0'); await check.click(); await expect(row.getByRole('status')).toHaveText('Up to date')
  expect((await (await request(page, `/api/projects/${fixture.project.id}/execution`)).json()).runs).toEqual([])
  for (const colorScheme of ['light', 'dark'] as const) for (const width of [1280, 375]) {
    await page.emulateMedia({ colorScheme }); await page.setViewportSize({ width, height: 1000 })
    expect(await dialog.evaluate(element => element.scrollWidth <= element.clientWidth)).toBe(true)
    await page.screenshot({ path: `../build/package-updates-${colorScheme}-${width}.png` })
  }
})

test('an update withdrawn before selection does not fall back to another installable release', async ({ page }) => {
  const fixture = await setup(page), { dialog, commands } = fixture
  const row = dialog.getByRole('list', { name: 'Notebook packages' }).getByRole('listitem')
  fixture.setNewer()
  await row.getByRole('button', { name: 'Check for Updates to test/web-probe', exact: true }).click()
  await expect(row.getByRole('button', { name: 'Update to 1.1.0…', exact: true })).toBeVisible()
  fixture.withdraw()
  await row.getByRole('button', { name: 'Update to 1.1.0…', exact: true }).click()
  await expect(dialog.getByRole('alert')).toContainText('This update is no longer available')
  await expect(dialog.getByLabel('Version', { exact: true })).toHaveValue('')
  await expect(dialog.getByRole('button', { name: 'Install package', exact: true })).toBeDisabled()
  expect(commands).toEqual([])
})

test('registry update installs the newer package through the real Core without running cells', async ({ page }) => {
  test.setTimeout(90_000)
  await page.goto('/'); await page.getByRole('button', { name: 'Continue with GitHub' }).click(); await page.getByRole('button', { name: 'Sign in as Alice' }).click(); await expect(page.getByTestId('account-name')).toHaveText('Alice')
  const { project } = await (await request(page, '/api/projects', 'POST', { title: `Real package update ${crypto.randomUUID()}` })).json()
  await request(page, `/api/projects/${project.id}/notebook`, 'POST', {})
  await page.goto(`/projects/${project.id}`); await page.getByRole('button', { name: 'Dependencies…', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Dependencies', exact: true })
  await dialog.getByLabel('Registry package', { exact: true }).fill('test/web-probe')
  await dialog.getByRole('button', { name: 'Find package', exact: true }).click()
  await dialog.getByLabel('Version', { exact: true }).selectOption('1.0.0')
  await dialog.getByLabel('Package storage', { exact: true }).selectOption('local')
  await dialog.getByRole('button', { name: 'Install package', exact: true }).click()
  const packages = dialog.getByRole('list', { name: 'Notebook packages' })
  const original = packages.getByRole('listitem').filter({ hasText: '1.0.0' })
  await expect(original).toContainText('This notebook', { timeout: 20_000 })
  await expect(original.getByRole('button', { name: 'Remove package test/web-probe', exact: true })).toBeEnabled()
  const base = `/api/projects/${project.id}`
  const before = await (await request(page, base + '/dependencies')).json()
  await dialog.getByLabel('Package storage', { exact: true }).selectOption('shared')
  await original.getByRole('button', { name: 'Check for Updates to test/web-probe', exact: true }).click()
  await expect(original.getByRole('button', { name: 'Update to 1.1.0…', exact: true })).toBeEnabled()
  expect(await (await request(page, base + '/dependencies')).json()).toEqual(before)
  for (const width of [1280, 375]) {
    await page.setViewportSize({ width, height: 1000 })
    expect(await dialog.evaluate(element => element.scrollWidth <= element.clientWidth)).toBe(true)
    await dialog.screenshot({ path: `../build/package-update-available-${width}.png` })
  }
  await original.getByRole('button', { name: 'Update to 1.1.0…', exact: true }).click()
  await expect(dialog.getByLabel('Version', { exact: true })).toHaveValue('1.1.0')
  await expect(dialog.getByLabel('Version', { exact: true })).toBeFocused()
  await expect(dialog.getByLabel('Package storage', { exact: true })).toHaveValue('local')
  expect(await (await request(page, base + '/dependencies')).json()).toEqual(before)
  await dialog.getByRole('button', { name: 'Install package', exact: true }).click()
  const updated = packages.getByRole('listitem').filter({ has: page.getByText('1.1.0 · source · This notebook', { exact: true }) })
  await expect(updated).toContainText('This notebook', { timeout: 20_000 })
  await expect(updated.getByRole('button', { name: 'Remove package test/web-probe', exact: true })).toBeEnabled()
  const inventory = await (await request(page, base + '/dependencies')).json()
  expect(inventory.packages).toContainEqual(expect.objectContaining({ name: 'test/web-probe', version: '1.1.0', variant: 'source', scope: 'local', missing: false }))
  expect(inventory.jobs).toHaveLength(before.jobs.length + 1)
  await updated.getByRole('button', { name: 'Check for Updates to test/web-probe', exact: true }).click()
  await expect(updated.getByRole('status')).toHaveText('Up to date')
  expect((await (await request(page, base + '/execution')).json()).runs).toEqual([])
})
