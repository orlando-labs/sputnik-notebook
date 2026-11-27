package notebook.chart_paper_assets

import plot

export main

# Run from the notebook repository root with generate-chart-paper.build.yaml.
# Keep the original PNG bytes: live charts must use plot's raster, not redraw it.
def main():
  [:amber, :blue].each |style|:
    paper = plot.graph_paper(style:)
    path = "tools/notebook-macos/Assets/GraphPaper/#{style}.png"
    fs.write_bytes(path, paper.texture_raster.png)
    print("#{style}: #{paper.texture_raster.width}x#{paper.texture_raster.height}")
  0
