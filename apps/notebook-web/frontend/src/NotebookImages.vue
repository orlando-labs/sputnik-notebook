<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { downloadRaster, rasterURL, type ImageSeries } from './rich'
import NotebookImageViewer from './NotebookImageViewer.vue'
const props = withDefaults(defineProps<{ series: ImageSeries; mode?: string; maxHeight?: number; allowSave?: boolean; shadow?: boolean }>(), { allowSave: true, shadow: undefined })
const index = ref(0)
const failed = ref(false)
const viewing = ref<{ images: ImageSeries['images']; index: number } | null>(null)
function open() { if (url.value && !failed.value) viewing.value = { images: [...props.series.images], index: index.value } }
const image = computed(() => props.series.images[index.value])
const url = computed(() => image.value ? rasterURL(image.value) : '')
const heightLimit = computed(() => typeof props.maxHeight === 'number' && Number.isFinite(props.maxHeight) && props.maxHeight > 0 ? props.maxHeight : undefined)
const viewportStyle = computed(() => heightLimit.value === undefined ? undefined : {
  '--image-max-height': `${heightLimit.value}px`,
  '--image-max-width': `${heightLimit.value * (image.value ? image.value.width / Math.max(1, image.value.height) : 1)}px`,
})
watch(() => props.series, () => { index.value = Math.min(index.value, Math.max(0, props.series.images.length - 1)) })
watch(url, () => { failed.value = false })
</script>

<template>
  <section class="rich-images" aria-label="Image result" data-testid="rich-images">
    <h3 v-if="series.caption" class="figure-caption">{{ series.caption }}</h3>
    <div class="image-viewport" :class="[mode ? 'image-mode-' + mode : '', { 'image-shadow': shadow ?? image?.shadow, 'image-height-limited': heightLimit !== undefined }]" :style="viewportStyle" :role="url && !failed ? 'button' : undefined" :tabindex="url && !failed ? 0 : undefined" :aria-label="url && !failed ? 'Open image viewer' : undefined" @click="open" @keydown.enter.prevent="open" @keydown.space.prevent="open"><img v-if="image && url && !failed" :src="url" :alt="image.caption || series.caption || 'Notebook image'" :width="image.width" :height="image.height" @error="failed = true">
      <p v-else class="rich-unavailable">{{ image ? 'Image preview unavailable' : 'No images in this collection' }}</p>
    </div>
    <p v-if="image?.caption && image.caption !== series.caption" class="image-caption">{{ image.caption }}</p>
    <div class="figure-footer">
      <span v-if="series.images.length > 1" class="image-pagination"><button aria-label="Previous image" :disabled="index === 0" @click="index--">‹</button><span aria-label="Image position">{{ index + 1 }} / {{ series.images.length }}</span><button aria-label="Next image" :disabled="index + 1 >= series.images.length" @click="index++">›</button></span>
      <span v-if="image">{{ image.width }} × {{ image.height }}</span>
      <button v-if="image" :disabled="!url || failed" @click="open">Open image…</button>
      <button v-if="image && allowSave !== false" :disabled="!url" @click="downloadRaster(image)">Save image…</button>
    </div>
  </section>
  <NotebookImageViewer v-if="viewing" :images="viewing.images" :initial-index="viewing.index" :caption="series.caption" :allow-save="allowSave" @close="viewing = null" />
</template>
