<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { downloadRaster, rasterURL, type ImageSeries } from './rich'
const props = withDefaults(defineProps<{ series: ImageSeries; mode?: string; maxHeight?: number; allowSave?: boolean; shadow?: boolean }>(), { allowSave: true, shadow: undefined })
const index = ref(0)
const failed = ref(false)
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
    <div class="image-viewport" :class="[mode ? 'image-mode-' + mode : '', { 'image-shadow': shadow ?? image?.shadow, 'image-height-limited': heightLimit !== undefined }]" :style="viewportStyle"><img v-if="image && url && !failed" :src="url" :alt="image.caption || series.caption || 'Notebook image'" :width="image.width" :height="image.height" @error="failed = true">
      <p v-else class="rich-unavailable">{{ image ? 'Image preview unavailable' : 'No images in this collection' }}</p>
    </div>
    <p v-if="image?.caption && image.caption !== series.caption" class="image-caption">{{ image.caption }}</p>
    <div class="figure-footer">
      <span v-if="series.images.length > 1" class="image-pagination"><button aria-label="Previous image" :disabled="index === 0" @click="index--">‹</button><span aria-label="Image position">{{ index + 1 }} / {{ series.images.length }}</span><button aria-label="Next image" :disabled="index + 1 >= series.images.length" @click="index++">›</button></span>
      <span v-if="image">{{ image.width }} × {{ image.height }}</span>
      <button v-if="image && allowSave !== false" :disabled="!url" @click="downloadRaster(image)">Save image…</button>
    </div>
  </section>
</template>
