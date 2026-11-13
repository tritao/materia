# Edge density: lines closer than a pixel

Status: built 2026-11-13 with rule 3 (runs of repeated detail fade); the choice stays open to a live look at the hobber.

## Problem

Feature edges draw at full weight however close together they land on screen. A hob's teeth (0.94 mm pitch at
module 0.3), a rail's grooves or a knurl's ribs put two or more edges within one pixel at ordinary viewing distances,
and the strokes merge into a grey band that hides the shading under it. Step edges already fade by their height over a
pixel (`EDGE_SIGNIFICANCE.md`); corners do not, and most of this clutter is corners: tooth flanks and tips, groove walls.

## Rule

Each corner segment carries a spacing `s`: the width of the narrowest B-rep face beside it, measured across the edge,
which is the distance to the next edge that face is bounded by. The stroke shader scales coverage by `s / (k p)`, with
`p` the world size of one pixel at the segment's depth (the same `p` the step rule uses) and `k` the number of pixels
two lines need between them to read as two (about 2). Coverage is continuous in `s / p`: nothing pops while zooming, and
an edge of a face wider than `k` pixels draws fully, so every view that reads well today is unchanged.

**The open choice: outlines.** A thin plate's end face is narrow too, so the rule fades a 1 mm plate's outline once
1 mm is under two pixels, although that outline is what shows the plate at all. Three ways:

1. **Fade them too.** The shading boundary still shows the plate; the drawing is cleaner but loses its outlines at a
   distance.
2. **Only faces between two faces of the same orientation fade** (a tooth flank between tip and root, a groove wall):
   repeated detail fades, an end face between a plate's two sides (opposite normals) keeps its edges.
3. **Only runs fade:** a face counts as narrow only if its neighbours across the next edges are narrow too, so a
   pattern (teeth, grooves, ribs) fades and a single narrow face (a plate's end, a chamfer) keeps its lines.

Recommendation: 3. It matches what clutters (repeated detail) and keeps every single feature, at the cost of a
neighbourhood walk in the analysis (once per mesh, not per frame).

## Steps

| Step | What | Check |
|---|---|---|
| D0 | Measure: the hobber's cutting and overview views through `DepthCapture`, counting stroke pixels covered by more than one segment. | A number per view to compare against after D3. |
| D1 | `MeshFeatureEdges` reports a spacing per corner segment under the chosen rule (beside the step it reports today). | Unit cases: a box (no fade), a 1 mm plate (no fade under rule 3), a 20-tooth comb (every tooth edge has the tooth's width), a single chamfer (no fade). |
| D2 | Segments carry the spacing through `GeometryData`, the scene payload and the stroke vertex buffer, as the step does. | SceneKit payload tests; existing stroke tests unchanged. |
| D3 | The stroke shader multiplies coverage by `clamp(s / (k p), 0, 1)` beside the step factor. | GPU test: a comb at 0.5 px pitch draws faint, at 5 px fully; a box edge fully at both. |
| D4 | Compare with D0 on the hobber views; record the views in `app/tests/depth-precision/`. | `frame.png` crops before and after, and the overlap counts. |

## Findings

- D0 (`DepthCapture` writes `density.png` and `density.json`: visible CAD stroke pixels and how many segments pass
  through each, counting a segment only where it lies on the visible surface). The hobber's cutting presentation:

  | View (`app/tests/depth-precision/`) | Stroke pixels | Two or more segments | Four or more |
  |---|---|---|---|
  | `hobber-cutting.json` (49 mm) | 4,627 | 43 (1%) | 0 |
  | `hobber-cutting-mid.json` (0.6 m) | 6,830 | 2,020 (30%) | 306 (4%) |
  | `hobber-cutting-far.json` (2.4 m) | 2,991 | 1,355 (45%) | 465 (16%) |

  At a distance the crowding sits in small repeated detail (fastener heads, the rotary table's bolt ring); plain
  blocks keep single lines. That is what rule 3 fades and the others would over-fade or miss.
- D1-D3 use one channel. A stroke already carries a size it needs on screen to draw fully (the step's height); a
  corner in a run now carries half the narrower face's width there (`MeshFeatureEdges.sizes`: the run is both faces
  narrow and alike, the wider at most four times the narrower). The shader's existing `size / pixel` fade then does
  the rest: no new payload field or shader change. Repeated detail with parallel faces (square teeth, a sawtooth) was
  already a step; the new path covers what is not (a bolt head's hexagon, curved teeth). `EdgeStepSmoke` checks both.
- D4, counting each B-rep edge once per pixel and only where it draws at least half its coverage (counting tessellated
  segments had counted every curve's joints as crowding):

  | View | Two or more edges, before / after | Four or more, before / after |
  |---|---|---|
  | `hobber-cutting-mid.json` | 1,432 / 1,423 | 118 / 105 |
  | `hobber-cutting-far.json` | 1,100 / 1,036 | 218 / 176 |

  Modest on this scene: most shared pixels are where edges meet at a corner, and the ring's concentric outlines lie
  beside a much wider face, so they are not runs and keep their lines. Fastener heads lighten. The dense hob is where
  the rule should show most.
