<script setup lang="ts">
import { nextTick, onMounted, onUnmounted, ref } from 'vue'
import NotebookIcon from './NotebookIcon.vue'

const props = defineProps<{
  label: string
  items: { id: string; title: string; count?: number }[]
  active: string
  editable: boolean
}>()
const emit = defineEmits<{ select: [id: string]; move: [id: string, target: string] }>()
// Each list owns its drag: files, other notebooks and the other section are rejected.
const dragging = ref(''), target = ref('')
const navigation = ref<HTMLElement>(), menuElement = ref<HTMLElement>()
const menu = ref<{ id: string; x: number; y: number } | null>(null)
function closeMenu() { menu.value = null }
function outside(event: PointerEvent) {
  if (!menuElement.value?.contains(event.target as Node)) closeMenu()
}
function start(event: DragEvent, id: string) {
  if (!props.editable || !event.dataTransfer) { event.preventDefault(); return }
  closeMenu(); dragging.value = id
  event.dataTransfer.effectAllowed = 'move'
  event.dataTransfer.setData('application/x-sputnik-sidebar', id)
}
function over(event: DragEvent, id: string) {
  if (!props.editable || !dragging.value || dragging.value === id || !event.dataTransfer) return
  event.preventDefault(); event.dataTransfer.dropEffect = 'move'; target.value = id
}
function end() { dragging.value = ''; target.value = '' }
function drop(event: DragEvent, id: string) {
  if (props.editable && dragging.value && event.dataTransfer?.getData('application/x-sputnik-sidebar') === dragging.value) {
    event.preventDefault(); emit('move', dragging.value, id)
  }
  end()
}
function move(id: string, offset: number) {
  const index = props.items.findIndex(item => item.id === id), next = props.items[index + offset]
  if (props.editable && index >= 0 && next) emit('move', id, next.id)
  const restoreFocus = !!menu.value
  closeMenu()
  if (restoreFocus) void nextTick(() => focusRow(id))
}
function focusRow(id: string) {
  Array.from(navigation.value?.querySelectorAll<HTMLButtonElement>('button') || []).find(button => button.dataset.sidebarId === id)?.focus({ preventScroll: true })
}
function showMenu(event: MouseEvent, id: string) {
  if (!props.editable) return
  event.preventDefault()
  const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
  menu.value = { id, x: Math.max(8, Math.min(event.clientX || rect.left, innerWidth - 188)), y: Math.max(8, Math.min(event.clientY || rect.bottom, innerHeight - 100)) }
  void nextTick(() => menuElement.value?.querySelector<HTMLButtonElement>('button:not(:disabled)')?.focus({ preventScroll: true }))
}
function key(event: KeyboardEvent, id: string) {
  if (event.altKey && ['ArrowUp', 'ArrowDown'].includes(event.key) && props.editable) {
    event.preventDefault(); move(id, event.key === 'ArrowUp' ? -1 : 1)
  }
}
function escape(event: KeyboardEvent) {
  if (event.key === 'Escape' && menu.value) { const id = menu.value.id; closeMenu(); focusRow(id) }
}
function menuKey(event: KeyboardEvent) {
  if (!['ArrowUp', 'ArrowDown', 'Home', 'End', 'Tab'].includes(event.key)) return
  if (event.key === 'Tab') { closeMenu(); return }
  event.preventDefault()
  const buttons = Array.from(menuElement.value?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') || [])
  const index = buttons.indexOf(document.activeElement as HTMLButtonElement)
  const next = event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1 : (index + (event.key === 'ArrowUp' ? -1 : 1) + buttons.length) % buttons.length
  buttons[next]?.focus()
}
onMounted(() => {
  window.addEventListener('pointerdown', outside)
  window.addEventListener('keydown', escape)
  window.addEventListener('blur', closeMenu)
})
onUnmounted(() => {
  window.removeEventListener('pointerdown', outside)
  window.removeEventListener('keydown', escape)
  window.removeEventListener('blur', closeMenu)
})
</script>

<template>
  <nav ref="navigation" class="sheet-list" :aria-label="label">
    <button v-for="item in items" :key="item.id" class="plain sheet-link" :class="{ active: item.id === active, 'sidebar-dragging': dragging === item.id, 'sidebar-drop-target': target === item.id }"
      :aria-current="item.id === active ? 'page' : undefined" :draggable="editable" :data-sidebar-id="item.id"
      :title="editable ? 'Drag to reorder · Alt+↑ / Alt+↓ · Right-click for move commands' : undefined"
      @click="emit('select', item.id)" @keydown="key($event, item.id)" @contextmenu="showMenu($event, item.id)"
      @dragstart="start($event, item.id)" @dragover="over($event, item.id)" @dragleave="target = ''" @dragend="end" @drop="drop($event, item.id)">
      <NotebookIcon name="sheet" /><span>{{ item.title || `Untitled ${label === 'Sheets' ? 'sheet' : 'board'}` }}</span><span v-if="item.count !== undefined" class="sheet-cell-count">{{ item.count }}</span>
    </button>
  </nav>
  <Teleport to="body">
    <div v-if="menu && editable" ref="menuElement" class="sidebar-reorder-menu" role="menu" :aria-label="`Reorder ${label.toLowerCase()}`" :style="{ left: menu.x + 'px', top: menu.y + 'px' }" @click.stop @keydown="menuKey">
      <button role="menuitem" :disabled="items[0]?.id === menu.id" @click="move(menu.id, -1)">Move up</button>
      <button role="menuitem" :disabled="items.at(-1)?.id === menu.id" @click="move(menu.id, 1)">Move down</button>
    </div>
  </Teleport>
</template>
