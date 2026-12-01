<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { downloadRaster, rasterURL, type Figure } from './rich'

const props = withDefaults(defineProps<{ images: Figure[]; initialIndex?: number; caption?: string; allowSave?: boolean }>(), { initialIndex: 0, allowSave: true })
const emit = defineEmits<{ close: [] }>()
const dialog = ref<HTMLDialogElement>(), viewport = ref<HTMLElement>()
const index = ref(Math.max(0, Math.min(props.initialIndex, props.images.length - 1)))
const image = computed(() => props.images[index.value])
const mode = ref<'fit' | 'fill' | 'custom'>('fit'), scale = ref(1), rotation = ref(0), flipX = ref(false), flipY = ref(false)
const size = ref({ width: 1, height: 1 }), natural = ref({ width: 1, height: 1 }), pan = ref({ x: 0, y: 0 }), failed = ref(false), light = ref(false)
const dragging = ref(false)
const pixelRatio = window.devicePixelRatio || 1
const dimensions = computed(() => ({ width: image.value?.width || natural.value.width, height: image.value?.height || natural.value.height }))
const oriented = computed(() => rotation.value % 180 ? { width: dimensions.value.height, height: dimensions.value.width } : dimensions.value)
const fitScale = computed(() => Math.min(size.value.width / oriented.value.width, size.value.height / oriented.value.height))
const effectiveScale = computed(() => mode.value === 'fit' ? fitScale.value : mode.value === 'fill' ? Math.max(size.value.width / oriented.value.width, size.value.height / oriented.value.height) : scale.value)
const percent = computed(() => Math.round(effectiveScale.value * pixelRatio * 100))
const imageStyle = computed(() => ({ width: `${dimensions.value.width}px`, height: `${dimensions.value.height}px`, transform: `translate(-50%, -50%) translate(${pan.value.x}px, ${pan.value.y}px) scale(${effectiveScale.value}) scale(${flipX.value ? -1 : 1}, ${flipY.value ? -1 : 1}) rotate(${rotation.value}deg)` }))
let observer: ResizeObserver | undefined
let pointer: { id: number; x: number; y: number; pan: { x: number; y: number } } | undefined
const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null

function constrainPan() {
  const x = Math.max(0, (oriented.value.width * effectiveScale.value - size.value.width) / 2)
  const y = Math.max(0, (oriented.value.height * effectiveScale.value - size.value.height) / 2)
  pan.value = { x: Math.max(-x, Math.min(x, pan.value.x)), y: Math.max(-y, Math.min(y, pan.value.y)) }
}
function setMode(value: 'fit' | 'fill') { mode.value = value; pan.value = { x: 0, y: 0 } }
function actualSize() { mode.value = 'custom'; scale.value = 1 / pixelRatio; pan.value = { x: 0, y: 0 } }
function zoom(factor: number, anchor = { x: 0, y: 0 }) {
  const previous = effectiveScale.value
  // Keep tiny images and very large images usable at both fit and 1:1.
  scale.value = Math.max(Math.min(fitScale.value, 1 / pixelRatio) / 16, Math.min(Math.max(fitScale.value, 1 / pixelRatio) * 32, previous * factor))
  mode.value = 'custom'
  const ratio = scale.value / previous
  pan.value = { x: anchor.x - (anchor.x - pan.value.x) * ratio, y: anchor.y - (anchor.y - pan.value.y) * ratio }
  constrainPan()
}
function rotate(amount: number) { rotation.value = (rotation.value + amount + 360) % 360; pan.value = { x: 0, y: 0 } }
function reset() { rotation.value = 0; flipX.value = false; flipY.value = false; setMode('fit') }
function choose(value: number) {
  if (value < 0 || value >= props.images.length) return
  index.value = value; failed.value = false; natural.value = { width: 1, height: 1 }; stopDrag(); reset()
}
function loaded(event: Event) { const img = event.target as HTMLImageElement; natural.value = { width: img.naturalWidth, height: img.naturalHeight } }
function down(event: PointerEvent) {
  if (event.button !== 0 || pointer) return
  event.preventDefault(); viewport.value?.focus(); viewport.value?.setPointerCapture(event.pointerId)
  pointer = { id: event.pointerId, x: event.clientX, y: event.clientY, pan: { ...pan.value } }; dragging.value = true
}
function move(event: PointerEvent) {
  if (!pointer || event.pointerId !== pointer.id) return
  pan.value = { x: pointer.pan.x + event.clientX - pointer.x, y: pointer.pan.y + event.clientY - pointer.y }; constrainPan()
}
function stopDrag() {
  const id = pointer?.id; pointer = undefined; dragging.value = false
  if (id !== undefined && viewport.value?.hasPointerCapture(id)) viewport.value.releasePointerCapture(id)
}
function wheel(event: WheelEvent) {
  event.preventDefault()
  if (!event.ctrlKey && !event.metaKey) {
    pan.value = { x: pan.value.x - event.deltaX, y: pan.value.y - event.deltaY }; constrainPan(); return
  }
  const rect = viewport.value!.getBoundingClientRect()
  zoom(Math.exp(-Math.max(-100, Math.min(100, event.deltaY)) * .01), { x: event.clientX - rect.left - rect.width / 2, y: event.clientY - rect.top - rect.height / 2 })
}
function key(event: KeyboardEvent) {
  if (event.ctrlKey || event.metaKey || event.altKey || (event.target as HTMLElement).matches('input, select, textarea')) return
  const actions: Record<string, () => void> = { '+': () => zoom(1.25), '=': () => zoom(1.25), '-': () => zoom(1 / 1.25), '0': reset, '1': actualSize, f: () => setMode('fit'), r: () => rotate(90), ArrowLeft: () => choose(index.value - 1), ArrowRight: () => choose(index.value + 1) }
  const action = actions[event.key]; if (action) { event.preventDefault(); event.stopPropagation(); action() }
}
onMounted(() => {
  dialog.value?.showModal(); viewport.value?.focus()
  observer = new ResizeObserver(entries => { const rect = entries[0]!.contentRect; size.value = { width: Math.max(1, rect.width), height: Math.max(1, rect.height) }; constrainPan() })
  if (viewport.value) { observer.observe(viewport.value); viewport.value.addEventListener('wheel', wheel, { passive: false }) }
})
onBeforeUnmount(() => { observer?.disconnect(); viewport.value?.removeEventListener('wheel', wheel); stopDrag(); dialog.value?.close(); opener?.focus({ preventScroll: true }) })
</script>

