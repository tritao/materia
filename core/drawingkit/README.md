# DrawingKit

DrawingKit composes projected geometry on physical pages. The Haxeon package has no CAD, UI, BIM or native runtime dependency. A viewport maps model millimetres (Y up) to paper millimetres (Y down) at a fixed 1:N scale. The desktop and SVG renderer consume the same marks. Both the viewport position and its reported size include annotation space.

## Paper tables

`Table.layout(title, headings, rows, footer, maxHeight)` returns one or more blocks of paper content. All cell values are display strings supplied by the caller. Omitting the footer and height is supported. A height limit splits rows across fragments with consistent column widths and repeated headings. Only the last fragment includes the footer. The caller decides where to place each fragment.

Use `Viewport.paper(id, x, y, content)` to position a fragment in millimetres. It participates in picking, snapping, placement and export checks just like a drawing. A paper viewport uses its own title, with no model scale caption.

## Drawing infrastructure audit

| Existing code | Ownership |
| --- | --- |
| [ProjectKit DrawingProjection](../projectkit/src/materia/drawing/DrawingProjection.hx) | Projects mechanical parts and computes hidden lines, section cuts/hatches and thread callouts in model millimetres. |
| [ProjectKit DrawingSvgExporter](../projectkit/src/materia/drawing/DrawingSvgExporter.hx) | Emits `drawingkit.Sheet` viewports/marks (with title blocks and optional BOM `Table`) and delegates SVG/PDF/DXF export to `drawingkit.SheetSvg`, `drawingkit.SheetPdf`, and `drawingkit.SheetDxf`. |
| [BIMKit Orthographic](../bimkit/core/src/Orthographic.hx) | Resolves axis-aligned building cuts and elevations in model coordinates. |
| [ArchKit PlanDrawing](../archkit/src/PlanDrawing.hx) and [Sheets](../archkit/src/Sheets.hx) | Resolve building IDs, floor geometry, symbols, annotations and HXON transactions. The existing Preview SVG remains an overview. |
| [Materia drawing tools](../app/src/drawing) | Own screen coordinates, navigation, text caches and snapping. These never change the print scale. |
| DrawingKit | Owns paper sizes (A0–A5 and custom dimensions), placement, fixed scale, title blocks, mark styling metadata, overlap and margin checks, SVG output (`SheetSvg.render` / `SheetSvg.write`), PDF/A-2b output (`SheetPdf.render` / `SheetPdf.write`), and R12 ASCII DXF output (`SheetDxf.render` / `SheetDxf.write`). |

Mechanical `DrawingProjection` views now compose natively onto `drawingkit.Sheet` without importing ArchKit, reusing the shared `Viewport`, `Mark`, `TitleBlock`, `Table`, `SheetSvg`, `SheetPdf`, and `SheetDxf` pipeline. Manufacturing stock layout and CAM nesting are separate concerns.

## Export the Riverside example

Run from the repository root with Haxeon and, for PDF only, uv installed.

```sh
haxeon/scripts/haxeon run --project archkit/examples -- "$PWD/archkit/examples/house.hxon" "$PWD/A101.svg" f10
haxeon/scripts/haxeon run --project archkit/examples -- "$PWD/archkit/examples/house.hxon" "$PWD/A201.svg" f20
haxeon/scripts/haxeon run --project archkit/examples -- "$PWD/archkit/examples/house.hxon" "$PWD/A101.pdf" f10
haxeon/scripts/haxeon run --project archkit/examples -- "$PWD/archkit/examples/house.hxon" "$PWD/Riverside.pdf"
```

For separate one-page PDFs in a ZIP, pass an output path ending in `.zip` to the Archkit example. Supply sheet IDs to limit the export, for example `house.hxon Drawings.zip f10 f20`. Omit IDs for all sheets. The archive follows document order. Layout errors on selected sheets prevent the entire export.

The optional host adapter embeds the ReportLab script and uses uv to render trusted DrawingKit SVGs in a private temporary directory. The destination is replaced atomically once all pages succeed. To combine existing SVG files directly, use `uv run drawingkit/tools/print_sheets.py Riverside.pdf A101.svg A201.svg`. Use actual size (100%) when printing. The 10,300 mm overall dimension on A101 measures 206 mm at 1:50 and 103 mm at 1:100. Export rejects overlapping or out-of-bounds viewports. It never shrinks the drawings to fit.

PDF files follow PDF/A-2b, the archive format that public bodies ask for. They use the embedded Liberation Sans font, so a page looks the same on every machine. When running the script directly, give a TrueType file with `--font`.

Pass a `TitleBlock` to `Sheet` to add up to three lines on each side of the title block, such as the applicant, place, author and date.
