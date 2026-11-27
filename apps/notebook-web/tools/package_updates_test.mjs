import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import ts from '../frontend/node_modules/typescript/lib/typescript.js'

const code = ts.transpileModule(await readFile(new URL('../frontend/src/package-updates.ts', import.meta.url), 'utf8'), {
  compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ES2022 },
}).outputText
const { latestPackageUpdate } = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))
const releases = (values, yanked = '') => values.map(version => ({ version, yanked: version === yanked }))
assert.equal(latestPackageUpdate(releases(['1.9.0', '4.0.0', '1.10.0', '3.0.0-rc.1'], '4.0.0'), '1.8.0'), '1.10.0')
assert.equal(latestPackageUpdate(releases(['1.9.0', '1.10.0', '3.0.0-rc.1']), '1.10.0'), null)
assert.equal(latestPackageUpdate(releases(['1.1.0']), '2.0.0'), null)
assert.equal(latestPackageUpdate(releases(['1.0.0+build-2']), '1.0.0+build-1'), null)
assert.equal(latestPackageUpdate(releases(['1.0.0']), '1.0.0-rc.1'), '1.0.0')
assert.equal(latestPackageUpdate(releases(['1.0.0-rc.2', '1.0.0-rc.10']), '1.0.0-rc.1'), '1.0.0-rc.10')
const previews = ['1.0.0-alpha', '1.0.0-alpha.1', '1.0.0-alpha.beta', '1.0.0-beta', '1.0.0-beta.2', '1.0.0-beta.11', '1.0.0-rc.1', '1.0.0']
for (let i = 1; i < previews.length; i++) assert.equal(latestPackageUpdate(releases(previews.slice(0, i + 1)), previews[i - 1]), previews[i])
assert.equal(latestPackageUpdate(releases(['1.0.0', '2.0.0-rc.01', '01.0.0', '2.0.0-']), '1.0.0'), null)
assert.equal(latestPackageUpdate(releases(['9007199254740993.0.0']), '9007199254740992.0.0'), '9007199254740993.0.0')
assert.equal(latestPackageUpdate([], '1.0.0'), null)
assert.equal(latestPackageUpdate(releases(['1.0.0']), ''), null)
console.log('PASS package updates: semantic precedence, stable/preview channels, withdrawn releases, metadata and invalid versions')
