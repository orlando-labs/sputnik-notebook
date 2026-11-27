<script setup lang="ts">
import NotebookRichOutput from './NotebookRichOutput.vue'
import NotebookTelemetry from './NotebookTelemetry.vue'
import NotebookOutputSourceLink from './NotebookOutputSourceLink.vue'
import { computed, ref } from 'vue'
import type { CellPresentation } from './execution'
import type { CellComponent } from './inputs'
import { automaticRich } from './displays'
import type { CodeDiagnostic } from './diagnostics'
import { outputDisplayText } from './output-text'
const props = defineProps<{ presentation: CellPresentation; components?: CellComponent[] }>()
const emit = defineEmits<{ revealError: [diagnostic: CodeDiagnostic] }>()
const diagnostics = computed(() => props.presentation.diagnostics || [])
const automatic = computed(() => automaticRich(props.presentation.rich, props.components || []))
const combined = ref(false), copyLabel = ref('Copy all')
const outputText = computed(() => props.presentation.output.map(event => event.text).join(''))
async function copyOutput() {
  try { await navigator.clipboard.writeText(outputText.value); copyLabel.value = 'Copied' }
  catch { copyLabel.value = 'Select text to copy' }
}
</script>

<template>
  <div class="cell-presentation" :class="{ 'previous-result': presentation.stale }" data-testid="cell-presentation">
    <div v-if="presentation.running || presentation.stale" class="cell-result-status">
      <span v-if="presentation.running" class="cell-running"><span class="running-dot"></span>Running</span>
      <span v-if="presentation.previous_run">Previous run · saved outputs</span>
      <span v-else-if="presentation.stale">Previous result · source or worker changed</span>
    </div>
    <div v-if="presentation.output.length" class="cell-console-block">
      <div v-if="combined" class="cell-console-tools"><button type="button" class="output-source-link" @click="combined = false">Separate events</button><button type="button" class="output-source-link" @click="copyOutput">{{ copyLabel }}</button></div>
      <pre v-if="combined" class="cell-console combined-console" aria-label="Combined cell output" tabindex="0">{{ outputDisplayText(outputText) }}</pre>
      <template v-else><div v-for="(chunk, index) in presentation.output" :key="index" class="cell-console-entry"><div class="cell-console-heading"><span>{{ chunk.stream }}</span><div class="cell-console-actions"><NotebookOutputSourceLink :output="chunk" /><button v-if="index === 0" type="button" class="output-source-link" @click="combined = true">View as text</button></div></div><pre class="cell-console" :class="{ 'stderr-output': chunk.stream === 'stderr' }" aria-label="Cell output">{{ outputDisplayText(chunk.text) }}</pre></div></template>
    </div>
    <pre v-if="presentation.error || diagnostics.length" class="cell-output-error" aria-label="Cell error"><template v-if="diagnostics.length"><template v-for="(diagnostic, index) in diagnostics" :key="index">{{ index ? '\n' : '' }}<button v-if="diagnostic.range && !(presentation.diagnostics_stale ?? presentation.stale)" type="button" class="plain text-button" @click="emit('revealError', diagnostic)">{{ diagnostic.message }}{{ diagnostic.truncated ? '…' : '' }}</button><template v-else>{{ diagnostic.message }}{{ diagnostic.truncated ? '…' : '' }}</template></template></template><template v-else>{{ presentation.error }}</template></pre>
    <NotebookTelemetry :rich="automatic" :identity="presentation.identity" :active="presentation.active" />
    <NotebookRichOutput :rich="automatic" :identity="presentation.identity" />
    <details v-if="presentation.result && presentation.rich.table" class="result-text"><summary>Text result</summary><pre class="cell-value" aria-label="Cell result">{{ presentation.result }}</pre></details>
    <pre v-else-if="presentation.result" class="cell-value" aria-label="Cell result">{{ presentation.result }}</pre>
    <div v-if="!presentation.result && !presentation.error && !diagnostics.length && !presentation.output.length && !presentation.running && !presentation.rich.table && !presentation.rich.displays.length && !presentation.rich.images.length && !presentation.rich.audio?.length && !presentation.rich.audio_limited && !presentation.rich.progress.length && !presentation.rich.stopwatches.length && !presentation.rich.charts.length && !presentation.rich.rich_unsupported && presentation.rich.elapsed_ms === null" class="cell-result-empty">No output loaded</div>
  </div>
</template>
