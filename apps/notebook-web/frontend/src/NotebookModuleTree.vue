<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import NotebookIcon from './NotebookIcon.vue'
import type { ProjectFile, FileEdit } from './sources'

const props = defineProps<{ files: ProjectFile[]; selected: string; changes: Record<string, FileEdit | null> }>()
const emit = defineEmits<{ open: [path: string] }>()
const collapsed = ref(new Set<string>())
const rows = computed(() => {
  const entries = new Map<string, { id: string; name: string; depth: number; folder: boolean; file?: ProjectFile }>()
  for (const file of props.files) {
    const parts = (file.module_id || '').split('.')
    for (let depth = 0; depth < parts.length; depth++) {
      const id = parts.slice(0, depth + 1).join('.'), folder = depth < parts.length - 1
      entries.set((folder ? 'folder:' : 'module:') + id, { id, name: parts[depth]!, depth, folder, file: folder ? undefined : file })
      if (folder && collapsed.value.has(id)) break
    }
  }
  return [...entries.values()].sort((a, b) => {
    const left = a.id.split('.'), right = b.id.split('.')
    for (let i = 0; i < Math.min(left.length, right.length); i++) {
      if (left[i] === right[i]) continue
      const l = left[i]!.toLowerCase(), r = right[i]!.toLowerCase()
      return l === r ? (left[i]! < right[i]! ? -1 : 1) : l < r ? -1 : 1
    }
    return left.length - right.length || Number(b.folder) - Number(a.folder)
  })
})
function toggle(id: string) { if (!collapsed.value.delete(id)) collapsed.value.add(id) }
watch(() => props.selected, selected => {
  const parts = props.files.find(file => file.path === selected)?.module_id?.split('.') || []
  for (let i = 1; i < parts.length; i++) collapsed.value.delete(parts.slice(0, i).join('.'))
})
</script>

<template>
  <template v-for="row in rows" :key="(row.folder ? 'folder:' : 'module:') + row.id">
    <button v-if="row.folder" class="plain sheet-link" :style="{ paddingLeft: `${10 + row.depth * 14}px` }" :aria-label="`Module folder ${row.id}`" :aria-expanded="!collapsed.has(row.id)" @click="toggle(row.id)"><NotebookIcon name="folder" /><span>{{ row.name }}</span><span aria-hidden="true">{{ collapsed.has(row.id) ? '›' : '⌄' }}</span></button>
    <button v-else-if="row.file" class="plain sheet-link" :class="{ active: selected === row.file.path }" :style="{ paddingLeft: `${10 + row.depth * 14}px` }" :aria-label="row.id" :aria-current="selected === row.file.path ? 'page' : undefined" :title="`${row.id} · ${row.file.path}`" @click="emit('open', row.file.path)"><NotebookIcon name="sheet" /><span>{{ row.name }}</span><span v-if="changes[row.file.path] !== undefined" aria-label="Unsaved file">•</span></button>
  </template>
</template>
