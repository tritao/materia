# Edge density: lines closer than a pixel

Status: 2026-12-22. In use: crowding is limited in screen space (the line layer, `line_density_limit` in
`gpu_executor.cpp`), and run detection is gone. An edge still needs its own step height or extent on screen. The rule and
steps D0 to D4 below are history. Outlines outlast internal
joints ("Outlines first", below). Open: extent per connected loop (L1).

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

## Review (2026-11-13) and next steps

Run detection approximates in object space what is a screen-space, aggregate effect, with four tuned constants; it
cannot see crowding between parts (a bolt ring is many parts), foreshortening or grazing faces, and it measured little
(218 to 176). Fading each line also cannot fix density: two lines a pixel apart fill the area at any alpha. Two
mechanisms, one job each:

1. **Is the feature resolvable** (per edge, static): the step height, and the projected extent of the connected feature
   the edge belongs to (a hole's whole rim loop, an outline chain), not of the single B-rep edge, so an outline made
   of short edges keeps its line.
2. **Are there too many lines here** (screen space): strokes go to their own layer; the composite scales their opacity
   by `min(1, D_max / local ink)`, ink from a mip of the layer over a few pixels. Isolated lines are unchanged; bands
   settle to a mid-tone over the shading. One parameter, works across parts.

| Step | What | Check |
|---|---|---|
| L0 | Measure the renderer, not a model of it: ink = `frame.png` minus `frame-shaded.png`; report local ink over 8x8 windows (share of surface pixels in windows over 60% ink); a CPU ray-cast of sampled edge points for false-visible and false-hidden counts; jitter and zoom sweeps for flicker. Baselines committed per recorded view, adding the bellows and the perforated strip. | Numbers per view. |
| L1 | Extent per connected feature loop; delete run detection (`width`, `RUN_RATIO`, `ALONG_COS`). | `EdgeStepSmoke`; the perforated strip view; L0. |
| L2 | Line layer and ink limit, prototype. | L0; a look. |
| L3 | Keep or drop L2; kept, strokes leave the multisampled pass. | Frame time. |

For the user: how grey a dense band settles (`D_max`), or simply thinner lines at distance; the line weight (0.85 px
half-width plus the antialiasing skirt); whether small parts lose all their lines at an overview.

## L2 prototype (2026-12-21)

The limit is 0.3; the measurements below were taken while it could be set. Strokes and section contours draw into a
one-sample RGBA8 layer after the scene pass resolves, and one full-screen pass (`lines_fragment.glsl`) composites it,
scaling each pixel by `min(1, limit / ink)`, where ink is the layer's mean coverage under a Gaussian of 3 px standard
deviation. A frame drawn straight to a window has no
layer and no limit; the editor's 3D view is always an image.

`archkit/examples/house.hxon` in the editor at 1600 x 1000, 4x MSAA; near-black pixels, and 8 x 8 windows over 60%
near-black (sampled every 4 px), after 0 and 12 wheel clicks out:

| Limit | Near-black px, 0 / 12 | Crowded windows, 0 / 12 |
|---|---|---|
| off | 26,869 / 14,793 | 539 / 361 |
| 0.2 | 4,847 / 2,301 | 47 / 0 |
| 0.3 | 9,491 / 3,845 | 59 / 0 |
| 0.45 | 20,481 / 10,499 | 117 / 48 |

The composite takes about 0.07 ms on an Intel Arrow Lake GPU, and the extra resolve about 0.04 ms.

- 0.2 thins isolated edges near others; 0.45 leaves heavy bands; 0.3 reads best on the house.
- A building's own outline fades with the wall-layer joints beside it, since the limit does not know which line matters. Fixed
  below, "Outlines first".
- The dots of the one-sample visibility test (`STROKE_VISIBILITY.md`) are fixed separately, below.

## Dotted lines (2026-12-22)

A point of an edge is visible where one of the four pixel centres around it shows one of the edge's faces. Faces narrower
than a pixel (a wall's layers seen from above) are missed by some centres, so the answer flipped along the edge and the
line drew as dots. `point_visibility` now has a third answer, undecided: the edge's own part is shown at the point's
distance, but by another face. An undecided or shown point draws with the shown share of the 13 pixels of edge around
it. Hidden points never draw and do not count, so lines neither leak past an occluder nor fade next to one.

`stroke_visibility_regression` has the case: an edge between two faces a seventh of a pixel wide. Darkening per column,
least / median: 0 / 232 before, 92 / 215 after.

The stroke pass on the house (1600 x 1000, 4x MSAA, Intel Arrow Lake) went from about 0.23 ms to an estimated 0.7 to 1 ms;
the GPU's clock varied between runs. Skipping the stretch where all four centres show the edge's own faces saved nothing
there.

## Outlines first (2026-12-22)

Under one limit, a building's outline faded with the wall-layer joints beside it. Strokes now also draw the coverage of
outlines alone into a second image of the line layer, and the composite gives outlines the limit first: with ink `o` from
outlines and `t` from all lines around a pixel, outlines scale by `min(1, limit / o)` and the others share what is left,
`(limit - scaled o) / (t - o)`.

A shown point of an edge is outline where one of the four pixel centres around it shows nothing, or a surface more than
eight pixels' worth of distance behind the point that is not one of the edge's own faces. It uses the reads the visibility
test already makes, and is averaged along the edge the same way, so it changes gradually. An edge of an interior wall in
front of a distant floor counts as an outline too: it bounds something. Section contours count as outlines; edges of
transparent parts, whose surroundings the visible-surface buffer does not hold, do not.

`stroke_visibility_regression` has a layered rim. Its outline's darkening is 651 alone; beside joints two pixels apart it
was 438 and is now 651, with the joints at 198.

The visibility test now runs only for pixels the line covers, and measures the surface's slope once per pixel instead of
at each point along the edge. GPU time on the house (1600 x 1000, 4x MSAA, Intel Arrow Lake), medians in ms:

| | Strokes | Composite |
|---|---|---|
| Before the dotted-line fix | 0.23 | 0.07 |
| Dotted-line fix | 0.71 | 0.07 |
| Visibility for covered pixels only | 0.46 | 0.07 |
| Outlines first | 0.53 | 0.11 |

## Recorded views (2026-12-22)

`DepthCapture` measures L0's ink from the frame as drawn, with and without its lines, over windows of 8x8 pixels, and fails
when more than 2% of the windows with lines are over 60%. Two views in `app/tests/depth-precision/` need no supplier files.
Windows over 60%, and the largest share:

| View | With the limit | Without it |
|---|---|---|
| `enclosure-far.json` | 0 of 652, 0.37 | 49 of 655, 0.81 |
| `press-brake-far.json` | 0 of 441, 0.42 | 20 of 442, 0.86 |

The hobber views need supplier CAD files under `build/suppliers`; without them the project does not open, which the tool now
reports instead of capturing an empty view.