<template>
  <Teleport to="body">
    <dialog ref="dialog" class="image-viewer" aria-label="Image viewer" @cancel.prevent="emit('close')" @keydown="key">
      <header class="image-viewer-header">
        <div class="image-pagination"><button aria-label="Previous image" :disabled="index === 0" @click="choose(index - 1)">‹</button><span aria-label="Image position">{{ index + 1 }} / {{ images.length }}</span><button aria-label="Next image" :disabled="index + 1 >= images.length" @click="choose(index + 1)">›</button></div>
        <strong>{{ image?.caption || caption || 'Notebook image' }}</strong><button @click="emit('close')">Done</button>
      </header>
      <div class="image-viewer-tools" role="toolbar" aria-label="Image view controls">
        <button aria-label="Zoom out" title="Zoom out (−)" @click="zoom(1 / 1.25)">−</button><output aria-label="Image zoom">{{ percent }}%</output><button aria-label="Zoom in" title="Zoom in (+)" @click="zoom(1.25)">+</button>
        <button :aria-pressed="mode === 'fit'" title="Fit image (F)" @click="setMode('fit')">Fit</button><button :aria-pressed="mode === 'fill'" @click="setMode('fill')">Fill</button><button title="One image pixel per screen pixel (1)" @click="actualSize">1:1</button>
        <button aria-label="Rotate left" title="Rotate left 90°" @click="rotate(-90)">↶</button><button aria-label="Rotate right" title="Rotate right 90° (R)" @click="rotate(90)">↷</button>
        <button :aria-pressed="flipX" @click="flipX = !flipX">Flip horizontal</button><button :aria-pressed="flipY" @click="flipY = !flipY">Flip vertical</button><button title="Reset view (0)" @click="reset">Reset view</button>
        <button :aria-pressed="light" @click="light = !light">Light background</button>
        <button v-if="allowSave && image" :disabled="!rasterURL(image)" @click="downloadRaster(image)">Save original…</button>
      </div>
      <div ref="viewport" class="image-viewer-viewport" :class="{ 'image-viewer-light': light, dragging }" tabindex="0" aria-label="Image viewport" @pointerdown="down" @pointermove="move" @pointerup="stopDrag" @pointercancel="stopDrag" @lostpointercapture="stopDrag" @dblclick="mode === 'fit' ? actualSize() : setMode('fit')">
        <img v-if="image && rasterURL(image) && !failed" :key="index" :src="rasterURL(image)" :alt="image.caption || caption || 'Notebook image'" :style="imageStyle" :class="{ 'image-viewer-pixels': dimensions.width <= 64 && dimensions.height <= 64 }" draggable="false" @load="loaded" @error="failed = true">
        <p v-else class="rich-unavailable">Image preview unavailable</p>
      </div>
      <footer class="image-viewer-footer"><span>{{ dimensions.width }} × {{ dimensions.height }} px · {{ rotation }}°</span><span>Drag to pan · Ctrl-scroll to zoom · Double-click for fit / 1:1 · ← → to browse · Esc to close</span></footer>
    </dialog>
  </Teleport>
</template>
