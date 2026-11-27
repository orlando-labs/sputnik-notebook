<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { markdownDocument, type FileView } from './sources'
import NotebookCodeEditor from './NotebookCodeEditor.vue'
import NotebookMarkdown from './NotebookMarkdown.vue'
import { api } from './api'
import type { CodeDiagnostic } from './diagnostics'
const props = defineProps<{ projectId: string; file: FileView | null; path: string; moduleId?: string; autoImport: boolean; loading: boolean; writable: boolean; disabled: boolean; changed: boolean; attachment: boolean; bookmarkTarget?: import('./bookmarks').BookmarkTarget; revealSearch?: import('./search').SearchNavigation }>()
const emit = defineEmits<{ text: [value: string]; autoImport: [value: boolean]; download: []; remove: []; relocate: []; reveal: [] }>()
const markdown = computed(() => !props.moduleId && markdownDocument(props.path))
const preview = ref(true)
const check = ref<{ diagnostics: CodeDiagnostic[]; diagnostics_truncated: boolean }>()
const checkError = ref('')
const retry = ref(0)
watch([() => props.path, () => props.moduleId, () => props.file?.text, retry], ([, module, source], _, onCleanup) => {
  check.value = undefined
  checkError.value = ''
  if (!module || typeof source !== 'string') return
  const request = new AbortController()
  const timer = window.setTimeout(async () => {
    try {
      const result = await api<NonNullable<typeof check.value>>(`/api/projects/${encodeURIComponent(props.projectId)}/notebook/module-diagnostics`, 'POST', { source }, request.signal)
      if (!request.signal.aborted) check.value = result
    } catch {
      if (!request.signal.aborted) checkError.value = 'Could not check module syntax.'
    }
  }, 500)
  onCleanup(() => { window.clearTimeout(timer); request.abort() })
}, { immediate: true })
</script>

<template>
  <section class="project-file-editor" aria-label="Project file" data-testid="project-file-editor">
    <div class="file-editor-heading"><div><span class="subtle-label">{{ moduleId ? 'Module source' : markdown ? 'Markdown document' : 'Bundled file' }}</span><p>{{ path }}</p></div><span v-if="changed" class="file-draft-label">Draft</span></div>
    <p v-if="loading && !file" class="source-note">Opening saved file…</p>
    <template v-else-if="file">
      <label class="sr-only" for="project-file-source">{{ moduleId ? `Module ${moduleId}` : `File ${path}` }}</label>
      <button v-if="markdown && file.editable && writable" class="markdown-view-toggle" :aria-pressed="preview" @click="preview = !preview">{{ preview ? 'Edit Markdown' : 'Preview Markdown' }}</button>
      <NotebookMarkdown v-if="markdown && preview && file.preview !== null && !file.truncated" :source="file.preview" document />
      <template v-else-if="moduleId && !file.editable && revealSearch"><p class="source-note">Read-only search snapshot · this source exceeds the file editor limit.</p><NotebookCodeEditor source-id="project-file-source" :label="`Module ${moduleId}`" :model-value="revealSearch.text" :reveal-search="revealSearch" readonly /></template>
      <NotebookCodeEditor v-else-if="file.editable" :bookmark-target="bookmarkTarget" source-id="project-file-source" :reveal-search="revealSearch" class="module-source" :label="moduleId ? `Module ${moduleId}` : `File ${path}`" :model-value="file.text || ''" :diagnostics="check?.diagnostics" :diagnostics-truncated="check?.diagnostics_truncated" :readonly="!writable" :disabled="disabled" :sputnik="!!moduleId || path.endsWith('.s')" :markdown="markdown" :max-bytes="1048576" @update:model-value="emit('text', $event)" />
      <pre v-else-if="file.preview !== null" class="file-preview">{{ file.preview }}<span v-if="file.truncated">… Preview limited to 64 KiB</span></pre>
      <div v-else class="file-binary"><p>Binary file · {{ file.size.toLocaleString() }} bytes</p><p>Download the original file to open it.</p></div>
      <div class="file-editor-actions">
        <label v-if="moduleId" class="auto-import-option"><input type="checkbox" :checked="autoImport" :disabled="!writable || disabled" @change="emit('autoImport', ($event.target as HTMLInputElement).checked)">Auto-import into sheets</label>
        <span v-else class="source-note">{{ file.size.toLocaleString() }} bytes{{ file.editable ? ' · UTF-8' : '' }}</span>
        <button :disabled="disabled" @click="emit('download')">Download file</button>
        <button v-if="attachment" @click="emit('reveal')">Show in File Explorer</button>
        <button v-if="writable" :disabled="disabled || loading" @click="emit('relocate')">Rename or move…</button>
        <button v-if="writable" :disabled="disabled" @click="emit('remove')">{{ moduleId ? 'Delete module…' : 'Delete file…' }}</button>
      </div>
      <p v-if="checkError" class="source-note" role="status">{{ checkError }} <button class="plain text-button" @click="retry++">Retry</button></p>
      <p class="source-note">{{ moduleId ? 'Save the notebook, then restart its sheet worker to use changed modules.' : 'File changes are saved together with the notebook.' }}</p>
    </template>
    <p v-else class="source-note">Select a saved file or retry opening it.</p>
  </section>
</template>
