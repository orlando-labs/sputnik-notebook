<script setup lang="ts">
import { computed, ref } from 'vue'
import { permissionOverview, applyPermissionGrants, type PermissionOverview } from './permissions'
const props = defineProps<{ projectId: string; revision: string; disabled: boolean }>()
const emit = defineEmits<{ changed: [] }>()
const dialog = ref<HTMLDialogElement>(), overview = ref<PermissionOverview>(), selected = ref<string[]>([])
const busy = ref(false), error = ref(''), note = ref('')
const rows = computed(() => (overview.value?.targets || []).flatMap(target => target.required_grants.map(grant => ({ key: `${target.id}\n${grant}`, target, grant }))))
const blocked = computed(() => (overview.value?.targets || []).reduce((count, target) => count + target.unavailable_grants, 0))
async function reload() {
  busy.value = true; error.value = ''
  try { overview.value = await permissionOverview(props.projectId); selected.value = rows.value.map(row => row.key) }
  catch (cause) { error.value = cause instanceof Error ? cause.message : 'Could not read permissions.' }
  finally { busy.value = false }
}
function show(value?: PermissionOverview) {
  note.value = ''; overview.value = value; dialog.value?.showModal()
  if (value) selected.value = rows.value.map(row => row.key)
  else void reload()
}
function close() { if (!busy.value) dialog.value?.close() }
async function apply() {
  if (!overview.value || busy.value || props.disabled || overview.value.revision !== props.revision) return
  busy.value = true; error.value = ''; note.value = ''
  try {
    for (const target of overview.value.targets) {
      const grants = rows.value.filter(row => row.target.id === target.id && selected.value.includes(row.key)).map(row => row.grant)
      if (grants.length) await applyPermissionGrants(props.projectId, target.id, grants, props.revision)
    }
    emit('changed'); await reload(); note.value = 'Selected permissions applied. Run cells when ready.'
  } catch (cause) { error.value = `${cause instanceof Error ? cause.message : 'Could not apply permissions.'} Reload to review any permissions already applied.` }
  finally { busy.value = false }
}
defineExpose({ show })
</script>
<template>
  <dialog ref="dialog" class="notebook-dialog" aria-labelledby="permissions-title" @cancel.prevent="close">
    <div class="dialog-heading"><h2 id="permissions-title">Notebook permissions</h2><button class="plain icon-button" aria-label="Close permissions" :disabled="busy" @click="close">×</button></div>
    <p>Review missing grants carried by this book and required by its installed packages. Applying restarts affected workers.</p>
    <p class="source-note">Grant changes are included automatically whenever you export the book.</p>
    <p v-if="error" class="source-error" role="alert">{{ error }}</p><p v-if="note" role="status">{{ note }}</p>
    <p v-if="overview && overview.revision !== revision" role="alert">The saved notebook changed. Reload it before applying permissions.</p>
    <div class="dialog-actions"><button :disabled="busy" @click="selected = rows.map(row => row.key)">All</button><button :disabled="busy" @click="selected = []">None</button></div>
    <fieldset class="permission-grants" :disabled="busy || disabled"><legend>Required grants by sheet</legend>
      <label v-for="row in rows" :key="row.key" class="permission-grant"><input v-model="selected" type="checkbox" :value="row.key"><span>{{ row.target.title }} · <code>{{ row.grant }}</code></span></label>
      <p v-if="overview && !rows.length">No missing grants allowed by the operator.</p>
    </fieldset>
    <p v-if="blocked" class="source-note">{{ blocked }} grant request(s) require the server operator. Private server targets are not shown.</p>
    <p v-if="overview?.unchecked_packages.length" class="source-note">Restore these packages, then reload permissions: {{ overview.unchecked_packages.join(', ') }}.</p>
    <div class="dialog-actions"><button :disabled="busy" @click="reload">Reload permissions</button><button :disabled="busy" @click="close">Done</button><button class="primary" :disabled="busy || disabled || !selected.length || !overview || overview.revision !== revision" @click="apply">Apply selected grants</button></div>
  </dialog>
</template>
