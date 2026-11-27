export interface PackageRelease { version: string; yanked: boolean; shared_installed?: boolean }

function parts(version: string) {
  const match = /^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/.exec(version)
  if (!match) return null
  const preview = match[4]?.split('.') || []
  if (preview.some(value => /^0[0-9]+$/.test(value))) return null
  return { core: match.slice(1, 4).map(BigInt), preview }
}
function compare(left: NonNullable<ReturnType<typeof parts>>, right: NonNullable<ReturnType<typeof parts>>) {
  for (let i = 0; i < 3; i++) if (left.core[i] !== right.core[i]) return left.core[i] > right.core[i] ? 1 : -1
  if (!left.preview.length || !right.preview.length) return Number(!left.preview.length) - Number(!right.preview.length)
  for (let i = 0; i < Math.min(left.preview.length, right.preview.length); i++) {
    const a = left.preview[i], b = right.preview[i]
    if (a === b) continue
    const numericA = /^[0-9]+$/.test(a), numericB = /^[0-9]+$/.test(b)
    if (numericA !== numericB) return numericA ? -1 : 1
    return numericA ? (BigInt(a) > BigInt(b) ? 1 : -1) : (a > b ? 1 : -1)
  }
  return left.preview.length - right.preview.length
}
export function latestPackageUpdate(releases: PackageRelease[], installed: string): string | null {
  const current = parts(installed)
  if (!current) return null
  let best = current, update: string | null = null
  for (const release of releases) {
    const candidate = parts(release.version)
    if (release.yanked || !candidate || (!current.preview.length && candidate.preview.length) || compare(candidate, best) <= 0) continue
    best = candidate; update = release.version
  }
  return update
}
