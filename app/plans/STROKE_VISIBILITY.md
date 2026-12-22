# Stroke visibility: hidden edges through thin walls

Status: done 2026-11-11 for strokes and section contours (SV0-SV4 and the cleanup below); SV5 (web) statically checked,
not yet run in a browser.

## Problem

A CAD edge hidden under a thin wall is drawn through it when the wall is seen
obliquely. Found on the flexspline hobber's Z bellows: each loose skin's collar
edge lies 0.2 mm under the next skin's wall and shows as a line across every
skin (`app/plans/EDGE_SIGNIFICANCE.md`, Findings).

Mechanism, reproduced in a SceneKit GPU test at the editor's projection
(0.63 m, 1167 x 828): a stroke is a screen-space ribbon about two pixels wide
whose every fragment is depth-tested at the centre line's depth. Across those
pixels an oblique wall's depth changes by about 1 mm per pixel, so on one side
of the ribbon the wall lies behind the hidden edge and the ribbon passes.

| View | Wall | Pixels leaking (1x / 4x MSAA) |
|---|---|---|
| Oblique | 0.2 mm | 93 / 134 |
| Oblique | 0.5 mm | 8 / 45 |
| Oblique | 1 mm and more | 0 |
| Straight on | 0.05 mm | 0 |

Depth precision is not involved: 0.2 mm is about 14 depth steps there.

## Why not a plain depth test

Testing the centre line against a scene depth texture still needs a tolerance:
an edge lies exactly on its own faces and pixel centres are never exactly on
it. A tolerance from surface slope (about one pixel of depth) is larger than
the 0.2 mm wall, so the leak returns; classic slope-scaled polygon offset fails
the same way. What separates a visible edge from a hidden one is which surface
covers it, not how far away that surface is.

## Rule (as built)

Every frame that draws lines (strokes, or section contours when the view has
clip planes) renders the visible-surface buffer: each pixel's part (pick id),
face and distance, opaque surfaces and section caps. Ambient occlusion reads
the same buffer. Lines have no depth test; the line shader decides each point
on the edge once, from the buffer, and every fragment of the ribbon carries
that point (centroid-interpolated, so a multisampled border pixel cannot
extrapolate past the edge's end). A line is drawn whole or not at all.

- background: visible;
- the line's own part, at the point's pixel: the point lies on that surface up
  to the pixel centre's offset, so it is hidden when it lies deeper (along its
  view ray) than the surface's depth change over one pixel, measured from the
  neighbouring pixels of that part (the larger difference on each axis, so it
  holds across a crease). This hides a part's back edges and the inner edges of
  its holes at any viewing angle; a tolerance from the pixel footprint does
  not, since at grazing angles a pixel spans a long stretch of surface;
- other parts, at the four pixel centres around the point: each surface's
  tangent plane (rebuilt from neighbouring positions, oriented to the camera)
  is carried to the exact point, and the point is hidden when any lies in front
  by more than float noise (0.5 % of a pixel footprint). Depth comparison would
  need a tolerance larger than a thin wall over a hidden edge. Four pixels,
  because two surfaces can cross inside one (a sheet just in front of the seam
  where two parts meet). A touching part passes through the point and leaves
  it visible.

Section contours lie on their own caps and follow the same rule; edges clipped
at a section plane are cut back by the ribbon footprint plus a hundredth of a
pixel's world size (for edges parallel to the cut).

Limits, kept on purpose: a part's own edge under its own wall thinner than
about a pixel can show (tighter own-part tests break silhouettes on grazing
and curved faces); near another part's silhouette a hidden line can end up to
a pixel early.

Removed with the depth test: support strips, the tie-break bias, face
sidedness, contour expansion within the cutting plane, the cap depth ramp and
a separate contour pipeline.

Found on the way: section caps were missing from the pick/visibility pass
beside touching parts. nkgpu passed NKGPU_COLORMASK_NONE to sokol as 0, which
sokol reads as "all channels", and its pipeline-wide mask covered only the
first target, so stencil-only cap steps overwrote the subelement and position
targets (also a picking bug). Fixed in NativeKit (color_mask_smoke) and pinned
by section_caps' touching-facets test.

