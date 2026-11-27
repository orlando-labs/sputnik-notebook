import { api } from './api'
import { newId } from './notebook'

export interface PermissionTarget { id: string; title: string; required_grants: string[]; unavailable_grants: number }
export interface PermissionOverview {
  revision: string; can_manage: boolean; targets: PermissionTarget[]; new_sheet_grants: string[]
  unavailable_grants: number; inherited_grants: string[]; unchecked_packages: string[]
}
export type SheetGrants = Record<string, string[]>
export const permissionOverview = (project: string) => api<PermissionOverview>(`/api/projects/${encodeURIComponent(project)}/permissions`)

// Re-reading before each additive change preserves existing grants and makes a
// retry after a lost response skip permissions that already reached the worker.
export async function applyPermissionGrants(project: string, target: string, required: string[], revision: string) {
  const base = `/api/projects/${encodeURIComponent(project)}`
  const book = target === '@book'
  const endpoint = `${base}/${book ? 'book-worker-settings' : 'worker-settings'}`
  const settings = await api<{ revision: string; version: string; runtime_epoch: string | null; grants: string[]; inherited_grants?: string[]; allowed_grants: string[] }>(endpoint + (book ? '' : `?sheet=${encodeURIComponent(target)}`))
  if (settings.revision !== revision) throw new Error('The saved notebook changed. Reload permissions before applying.')
  if (required.some(grant => !settings.allowed_grants.includes(grant))) throw new Error('The server operator no longer permits a selected grant. Reload permissions.')
  const existing = new Set([...settings.grants, ...(settings.inherited_grants || [])])
  const missing = required.filter(grant => !existing.has(grant))
  if (!missing.length) return
  await api(endpoint, 'PUT', { command_id: newId('permissions'), revision, sheet_id: target, base_version: settings.version,
    runtime_epoch: settings.runtime_epoch, environment_id: 'keep', grants: [...new Set([...settings.grants, ...missing])].sort() })
}
