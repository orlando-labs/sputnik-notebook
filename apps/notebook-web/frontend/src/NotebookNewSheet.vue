<script setup lang="ts">
import { ref } from 'vue'
import { permissionOverview, type PermissionOverview } from './permissions'
const props = defineProps<{ projectId: string; canGrant: boolean; disabled: boolean }>()
const emit = defineEmits<{ create: [name: string, grants: string[]] }>()
const dialog = ref<HTMLDialogElement>(), name = ref(''), overview = ref<PermissionOverview>()
const selected = ref<string[]>([]), loading = ref(false), error = ref('')
let generation = 0
function close() { generation++; loading.value = false; dialog.value?.close() }
async function show(title: string) {
  name.value = title; selected.value = []; overview.value = undefined; error.value = ''; dialog.value?.showModal()
  if (!props.canGrant) return
  const stamp = ++generation; loading.value = true
  try {
    const value = await permissionOverview(props.projectId)
    if (stamp !== generation) return
    overview.value = value; selected.value = [...value.new_sheet_grants]
  } catch (cause) { if (stamp === generation) error.value = cause instanceof Error ? cause.message : 'Could not check required grants.' }
  finally { if (stamp === generation) loading.value = false }
}
function create() {
  if (loading.value || props.disabled || !name.value.trim()) return
  emit('create', name.value.trim(), [...selected.value]); close()
}
defineExpose({ show })
</script>
<template>
  <dialog ref="dialog" class="notebook-dialog" aria-labelledby="new-sheet-title" @cancel.prevent="close"><form @submit.prevent="create">
    <div class="dialog-heading"><h2 id="new-sheet-title">New sheet</h2><button type="button" class="plain icon-button" aria-label="Close new sheet" @click="close">×</button></div>
    <label for="new-sheet-name">Sheet name</label><input id="new-sheet-name" v-model="name" maxlength="200" required>
    <fieldset class="permission-grants" :disabled="loading || !canGrant"><legend>Required package grants</legend>
      <div class="dialog-actions"><button type="button" @click="selected = [...(overview?.new_sheet_grants || [])]">All</button><button type="button" @click="selected = []">None</button></div>
      <label v-for="grant in overview?.new_sheet_grants || []" :key="grant" class="permission-grant"><input v-model="selected" type="checkbox" :value="grant"><span><code>{{ grant }}</code></span></label>
      <p v-if="overview && !overview.new_sheet_grants.length">No additional runtime grants required.</p>
    </fieldset>
    <p v-if="loading" role="status">Reading required grants…</p>
    <p v-if="!canGrant" class="source-note">Only the project owner can grant permissions. This sheet will keep inherited notebook grants.</p>
    <p v-if="overview?.inherited_grants.length" class="source-note">Already granted by this notebook: {{ overview.inherited_grants.join(', ') }}. None clears only the additional selections.</p>
    <p v-if="overview?.unavailable_grants" class="source-note">{{ overview.unavailable_grants }} required grant(s) need the server operator.</p>
    <p v-if="overview?.unchecked_packages.length" class="source-note">Restore these packages to discover their grants: {{ overview.unchecked_packages.join(', ') }}.</p>
    <p v-if="error" class="source-error" role="alert">{{ error }}</p>
    <p class="source-note">Selected grants will be applied when you save the notebook.</p>
    <div class="dialog-actions"><button type="button" @click="close">Cancel</button><button class="primary" :disabled="loading || disabled || !name.trim()">Create sheet</button></div>
  </form></dialog>
</template>
