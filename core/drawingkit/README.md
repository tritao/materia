# DrawingKit

DrawingKit composes projected geometry on physical pages. The Haxeon package has no CAD, UI, BIM or native runtime dependency. A viewport maps model millimetres (Y up) to paper millimetres (Y down) at a fixed 1:N scale. The desktop and SVG renderer consume the same marks. Both the viewport position and its reported size include annotation space.

## Paper tables

`Table.layout(title, headings, rows, footer, maxHeight)` returns one or more blocks of paper content. All cell values are display strings supplied by the caller. Omitting the footer and height is supported. A height limit splits rows across fragments with consistent column widths and repeated headings. Only the last fragment includes the footer. The caller decides where to place each fragment.

Use `Viewport.paper(id, x, y, content)` to position a fragment in millimetres. It participates in picking, snapping, placement and export checks just like a drawing. A paper viewport uses its own title, with no model scale caption.

## Drawing infrastructure audit

| Existing code | Ownership |
| --- | --- |
| [ProjectKit DrawingProjection](../projectkit/drawing/src/DrawingProjection.hx) | Projects mechanical parts and computes hidden lines, section cuts/hatches and thread callouts in model millimetres. |
| [ProjectKit DrawingSvgExporter](../projectkit/drawing/src/DrawingSvgExporter.hx) | Emits `drawingkit.Sheet` viewports/marks (with title blocks and optional BOM `Table`) and delegates SVG/PDF/DXF export to `drawingkit.SheetSvg`, `drawingkit.SheetPdf`, and `drawingkit.SheetDxf`. |
| [BIMKit Orthographic](../../aec/bimkit/core/src/Orthographic.hx) | Resolves axis-aligned building cuts and elevations in model coordinates. |
| [ArchKit PlanDrawing](../../aec/archkit/src/PlanDrawing.hx) and [Sheets](../../aec/archkit/src/Sheets.hx) | Resolve building IDs, floor geometry, symbols, annotations and HXON transactions. The existing Preview SVG remains an overview. |
| [Materia drawing tools](../../app/src/drawing) | Own screen coordinates, navigation, text caches and snapping. These never change the print scale. |
| DrawingKit | Owns paper sizes (A0–A5 and custom dimensions), placement, fixed scale, title blocks, mark styling metadata, overlap and margin checks, SVG output (`SheetSvg.render` / `SheetSvg.write`), PDF/A-2b output (`SheetPdf.render` / `SheetPdf.write`), and R12 ASCII DXF output (`SheetDxf.render` / `SheetDxf.write`). |

Mechanical `DrawingProjection` views now compose natively onto `drawingkit.Sheet` without importing ArchKit, reusing the shared `Viewport`, `Mark`, `TitleBlock`, `Table`, `SheetSvg`, `SheetPdf`, and `SheetDxf` pipeline. Manufacturing stock layout and CAM nesting are separate concerns.

## Export the Riverside example

Run from the repository root with Haxeon installed.

```sh
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$PWD/aec/archkit/examples/house.hxon" "$PWD/A101.svg" f10
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$PWD/aec/archkit/examples/house.hxon" "$PWD/A201.svg" f20
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$PWD/aec/archkit/examples/house.hxon" "$PWD/A101.pdf" f10
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$PWD/aec/archkit/examples/house.hxon" "$PWD/Riverside.pdf"
```

For separate one-page PDFs in a ZIP, pass an output path ending in `.zip` to the Archkit example. Supply sheet IDs to limit the export, for example `house.hxon Drawings.zip f10 f20`. Omit IDs for all sheets. The archive follows document order. Layout errors on selected sheets prevent the entire export.

`SheetPdf` writes vector PDF/A-2b documents and ZIP bundles directly in pure Haxe (host, `wasm32`, and `wasm-gc`) with no external subprocess or Python dependency. The destination is replaced atomically once all pages succeed. Use actual size (100%) when printing. The 10,300 mm overall dimension on A101 measures 206 mm at 1:50 and 103 mm at 1:100. Export rejects overlapping or out-of-bounds viewports. It never shrinks the drawings to fit.

PDF files follow PDF/A-2b, the archive format that public bodies ask for. They embed Liberation Sans (CIDFontType2 / Identity-H with `/ToUnicode`) and an sRGB ICC `OutputIntent`, so every page looks identical on every machine.

Pass a `TitleBlock` to `Sheet` to add up to three lines on each side of the title block, such as the applicant, place, author and date.
