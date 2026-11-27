<script setup lang="ts">
import { computed, inject } from 'vue'
import type { CellResult } from './execution'
import { outputNavigationKey } from './output-source'
const props = defineProps<{ output: CellResult['output'][number] }>()
const navigation = inject(outputNavigationKey, undefined)
const source = computed(() => navigation?.source(props.output))
</script>
<template>
  <button v-if="source" type="button" class="output-source-link" :aria-label="`Open source ${source.label}`" :title="`Show source · ${source.label}`" @click="navigation?.reveal(source)">{{ source.label }}</button>
</template>
