These 80 × 80 PNG tiles are the original `texture_raster.png` bytes returned by
`plot.graph_paper(style: :amber)` and `plot.graph_paper(style: :blue)` (plot 0.3.3).
They contain paper grain only; the shared scene renderer draws the data grid.
Do not redraw or smooth these pixels with AppKit paths.

Regenerate from the notebook repository root:

```sh
../sputnik-lang/build/sputnik run tools/notebook-macos/generate-chart-paper.build.yaml \
  --grant ffi --grant fs.write=tools/notebook-macos/Assets/GraphPaper
```

The test compares decoded amber pixels with the real plot scene's SHA-256
(`59eae799239ed87d595bcea9cafd20c6e66f2181bff7a03af727e369fa1be1cd`),
and checks grain, tile phase and unfiltered rendering in 1× and 2× PNGs.
