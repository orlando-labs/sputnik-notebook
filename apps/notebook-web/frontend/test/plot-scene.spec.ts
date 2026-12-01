import { expect, test } from '@playwright/test'
import { axisTicks, drawPlot, legendLayout, paperGridLines, parseScene, plotFrame, tick, type Viewport } from '../src/plot'
import { chartFigure, chartsFigure } from '../src/telemetry'
import { displayError } from '../src/displays'

function fixture() {
  return {
    version: 2, bounds: [-1, -1, 3, 3], frame: [40, 40, 400, 280], padding: 40,
    color_scale: false, aspect_equal: false, y_down: false, axes: true,
    background: '#faf3df', title: '', x_label: 'X', y_label: 'Y', layers: [], decorations: [],
    typography: { size: 16, color: '#1f2937' }, ticks: { x_step: 1, y_step: 1 },
    paper: { ink: '#cc8653', spacing: 4, width: 40, height: 40, rgba: Buffer.alloc(40 * 40 * 4, 255).toString('base64') },
  }
}
test('paper scene validates bounded pixels, style, steps, and legacy compatibility', () => {
  const source = fixture()
  const parsed = parseScene(JSON.stringify(source), 480, 360)!
  expect(parsed.paper?.pixels.length).toBe(6400)
  expect(parsed.typography).toEqual({ size: 16, color: '#1f2937' })
  const legacy: any = { ...source, version: 1 }
  delete legacy.paper; delete legacy.typography; delete legacy.ticks
  expect(parseScene(JSON.stringify(legacy), 480, 360)?.version).toBe(1)
  const bad: ((v: any) => void)[] = [
    v => { v.version = 99 }, v => { v.paper.width = 1000000 },
    v => { v.paper.spacing = 33 }, v => { v.paper.rgba = 'https://invalid.example/image' },
    v => { v.paper.rgba = Buffer.alloc(6399).toString('base64') },
    v => { v.paper.ink = 'url(https://invalid.example/)' },
    v => { v.typography.size = 0 }, v => { v.typography.color = 'red' },
    v => { v.ticks.x_step = -1 }, v => { v.ticks.y_step = 1e-200 },
    v => { v.ticks = [] }, v => { delete v.typography },
    v => { v.version = 1 },
  ]
  for (const change of bad) { const altered = structuredClone(source); change(altered); expect(parseScene(JSON.stringify(altered), 480, 360)).toBeNull() }
})
test('axis name keeps a bottom inset on empty charts and charts with a legend', () => {
  const source = parseScene(JSON.stringify(fixture()), 480, 360)!
  for (const size of [11, 24]) for (const legend of [[], [{ name: 'train', color: '#a7513f' }]]) {
    const scene = { ...source, padding: 44, paper: undefined, bounds: [0, 0, 1, 1] as Viewport,
      typography: { size, color: '#1f2937' }, title: 'baseline cross-entropy', x_label: 'Epoch', legend }
    const labels: { text: string; y: number; size: number }[] = []
    const ctx = new Proxy({ font: '', fillText(text: string, _x: number, y: number) {
      labels.push({ text, y, size: parseFloat(this.font) })
    } }, { get(target, key) { return key in target ? target[key as keyof typeof target] : () => {} } })
    drawPlot(ctx as unknown as CanvasRenderingContext2D, scene, scene.bounds, 940, 420)
    const label = labels.find(v => v.text === 'Epoch')!
    expect(label.y + label.size).toBeLessThanOrEqual(420 - legendLayout(scene, 940).height - 12)
    const noAxes = plotFrame({ ...scene, axes: false, legend: [] }, scene.bounds, 940, 420)
    expect(noAxes.y + noAxes.height).toBe(420 - 44)
    const noName = plotFrame({ ...scene, x_label: '', legend: [] }, scene.bounds, 940, 420)
    expect(noName.y + noName.height).toBe(420 - Math.max(44, size + 24))
  }
})
test('exported legends wrap long names inside the paper while preserving the plot size', () => {
  const source = parseScene(JSON.stringify(fixture()), 480, 360)!
  const legend = Array.from({ length: 11 }, (_, i) => ({ name: `${i} A very long class name that stays in the exported chart`, color: '#2276da' }))
  const scene = { ...source, legend }, layout = legendLayout(scene, 280)
  expect(layout.cells).toHaveLength(11)
  expect(layout.cells.every(cell => cell.lines.length > 1)).toBe(true)
  expect(layout.cells.map(cell => cell.lines.join(' '))).toEqual(legend.map(entry => entry.name))
  const plot = plotFrame(source, source.bounds, 280, 300)
  expect(layout.cells[0]!.x).toBe(plot.x)
  expect(layout.height - layout.cells.at(-1)!.y).toBeGreaterThan(scene.padding)
  expect(plotFrame(scene, scene.bounds, 280, 300 + layout.height)).toEqual(plot)
  expect(layout.cells.every(cell => cell.x >= 16 && cell.y >= 0 && cell.y < layout.height)).toBe(true)
})
test('narrow axes always have at least two distinct labels with automatic and coarse explicit steps', () => {
  const source = parseScene(JSON.stringify(fixture()), 480, 360)!
  for (const paper of [source.paper, undefined]) for (const requested of [false, true]) {
    const scene = { ...source, paper, ticks: { x_step: requested ? 100 : null, y_step: requested ? 100 : null } }
    for (const view of [[0, .265, 3, .445], [1.01, 83.1, 1.09, 96.9], [-.48, -.48, -.26, -.26],
      [1e10, 1e-8, 1e10 + .1, 1.1e-8]] as Viewport[]) {
      const f = plotFrame(scene, view, 350, 240)
      for (const axis of ['x', 'y'] as const) {
        const { values, step } = axisTicks(scene, view, f, axis)
        const low = view[axis === 'x' ? 0 : 1], high = view[axis === 'x' ? 2 : 3]
        expect(values.length).toBeGreaterThanOrEqual(2)
        expect(values.every(value => value >= low && value <= high)).toBe(true)
        expect(new Set(values.map(value => tick(value, Math.min(step, high - low)))).size).toBeGreaterThanOrEqual(2)
        if (paper) expect(paperGridLines(scene, view, f).filter(l => l.axis === axis && l.level === 10).map(l => l.value)).toEqual(values)
      }
    }
  }
})
test('live single- and multi-series charts use validated authored X and Y tick steps', () => {
  const chart = { id: 'loss', points: [[1, .265], [2, .445]] as [number, number][], total_points: '2' }
  const style = { x_step: .5, y_step: .05 }
  for (const figure of [chartFigure(chart, style)!, chartsFigure([{ chart, stroke: '#2276da' }, { chart, stroke: '#cc6600' }], style)!]) {
    const scene = parseScene(figure.plot_scene!, figure.width, figure.height)!
    expect(scene.ticks).toEqual(style)
    const f = plotFrame(scene, scene.bounds, 600, 360)
    expect(axisTicks(scene, scene.bounds, f, 'x').step).toBe(.5)
    expect(axisTicks(scene, scene.bounds, f, 'y').step).toBe(.05)
  }
  for (const key of ['x_step', 'y_step']) {
    for (const value of [0, -1, 1e-151, 1e100, '0.5', true]) {
      expect(displayError({ id: 'loss', kind: 'live_chart', title: 'Loss', [key]: value })).toContain('tick step must be positive')
    }
    expect(displayError({ id: 'loss', kind: 'live_chart', title: 'Loss', [key]: .5 })).toBe('')
    expect(displayError({ id: 'loss', kind: 'live_chart', title: 'Loss' })).toBe('')
  }
})
test('major paper lines and ticks agree through zoom, pan, Y direction, and aspect', () => {
  const scene = parseScene(JSON.stringify(fixture()), 480, 360)!
  for (const down of [false, true]) for (const equal of [false, true]) for (const view of [[-1, -1, 3, 3], [.25, -.6, 2.25, 1.4], [-3, -2, 1, 2]] as Viewport[]) {
    const s = { ...scene, y_down: down, aspect_equal: equal }, f = plotFrame(s, view, 480, 360)
    const lines = paperGridLines(s, view, f)
    for (const axis of ['x', 'y'] as const) {
      const values = axisTicks(s, view, f, axis).values
      const major = lines.filter(l => l.axis === axis && l.level === 10)
      expect(major.map(l => l.value)).toEqual(values)
      for (const line of major) {
        const expected = axis === 'x' ? f.x + (line.value - view[0]) / (view[2] - view[0]) * f.width
          : f.y + (down ? line.value - view[1] : view[3] - line.value) / (view[3] - view[1]) * f.height
        expect(line.position).toBeCloseTo(expected, 8)
      }
    }
  }
  const original: Viewport = [-1, -1, 3, 3], zoom: Viewport = [.25, -1, 2.25, 3]
  const first = paperGridLines(scene, original, plotFrame(scene, original, 480, 360))
  const second = paperGridLines(scene, zoom, plotFrame(scene, zoom, 480, 360))
  const f = plotFrame(scene, original, 480, 360), z = plotFrame(scene, zoom, 480, 360)
  expect(first.find(l => l.axis === 'x' && l.value === 0)?.position).toBeCloseTo(f.x + f.width / 4)
  expect(second.find(l => l.axis === 'x' && l.value === 1)?.position).toBeCloseTo(z.x + .75 / 2 * z.width)
  const gap = (lines: typeof first) => lines.find(l => l.axis === 'x' && l.value === 2)!.position - lines.find(l => l.axis === 'x' && l.value === 1)!.position
  expect(gap(second) / gap(first)).toBeCloseTo(2)
  const far: Viewport = [-1e12, -1e12, 1e12, 1e12]
  expect(paperGridLines(scene, far, plotFrame(scene, far, 480, 360)).length).toBeLessThan(4096)
  const automatic = { ...scene, ticks: { x_step: null, y_step: null } }
  const panned: Viewport = [-.3, -.6, 3.7, 3.4]
  expect(paperGridLines(automatic, panned, plotFrame(automatic, panned, 480, 360)).some(l => l.axis === 'x' && l.value === 0 && l.level === 10)).toBe(true)
})
