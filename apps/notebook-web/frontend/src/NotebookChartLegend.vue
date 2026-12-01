<script setup lang="ts">
import type { ChartSeriesSettings } from './inputs'
defineProps<{ series: ChartSeriesSettings[]; hidden: string[] }>()
defineEmits<{ toggle: [id: string] }>()
</script>
<template>
  <div v-if="series.length > 1" class="chart-series-legend" role="group" aria-label="Chart series">
    <button v-for="item in series" :key="item.id" class="plain" :aria-label="`Toggle series ${item.title}`" :aria-pressed="!hidden.includes(item.id)" :style="{ '--series-color': item.stroke }" @click="$emit('toggle', item.id)"><span aria-hidden="true">{{ hidden.includes(item.id) ? '○' : '●' }}</span>{{ item.title }}</button>
  </div>
</template>