## Steps

| Step | What | Check |
|---|---|---|
| SV0 | (done) `stroke_visibility_regression`: an edge 0.2 mm under another part's oblique wall at the editor's projection, 1x and 4x samples; a block's contact edges and outline stay drawn, its own back edge hidden. `stroke_outline_regression`: a part's own outline stays whole at slopes 1/7 to 15. | The depth test alone leaks 91 / 132 pixels; with the buffer 0. |
| SV1 | (done) No new pass: the studio AO prepass is the buffer (part id, world position). | Pick and AO tests unchanged. |
| SV2 | (done, smaller) Stroke vertices read the instance's pick colour; no face ids. | Stroke tests. |
| SV3 | (done) With the buffer, the stroke shader decides each edge point from it and the depth test is off for strokes (own part: depth along the view ray within one pixel's depth change; other parts: tangent plane at the exact point); support strips are skipped. | All SceneKit tests pass; a grazing slab's silhouette and fold carry the same line per row (2.64 / 2.59). |
| SV4 | (done) The hobber bellows replay shows no line across the skins; corners and band lines unchanged. Prepass cost: none added (it already ran for AO). | `frame.png` crops. |
| SV5 | Web build: the buffer is RGBA8 ids + an R32F distance (the web host enables EXT_color_buffer_float via enableExtensionsByDefault), nearest sampling of float textures and centroid varyings, all WebGL2; the GLSL ES 3.0 shaders compile in the generator. Still to run: `app/web/test.sh`. | Web tour. |

## Visibility by face identity (2026-11-13: V0-V2 done)

The rule as built decides visibility with depth and plane geometry under three tolerance systems: the own part's depth
slope plus a constant in NDC units, another part's tangent plane from one-sided differences, and (2026-11-13) a reach
bound in view depth. Each fixed one case and each fails elsewhere: a part one pixel wide hides nothing (no plane), a
single-body part's own thin wall still leaks, and near a silhouette away from the view centre the plane's normal is
oriented by depth along the view axis rather than the pixel's ray, flips, and lets edges far behind through (the
hobber's BiSS master behind the work table, 2026-11-13; the reach bound only masks it beyond its range).

The buffer already holds a face id per pixel beside the part id, and each edge segment knows its two B-rep faces. The
rule: an edge point is visible when one of the 2x2 pixels around it shows the same part and one of the edge's two faces.
Background, silhouettes, holes, thin walls and other parts all follow from which face covers the point; the error is
at most one pixel at any zoom and nothing depends on depth. This is the item-buffer hidden-line method. Transparent
parts are not in the buffer and keep a depth test against opaque depth. Deletes `surface_step`, `depth_slope`,
`hidden_by_other_part`, the reach bound and every tolerance.

| Step | What | Check |
|---|---|---|
| V0 | (done) A cylinder 0.3 m away, radius 0.1 m, its nearer silhouette 18 degrees off axis, edges 0.55 m behind: the plane rule alone leaked 2750 pixels. (A thin 3 cm cylinder did not reproduce it: the leak needs a wide band of the surface seen nearly edge-on.) | `stroke_visibility_regression`. |
| V1 | (done) The buffer's id was each triangle's number (picking maps it to a subelement on the CPU); the visible-surface prepass now writes the subelement itself, the pick pass still the triangle. Segments carry their two faces (`nkscene_stroke_segment.faces`) from `MeshFeatureEdges.sizes`. | Scene and GPU tests. |
| V2 | (done) The rule, chosen by whether a segment has faces; the stroke regressions run under both. Two additions the review missed: the distance check on the same face (a cylinder's side face shows in front of its own bottom circle's back half), and outlines (a neighbour showing nothing or the frame's edge leaves the point visible: a slab's side seen at 4 degrees is under a pixel wide, and its outline otherwise came and went row by row). Mandrel view: the dashes and the stray dot are gone; elsewhere one doubled outline at the top right thins to one line (unverified which is right until L0's ray-cast). | All SceneKit tests; replay of `hobber-mandrel-outline.json`. |
| V3 | The rule's limits: a thin plate edge-on over a sub-pixel camera sweep, a part's own thin wall, a one-pixel occluder, a transparent enclosure. | New GPU cases. |
| V4 | Delete the depth and plane code; measure the stroke pass. | GPU time on the far view before and after. |

**Open: lines along a nearer part's outline (2026-11-13).** Zoomed out on the door header
(`app/tests/depth-precision/hobber-header-cover.json`), the frame extrusion's edges run parallel about a pixel above
the header's top outline and peek out at each step of the outline's staircase in the one-sample visible-surface
buffer: a regular sawtooth. The edges really are visible there; the steps come from the buffer, so no rule over
those four samples removes them. Tried and dropped: weighting the four samples (smooths the cover, keeps the steps,
since the outline itself is stepped), hiding any point next to a nearer part (breaks contact edges, a block's bottom
edge on a plate), and counting only nearer parts (breaks thin walls or contact edges, depending on the tolerance's
direction). Options: render the prepass at twice the resolution and sample it per sub-pixel (steps halve; four times
the prepass fill), or let a nearer part's outline stand for any line within a pixel of it along its length (the
density layer's job, L2).

**Second review (2026-11-13), fixed in 393bb7b78:** transparent and masked parts' edges take depth again (they are
not in the buffer; the door glass vanished over the machine); the buffer holds subelement + 1, so face 0 means no face;
a face one pixel wide matches without a depth change; the regressions carry real per-side faces. Still open from it:
the background shortcut leaks up to a pixel where a hidden edge crosses an outline against background (tighten to
"background and every other sample is the own part", or let coverage replace it); `reach` is a first difference and
under-estimates at a curved face's last pixel before its silhouette.

Next, in order: L0 (ray-cast oracle for false-visible and false-hidden pixels, ink ripple along an edge and under
camera jitter, on every recorded view); facing (each segment's two face normals: a back-facing face never matches,
and segments whose faces both face away are dropped in the vertex shader, about half the ribbon fill); visibility as
coverage over a soft 4x4 window, tried on `hobber-header-cover.json` (pass: ripple along the frame edge under 20%, the
grazing slab's outline keeps its weight per row); V3 cases; section contours by cap identity, then V4.

**Slivers and the frame's border (2026-12-22):** a face one pixel wide *across* the edge says nothing about depth: its only
neighbours lie along the edge, where the distance hardly changes. An edge point a little deeper than such a sliver failed the
distance test and the edge drew as dashes (the far edge of a wall's top over the floor, in the ArchKit house); an edge under
another part's border drew as ticks wherever a pixel centre landed on what that part left of the face (a panel in a rail's
groove, `enclosure-far.json`). Now a sliver's match alone shows the point, unless another part in front is beside it. This is
the case above where hiding any point next to a nearer part broke contact edges: with a wider face it still shows. The
frame's border used to count as uncovered and drew hidden lines along the view's sides; the nearest inner pixels now stand
for the missing ones. `stroke_visibility_regression` has all three cases. Counting the part's own nearer faces as cover was
tried and dropped: it broke outlines and brought back the dots along gear racks. Short dashes remain on the enclosure's top
frame.

**One distance per pixel (2026-12-22):** the buffer held a world position per pixel (RGBA32F), but visibility only compares
distances along the view direction. It now holds that distance (R32F) in the image picking already had, so the separate image
and pipelines are gone; ambient occlusion and the depth rule for transparent parts work the position out from the pixel and
the distance (`SurfaceSpace`). The distance is in world units, not device depth, so a very small near plane costs no
precision. In a parallel view clip-space w is constant, so the old test could tell no distances apart and drew edges hidden
under another part's border; the regression now runs in both views. GPU time for the house in a 3D view of about 800x820,
buffer and strokes together: 0.67 ms before, 0.58 ms after. Picking reads the same distance: a point worked out from device
depth drifted off its surface when the camera was far away for its near plane.

**Twice the resolution, measured and not taken:** with four samples of the buffer per pixel the dashes left on the
enclosure's top frame go away, and so does the need for the sliver rule. It cost about 0.4 ms more in that small view.
A 2880x1800 view has eight times its pixels: by estimate 2 to 3 ms more, and about 330 MB for the buffer.
