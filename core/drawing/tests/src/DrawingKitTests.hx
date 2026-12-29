package materia.drawing.tests;

import materia.drawing.Sheet;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet.ViewportTransform;
import materia.drawing.SheetAnnotations;
import materia.drawing.SheetAnnotations.AssocDimSpec;
import materia.drawing.SheetAnnotations.AutoBalloonAnchor;
import materia.drawing.SheetAnnotations.BalloonSpec;
import materia.drawing.SheetAnnotations.DatumSpec;
import materia.drawing.SheetAnnotations.DetailCalloutSpec;
import materia.drawing.SheetAnnotations.DiameterDimSpec;
import materia.drawing.SheetAnnotations.GdtSpec;
import materia.drawing.SheetAnnotations.LinearDimSpec;
import materia.drawing.SheetAnnotations.SectionCutSpec;
import materia.drawing.SheetAnnotations.SurfaceFinishSpec;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSnap;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.DxfReader;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

function approx(a:Float, b:Float, eps:Float = 1e-3):Bool return Math.abs(a - b) <= eps;

@:test function viewportTransformMatchesStandardProjection():Void {
  final sheet = Sheet("S1", "Test", "Plan", "A101", "A3", false);
  final vp = Viewport("plan", "Ground Floor", 20, 20, 50, {left: 1000, bottom: -500, right: 6000, top: 3500});
  sheet.views.push(vp);

  Expect.that(sheet.viewportById("plan") == vp);
  Expect.that(sheet.viewportById("missing") == null);

  final tr = vp.transform;
  Expect.that(tr != null);
  if (tr != null) {
    Expect.that(approx(tr.scaleFactor, 0.02));
    Expect.that(approx(tr.localX(2500.0), vp.px(2500.0)));
    Expect.that(approx(tr.localY(1200.0), vp.py(1200.0)));
    Expect.that(approx(tr.modelX(tr.localX(2500.0)), 2500.0));
    Expect.that(approx(tr.modelY(tr.localY(1200.0)), 1200.0));
  }

  final paper = vp.modelToPaper(3000.0, 1500.0);
  Expect.that(paper != null);
  if (paper != null) {
    Expect.that(approx(paper.x, vp.x + vp.px(3000.0)));
    Expect.that(approx(paper.y, vp.y + vp.py(1500.0)));
    final back = vp.paperToModel(paper.x, paper.y);
    Expect.that(back != null);
    if (back != null) {
      Expect.that(approx(back.x, 3000.0));
      Expect.that(approx(back.y, 1500.0));
    }
  }

  // Paper viewport without transform returns null; with transform maps accurately.
  final noTr = Viewport.paper("notes", 180, 20, PaperContent(50, 30, []));
  Expect.that(noTr.transform == null);
  Expect.that(noTr.modelToPaper(0, 0) == null);
  Expect.that(noTr.paperToModel(180, 20) == null);

  final customTr = ViewportTransform(0.5, -20.0, 40.0, 10.0, 8.0);
  final mech = Viewport.paper("front", 200, 20, PaperContent(80, 60, []), customTr);
  final mp = mech.modelToPaper(0.0, 20.0);
  Expect.that(mp != null);
  if (mp != null) {
    Expect.that(approx(mp.x, 200.0 + 10.0 + 20.0 * 0.5));
    Expect.that(approx(mp.y, 20.0 + 8.0 + 20.0 * 0.5));
    final mb = mech.paperToModel(mp.x, mp.y);
    Expect.that(mb != null);
    if (mb != null) {
      Expect.that(approx(mb.x, 0.0));
      Expect.that(approx(mb.y, 20.0));
    }
  }
}

@:test function circleAndArcRenderConsistentlyAcrossSvgDxfAndPdf():Void {
  final sheet = Sheet("C1", "Drafting", "Circles and Arcs", "M101", "A4", false);
  // Circle on center layer
  sheet.addMark(Circle(60.0, 50.0, 12.0, Sheet.accent, 0.25),
    MarkStyle(dashArray: "4.0 1.0 0.8 1.0", styleName: "center"));
  // Positive 90 deg arc in paper space (0 deg +X to 90 deg +Y down -> DXF 270 deg CCW to 0 deg)
  sheet.addMark(Arc(110.0, 50.0, 15.0, 0.0, 90.0, Sheet.dark, 0.3), MarkStyle(styleName: "visible"));
  // Negative 90 deg arc in paper space (0 deg +X to -90 deg -Y up -> DXF 0 deg CCW to 90 deg)
  sheet.addMark(Arc(160.0, 50.0, 15.0, 0.0, -90.0, Sheet.dark, 0.3), MarkStyle(styleName: "hidden"));
  // Large arc (> 180 deg)
  sheet.addMark(Arc(60.0, 100.0, 10.0, 30.0, 240.0, Sheet.dark, 0.25));
  // Full 360 deg arc rendered cleanly as circle in SVG and DXF
  sheet.addMark(Arc(110.0, 100.0, 8.0, 0.0, 360.0, Sheet.dark, 0.25));
  // Filled + stroked circle (e.g. round roof penetration) and fill-only dot (stroke=0)
  sheet.addMark(Circle(155.0, 100.0, 5.0, Sheet.dark, 0.25),
    MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  sheet.addMark(Circle(175.0, 100.0, 0.8, Sheet.accent, 0.0),
    MarkStyle(styleName: "note-dot", fill: Sheet.accent));

  final svg = SheetSvg.render(sheet).unwrap();
  Expect.that(svg.contains('<circle cx="60" cy="50" r="12" fill="none" stroke="${Sheet.accent}" stroke-width="0.25"'));
  Expect.that(svg.contains('stroke-dasharray="4.0 1.0 0.8 1.0"'));
  Expect.that(svg.contains('data-style="center"'));
  // Positive 90° arc: start (125, 50) -> end (110, 65), largeArc=0, sweepFlag=1
  Expect.that(svg.contains('A 15 15 0 0 1 '));
  // Negative 90° arc: largeArc=0, sweepFlag=0
  Expect.that(svg.contains('A 15 15 0 0 0 '));
  // Large 240° arc: largeArc=1, sweepFlag=1
  Expect.that(svg.contains('A 10 10 0 1 1 '));
  // Full 360° arc degrades to <circle>
  Expect.that(svg.contains('<circle cx="110" cy="100" r="8" fill="none"'));
  // Filled + stroked circle and fill-only circle render native SVG <circle> with fill
  Expect.that(svg.contains('<circle cx="155" cy="100" r="5" fill="#c89262" stroke="${Sheet.dark}" stroke-width="0.25"'));
  Expect.that(svg.contains('<circle cx="175" cy="100" r="0.8" fill="${Sheet.accent}" stroke="none" stroke-width="0"'));

  final dxf = SheetDxf.render(sheet).unwrap();
  Expect.that(dxf.contains("0\nCIRCLE\n8\nCENTER\n10\n60\n20\n160\n30\n0\n40\n12\n"));
  // Positive 90° paper arc (0 -> 90 paper) => DXF CCW 270 -> 0
  Expect.that(dxf.contains("0\nARC\n8\nVISIBLE\n10\n110\n20\n160\n30\n0\n40\n15\n50\n270\n51\n0\n"));
  // Negative 90° paper arc (0 -> -90 paper) => DXF CCW 0 -> 90
  Expect.that(dxf.contains("0\nARC\n8\nHIDDEN\n10\n160\n20\n160\n30\n0\n40\n15\n50\n0\n51\n90\n"));
  // Full 360° arc => CIRCLE
  Expect.that(dxf.contains("0\nCIRCLE\n8\nVISIBLE\n10\n110\n20\n110\n30\n0\n40\n8\n"));
  // Filled circles emit native R12 CIRCLE entities on expected layers
  Expect.that(dxf.contains("0\nCIRCLE\n8\nVISIBLE\n10\n155\n20\n110\n30\n0\n40\n5\n"));
  Expect.that(dxf.contains("0\nCIRCLE\n8\nDIMENSION\n10\n175\n20\n110\n30\n0\n40\n0.8\n"));

  final pdfBytes = SheetPdf.render([sheet], "CirclesAndArcs").unwrap();
  final header = pdfBytes.length >= 7 ? pdfBytes.sub(0, 7).toString() : "";
  Expect.that(pdfBytes.length > 1000 && header == "%PDF-1.");
}

function bytesContainAscii(haystack:Bytes, needle:String):Bool {
  final n = Bytes.ofString(needle);
  if (n.length == 0) return true;
  if (n.length > haystack.length) return false;
  final limit = haystack.length - n.length + 1;
  final first = n.get(0);
  for (i in 0...limit) {
    if (haystack.get(i) != first) continue;
    var ok = true;
    for (j in 1...n.length) {
      if (haystack.get(i + j) != n.get(j)) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

@:test function sheetPdfRendersPureHaxePdfA2bAcrossAllMarksUnicodeAndTargets():Void {
  final a3 = Sheet("P1", "Casa Pátio", "Planta T2 · 84.5 m²", "A101", "A3", false);
  final a4 = Sheet("P2", "Casa Pátio", "Corte A–A · ∅12 · 90°", "A201", "A4", true);

  // Exercise all 7 Mark variants + styles + Unicode symbols.
  a3.addMark(Line(20.0, 25.0, 120.0, 25.0, Sheet.dark, 0.35),
    MarkStyle(dashArray: "4.0 1.5", lineCap: "round", styleName: "center"));
  a3.addMark(Box(20.0, 35.0, 45.0, 22.0, "#dbe4eb", 0.25), MarkStyle(dashArray: "2.0 1.0"));
  a3.addMark(Polygon([{x: 80.0, y: 35.0}, {x: 115.0, y: 35.0}, {x: 97.5, y: 58.0}], "#f2e5d5", 0.3));
  a3.addMark(Circle(42.0, 82.0, 10.0, Sheet.accent, 0.25));
  a3.addMark(Circle(72.0, 82.0, 6.0, Sheet.dark, 0.2), MarkStyle(fill: "#c89262"));
  a3.addMark(Circle(92.0, 82.0, 1.5, Sheet.accent, 0.0), MarkStyle(fill: Sheet.accent));
  a3.addMark(Arc(120.0, 82.0, 12.0, 0.0, 90.0, Sheet.dark, 0.25));
  a3.addMark(Arc(150.0, 82.0, 12.0, 30.0, 240.0, Sheet.accent, 0.25));
  a3.addMark(Label(30.0, 110.0, "Casa Pátio T2 · 84.5 m² · ∅12 · 90° · ⌖", 3.2, Sheet.dark),
    MarkStyle(textAnchor: "start"));
  a3.addMark(Label(180.0, 110.0, "ALINHADO À DIREITA", 3.0, Sheet.accent),
    MarkStyle(textAnchor: "end"));
  a3.addMark(VerticalLabel(18.0, 140.0, "EIXO VERTICAL 90°", 2.8, Sheet.dark));

  // Reject empty or invalid sheets cleanly.
  Expect.that(SheetPdf.render([]).isErr());
  Expect.that(SheetPdf.write([a3], "wrong.txt").isErr());
  Expect.that(SheetPdf.write([a3], "mismatch.zip", ["one", "two"]).isErr());

  final pdf = SheetPdf.render([a3, a4], "Casa Pátio T2").unwrap();
  // Binary PDF 1.7 header + binary comment bytes >= 0x80.
  Expect.equal(pdf.sub(0, 8).toString(), "%PDF-1.7");
  Expect.that(pdf.get(9) == "%".code && pdf.get(10) >= 0x80 && pdf.get(11) >= 0x80);

  // PDF/A-2b structural markers, embedded CIDFontType2, ToUnicode, and exact MediaBox points.
  Expect.that(bytesContainAscii(pdf, "/Type /OutputIntent"));
  Expect.that(bytesContainAscii(pdf, "/S /GTS_PDFA1"));
  Expect.that(bytesContainAscii(pdf, "<pdfaid:part>2</pdfaid:part>"));
  Expect.that(bytesContainAscii(pdf, "<pdfaid:conformance>B</pdfaid:conformance>"));
  Expect.that(bytesContainAscii(pdf, "<xmp:CreatorTool>Materia</xmp:CreatorTool>"));
  Expect.that(bytesContainAscii(pdf, "/Subtype /Type0"));
  Expect.that(bytesContainAscii(pdf, "/Subtype /CIDFontType2"));
  Expect.that(bytesContainAscii(pdf, "/Encoding /Identity-H"));
  Expect.that(bytesContainAscii(pdf, "/CIDToGIDMap /Identity"));
  Expect.that(bytesContainAscii(pdf, "/ToUnicode "));
  Expect.that(bytesContainAscii(pdf, "/FontFile2 "));
  Expect.that(bytesContainAscii(pdf, "/Length1 410820"));
  Expect.that(bytesContainAscii(pdf, "/Count 2"));
  // A3 landscape: 420 x 297 mm => 1190.5512 x 841.8898 pt
  Expect.that(bytesContainAscii(pdf, "/MediaBox [ 0 0 1190.5512 841.8898 ]"));
  // A4 portrait: 210 x 297 mm => 595.2756 x 841.8898 pt
  Expect.that(bytesContainAscii(pdf, "/MediaBox [ 0 0 595.2756 841.8898 ]"));
  Expect.that(bytesContainAscii(pdf, "xref\n"));
  Expect.that(bytesContainAscii(pdf, "%%EOF\n"));
}

@:test function sheetPdfWritesValidZipWithSanitizedUniqueNames():Void {
  final s1 = Sheet("Z1", "Casa Pátio", "Planta", "A101", "A4", false);
  final s2 = Sheet("Z2", "Casa Pátio", "Corte", "A201", "A4", false);
  final s3 = Sheet("Z3", "Casa Pátio", "Alçado", "A301", "A4", false);

  final dir = TempDir.create("drawingkit-zip-").unwrap();
  defer dir.dispose();

  // Single multi-page PDF write.
  final pdfPath = dir.path.join("bundle.pdf").toString();
  SheetPdf.write([s1, s2], pdfPath).unwrap();
  final pdfBytes = Files.read(pdfPath).unwrap();
  Expect.equal(pdfBytes.sub(0, 8).toString(), "%PDF-1.7");

  // Batch ZIP write with reserved name, duplicate case-insensitive name, and forbidden characters.
  final zipPath = dir.path.join("sheets.zip").toString();
  SheetPdf.write([s1, s2, s3], zipPath, ["CON", "Casa: Pátio/T2", "casa- pátio-t2"]).unwrap();
  final zipBytes = Files.read(zipPath).unwrap();

  // PKZIP local file header magic ("PK\x03\x04") and EOCD signature ("PK\x05\x06").
  Expect.that(zipBytes.length > 2000);
  Expect.equal(zipBytes.get(0), 0x50);
  Expect.equal(zipBytes.get(1), 0x4B);
  Expect.equal(zipBytes.get(2), 0x03);
  Expect.equal(zipBytes.get(3), 0x04);
  Expect.that(bytesContainAscii(zipBytes, "_CON.pdf"));
  Expect.that(bytesContainAscii(zipBytes, "Casa- Pátio-T2.pdf"));
  Expect.that(bytesContainAscii(zipBytes, "casa- pátio-t2 (2).pdf"));
  // Check EOCD sits at the final 22 bytes with entry count == 3.
  final eocd = zipBytes.length - 22;
  Expect.equal(zipBytes.getInt32(eocd), 0x06054B50);
  Expect.equal(zipBytes.getUInt16(eocd + 8), 3);
  Expect.equal(zipBytes.getUInt16(eocd + 10), 3);
}

@:test function sheetSnapExtractsGeometrySkipsAnnotationsAndDetectsCircles():Void {
  final sheet = Sheet("S2", "Snap", "Test", "M102", "A3", false);
  // 1:1 viewport in model mm: origin (10, 10) corresponds to model (0, 100)
  final tr = ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
  final vp = Viewport.paper("Front", 20.0, 20.0, PaperContent(120.0, 120.0, []), tr);

  // Straight visible line (model (0,0) -> (40,0))
  vp.addMark(Line(tr.localX(0.0), tr.localY(0.0), tr.localX(40.0), tr.localY(0.0), Sheet.dark, 0.25),
    MarkStyle(styleName: "visible"));
  // Architectural Box (model (50, 20) to (80, 50))
  vp.addMark(Box(tr.localX(50.0), tr.localY(50.0), 30.0, 30.0, "#ffffff", 0.2));
  // Native Circle (model center (20, 60), radius 8)
  vp.addMark(Circle(tr.localX(20.0), tr.localY(60.0), 8.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
  // Native Arc (model center (60, 75), radius 10, 0..90 paper deg)
  vp.addMark(Arc(tr.localX(60.0), tr.localY(75.0), 10.0, 0.0, 90.0, Sheet.dark, 0.25));
  // Tessellated HLR bore at model (85, 80), radius 6 (24 segments)
  final segCount = 24;
  for (i in 0...segCount) {
    final a0 = (i / segCount) * Math.PI * 2.0;
    final a1 = ((i + 1) / segCount) * Math.PI * 2.0;
    final x0 = 85.0 + Math.cos(a0) * 6.0;
    final y0 = 80.0 + Math.sin(a0) * 6.0;
    final x1 = 85.0 + Math.cos(a1) * 6.0;
    final y1 = 80.0 + Math.sin(a1) * 6.0;
    vp.addMark(Line(tr.localX(x0), tr.localY(y0), tr.localX(x1), tr.localY(y1), Sheet.dark, 0.25),
      MarkStyle(styleName: "visible"));
  }
  // Skipped marks: hidden line, dimension line, caption rule, decorative markers & door swings
  vp.addMark(Line(tr.localX(5.0), tr.localY(5.0), tr.localX(15.0), tr.localY(5.0), Sheet.dark, 0.16),
    MarkStyle(styleName: "hidden"));
  vp.addMark(Line(tr.localX(1.0), tr.localY(95.0), tr.localX(10.0), tr.localY(95.0), Sheet.accent, 0.2),
    MarkStyle(styleName: "dimension"));
  vp.addMark(Line(0.0, vp.height - 10.0, vp.width, vp.height - 10.0, Sheet.accent, 0.35));
  vp.addMark(Arc(tr.localX(10.0), tr.localY(25.0), 8.0, 0.0, 90.0, Sheet.dark, 0.12),
    MarkStyle(styleName: "door-swing"));
  vp.addMark(Circle(tr.localX(30.0), tr.localY(25.0), 2.0, Sheet.dark, 0.22),
    MarkStyle(styleName: "elevation-marker", fill: "#ffffff"));
  vp.addMark(Circle(tr.localX(40.0), tr.localY(25.0), 0.75, Sheet.accent, 0.0),
    MarkStyle(styleName: "note-dot", fill: Sheet.accent));
  vp.addMark(Circle(tr.localX(45.0), tr.localY(25.0), 0.6, Sheet.dark, 0.0),
    MarkStyle(styleName: "dim-dot", fill: Sheet.dark));
  // Kept structural/engineering circles: roof-penetration and thread-minor
  vp.addMark(Circle(tr.localX(25.0), tr.localY(85.0), 4.0, Sheet.dark, 0.25),
    MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  vp.addMark(Arc(tr.localX(42.0), tr.localY(85.0), 5.0, 45.0, 270.0, Sheet.dark, 0.18),
    MarkStyle(styleName: "thread-minor"));

  sheet.views.push(vp);

  final targets = SheetSnap.extract(sheet);
  // Check vertex on visible line
  final pStart = vp.modelToPaper(0.0, 0.0);
  Expect.that(pStart != null);
  if (pStart != null) {
    final snap = SheetSnap.nearest(targets, pStart.x + 0.5, pStart.y - 0.5, 4.0);
    Expect.that(snap != null && snap.kind == "vertex" && approx(snap.modelX, 0.0) && approx(snap.modelY, 0.0));
  }
  // Check midpoint on visible line
  final pMid = vp.modelToPaper(20.0, 0.0);
  if (pMid != null) {
    final snap = SheetSnap.nearest(targets, pMid.x, pMid.y, 4.0);
    Expect.that(snap != null && snap.kind == "midpoint" && approx(snap.modelX, 20.0) && approx(snap.modelY, 0.0));
  }
  // Check Box corner & midpoint
  final boxCorner = vp.modelToPaper(50.0, 50.0);
  if (boxCorner != null) {
    final snap = SheetSnap.nearest(targets, boxCorner.x, boxCorner.y, 3.0);
    Expect.that(snap != null && snap.kind == "vertex" && approx(snap.modelX, 50.0) && approx(snap.modelY, 50.0));
  }
  final boxMid = vp.modelToPaper(65.0, 50.0);
  if (boxMid != null) {
    final snap = SheetSnap.nearest(targets, boxMid.x, boxMid.y, 3.0);
    Expect.that(snap != null && snap.kind == "midpoint" && approx(snap.modelX, 65.0));
  }
  // Check native Circle snap by clicking near its rim (8 mm from center)
  final cPaper = vp.modelToPaper(20.0, 60.0);
  if (cPaper != null) {
    final cSnap = SheetSnap.nearestCircle(targets, cPaper.x + 8.0, cPaper.y, 3.0);
    Expect.that(cSnap != null && cSnap.kind == "circle" && approx(cSnap.radiusModel, 8.0, 0.05));
  }
  // Check tessellated HLR bore circle detection fallback
  final hlrPaper = vp.modelToPaper(85.0, 80.0);
  if (hlrPaper != null) {
    final hlrSnap = SheetSnap.nearestCircle(targets, hlrPaper.x, hlrPaper.y, 3.0);
    Expect.that(hlrSnap != null && hlrSnap.kind == "circle" && approx(hlrSnap.radiusModel, 6.0, 0.1));
  }
  // Verify hidden line endpoint and decorative circles/arcs were skipped
  final hiddenPaper = vp.modelToPaper(5.0, 5.0);
  if (hiddenPaper != null) {
    Expect.that(SheetSnap.nearest(targets, hiddenPaper.x, hiddenPaper.y, 2.0) == null);
  }
  for (pt in [{x: 10.0, y: 25.0}, {x: 30.0, y: 25.0}, {x: 40.0, y: 25.0}, {x: 45.0, y: 25.0}]) {
    final p = vp.modelToPaper(pt.x, pt.y);
    if (p != null) Expect.that(SheetSnap.nearestCircle(targets, p.x, p.y, 1.5) == null);
  }
  // Verify roof-penetration and thread-minor DO snap as exact circles
  final penPaper = vp.modelToPaper(25.0, 85.0);
  if (penPaper != null) {
    final penSnap = SheetSnap.nearestCircle(targets, penPaper.x, penPaper.y, 2.0);
    Expect.that(penSnap != null && approx(penSnap.radiusModel, 4.0, 0.05));
  }
  final threadPaper = vp.modelToPaper(42.0, 85.0);
  if (threadPaper != null) {
    final threadSnap = SheetSnap.nearestCircle(targets, threadPaper.x, threadPaper.y, 2.0);
    Expect.that(threadSnap != null && approx(threadSnap.radiusModel, 5.0, 0.05));
  }
}

@:test function sheetAnnotationsSectionCutsAndDetailViewportsWorkEndToEnd():Void {
  final sheet = Sheet("S3", "Assembly", "Unified Drafting", "M103", "A3", false);
  final tr = ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
  final vp = Viewport.paper("Front", 20.0, 20.0, PaperContent(120.0, 120.0, []), tr);

  // Add part outline, interior hole, filled circle, and intersecting arc
  vp.addMark(Box(tr.localX(0.0), tr.localY(100.0), 100.0, 100.0, "#ffffff", 0.3));
  vp.addMark(Line(tr.localX(0.0), tr.localY(50.0), tr.localX(100.0), tr.localY(50.0), Sheet.dark, 0.25),
    MarkStyle(styleName: "visible"));
  vp.addMark(Circle(tr.localX(50.0), tr.localY(50.0), 6.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
  vp.addMark(Circle(tr.localX(44.0), tr.localY(54.0), 2.0, Sheet.dark, 0.2),
    MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  // Larger circle partially intersecting detail crop around (50, 50) r=15
  vp.addMark(Circle(tr.localX(65.0), tr.localY(50.0), 10.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
  vp.addMark(Arc(tr.localX(50.0), tr.localY(50.0), 12.0, 0.0, 180.0, Sheet.dark, 0.25));
  sheet.views.push(vp);

  // Linear, associative, and diameter dimensions
  SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("ld1", 30.0, 160.0, 80.0, 160.0, 8.0), 0.5);
  Expect.that(SheetAnnotations.appendAssocDim(sheet, AssocDimSpec("ad1", "Front", 0.0, 0.0, 100.0, 0.0, 10.0)));
  Expect.that(!SheetAnnotations.appendAssocDim(sheet, AssocDimSpec("ad2", "Missing", 0.0, 0.0, 10.0, 0.0)));
  Expect.that(SheetAnnotations.appendDiameterDim(sheet, DiameterDimSpec("dd1", "Front", 50.0, 50.0, 6.0, true)));
  Expect.that(SheetAnnotations.appendDiameterDim(sheet, DiameterDimSpec("rd1", "Front", 50.0, 50.0, 12.0, false)));

  // Balloon (native Circle) & GD&T frame
  SheetAnnotations.appendBalloon(sheet, BalloonSpec("b1", "1", 155.0, 40.0, 120.0, 55.0));
  SheetAnnotations.appendGdtFrame(sheet, GdtSpec("g1", "⌖", "∅0.1", "A", "B", 155.0, 60.0, 120.0, 70.0));

  // Horizontal, vertical, and angled ISO 128-40 section cuts
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    SectionCutSpec("A", "Front", 0.0, 50.0, 100.0, 50.0, 0.0, 1.0)));
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    SectionCutSpec("B", "Front", 50.0, 0.0, 50.0, 100.0, 1.0, 0.0)));
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    SectionCutSpec("C", "Front", 10.0, 10.0, 90.0, 90.0, -1.0, 1.0)));

  // Build detail viewport centered on (50, 50) radius 15 mm at 2.0x magnification
  final detailVp = SheetAnnotations.buildDetailViewport(sheet,
    DetailCalloutSpec("Detail D", "D", "Front", 50.0, 50.0, 15.0, 2.0), 4.0, 2.0);
  Expect.that(detailVp != null);
  if (detailVp != null) {
    Expect.that(detailVp.transform != null);
    sheet.views.push(detailVp);

    // Detail viewport has native Circle border, clipped Line, full Circle, and clipped Arc!
    var circleCount = 0;
    var arcCount = 0;
    var lineCount = 0;
    for (m in detailVp.marks) {
      switch m {
        case Circle(_, _, _, _, _): circleCount++;
        case Arc(_, _, _, _, _, _, _): arcCount++;
        case Line(_, _, _, _, _, _): lineCount++;
        default:
      }
    }
    Expect.that(circleCount >= 3); // interior bore + filled roof-penetration circle + native Circle detail frame
    var preservedFill = false;
    for (idx in 0...detailVp.marks.length) {
      if (detailVp.marks[idx].match(Circle(_, _, _, _, _)) && detailVp.markStyles.get(idx)?.fill == "#c89262") {
        preservedFill = true;
      }
    }
    Expect.that(preservedFill);
    Expect.that(arcCount >= 2); // interior arc + clipped intersecting circle arc
    Expect.that(lineCount >= 2); // clipped center line + caption rule

    // Detail viewport participates in SheetSnap with its own ViewportTransform!
    final detailTargets = SheetSnap.extract(sheet, v -> v.id == "Detail D");
    final centerPaper = detailVp.modelToPaper(50.0, 50.0);
    Expect.that(centerPaper != null);
    if (centerPaper != null) {
      final boreSnap = SheetSnap.nearestCircle(detailTargets, centerPaper.x, centerPaper.y, 4.0);
      Expect.that(boreSnap != null && approx(boreSnap.radiusModel, 6.0, 0.1));
    }
  }

  // Segment clipping unit checks
  final inside = SheetAnnotations.clipSegmentToCircle(-5.0, 0.0, 5.0, 0.0, 0.0, 0.0, 10.0);
  Expect.that(inside != null && approx(inside.x1, -5.0) && approx(inside.x2, 5.0));
  final across = SheetAnnotations.clipSegmentToCircle(-20.0, 0.0, 20.0, 0.0, 0.0, 0.0, 10.0);
  Expect.that(across != null && approx(across.x1, -10.0) && approx(across.x2, 10.0));
  Expect.that(SheetAnnotations.clipSegmentToCircle(20.0, 20.0, 30.0, 20.0, 0.0, 0.0, 10.0) == null);

  // Validate full sheet renders cleanly to SVG and R12 DXF with zero layout issues
  Expect.equal(sheet.problem(), "");
  final svg = SheetSvg.render(sheet).unwrap();
  Expect.that(svg.contains("100 mm") && svg.contains("∅12 mm") && svg.contains("R12 mm") && svg.contains("Detail D")
    && svg.contains("<circle ") && svg.contains("<path d=\"M "));
  final dxf = SheetDxf.render(sheet).unwrap();
  Expect.that(dxf.contains("CIRCLE") && dxf.contains("ARC") && dxf.contains("%%C12 mm") && dxf.contains("POS")
    && dxf.contains("EOF"));
}

@:test function sheetDxfRoundTripsThroughDxfReader():Void {
  final sheet = Sheet("RT1", "RoundTrip", "DXF Verification", "D101", "A3", false);
  final h = sheet.height * 1.0; // 297.0 mm
  final tr = ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
  final vp = Viewport.paper("Main", 20.0, 20.0, PaperContent(120.0, 120.0, []), tr);

  // Lines: solid visible, dashed hidden, section-cut, and unstyled custom-dashed fallback.
  vp.addMark(Line(tr.localX(0.0), tr.localY(0.0), tr.localX(60.0), tr.localY(0.0), Sheet.dark, 0.3),
    MarkStyle(styleName: "visible"));
  vp.addMark(Line(tr.localX(0.0), tr.localY(20.0), tr.localX(60.0), tr.localY(20.0), Sheet.dark, 0.18),
    MarkStyle(dashArray: "3 2", styleName: "hidden"));
  vp.addMark(Line(tr.localX(10.0), tr.localY(80.0), tr.localX(90.0), tr.localY(80.0), Sheet.accent, 0.18),
    MarkStyle(dashArray: "3 2", styleName: "section-cut"));
  vp.addMark(Line(tr.localX(10.0), tr.localY(85.0), tr.localX(50.0), tr.localY(85.0), Sheet.dark, 0.16),
    MarkStyle(dashArray: "2 1"));

  // Box (4 edges) and Polygon (3 edges on SECTION layer).
  vp.addMark(Box(75.0, 80.0, 20.0, 15.0, "#ffffff", 0.25), MarkStyle(styleName: "visible"));
  vp.addMark(Polygon([{x: 75.0, y: 40.0}, {x: 95.0, y: 40.0}, {x: 85.0, y: 55.0}], "#dbe4eb", 0.3),
    MarkStyle(styleName: "section"));

  // Circles: stroked visible, filled + stroked, and fill-only dot (stroke == 0).
  vp.addMark(Circle(tr.localX(45.0), tr.localY(50.0), 8.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
  vp.addMark(Circle(tr.localX(35.0), tr.localY(55.0), 3.0, Sheet.dark, 0.2),
    MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  vp.addMark(Circle(tr.localX(25.0), tr.localY(55.0), 1.2, Sheet.accent, 0.0),
    MarkStyle(styleName: "note-dot", fill: Sheet.accent));

  // Arcs: positive sweep +90°, negative sweep -90°, large sweep +240°.
  vp.addMark(Arc(30.0, 65.0, 10.0, 0.0, 90.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
  vp.addMark(Arc(55.0, 25.0, 7.0, 0.0, -90.0, Sheet.dark, 0.2),
    MarkStyle(dashArray: "2 1", styleName: "hidden"));
  vp.addMark(Arc(90.0, 25.0, 9.0, 30.0, 240.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));

  // Horizontal Label (with R12 Unicode symbols) and VerticalLabel (90° rotation).
  vp.addMark(Label(25.0, 18.0, "∅16 ±0.2 45°", 2.8, Sheet.dark));
  vp.addMark(VerticalLabel(12.0, 65.0, "AXIS-Y", 2.5, Sheet.dark));

  // Sub-micron degenerate marks must be omitted cleanly so DxfReader never sees zero-length/radius curves.
  vp.addMark(Line(10.0, 10.0, 10.0001, 10.0, Sheet.dark, 0.2));
  vp.addMark(Circle(15.0, 15.0, 0.0001, Sheet.dark, 0.2));
  vp.addMark(Arc(20.0, 20.0, 5.0, 10.0, 0.0002, Sheet.dark, 0.2));

  sheet.views.push(vp);

  // Annotations: associative dimension, ISO section cut, and circular detail viewport.
  Expect.that(SheetAnnotations.appendAssocDim(sheet, AssocDimSpec("ad1", "Main", 0.0, 0.0, 60.0, 0.0, 8.0)));
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    SectionCutSpec("A", "Main", 0.0, 35.0, 60.0, 35.0, 0.0, 1.0)));
  final detailVp = SheetAnnotations.buildDetailViewport(sheet,
    DetailCalloutSpec("DetA", "A", "Main", 45.0, 50.0, 14.0, 2.0));
  Expect.that(detailVp != null);
  if (detailVp != null) sheet.views.push(detailVp);

  // Tally exact expected non-degenerate DXF entities across sheet and all viewports.
  var expectedLines = 0;
  var expectedCircles = 0;
  var expectedArcs = 0;
  var expectedTexts = 0;
  function tally(marks:Array<Mark>, styles:Map<Int, MarkStyle>):Void {
    for (i in 0...marks.length) {
      final st = styles.get(i);
      switch marks[i] {
        case Line(x1, y1, x2, y2, _, _):
          final dx = x2.roundTo(3) - x1.roundTo(3);
          final dy = y2.roundTo(3) - y1.roundTo(3);
          if (dx * dx + dy * dy > 1e-10) expectedLines++;
        case Circle(_, _, r, _, stroke):
          final hasFill = st?.fill != null && st?.fill != "";
          if ((stroke > 0 || hasFill) && r.roundTo(3) > 0.0) expectedCircles++;
        case Arc(_, _, r, _, sweepDeg, _, stroke):
          if (stroke > 0 && r.roundTo(3) > 0.0) {
            if (Math.abs(sweepDeg) >= 359.999) expectedCircles++;
            else if (Math.abs(sweepDeg.roundTo(3)) > 1e-4) expectedArcs++;
          }
        case Box(_, _, w, bh, _, stroke):
          if (stroke > 0 && w > 1e-5 && bh > 1e-5) expectedLines += 4;
        case Polygon(pts, _, _):
          if (pts.length >= 2) expectedLines += pts.length;
        case Label(_, _, text, size, _) | VerticalLabel(_, _, text, size, _):
          if (SheetDxf.toR12Ascii(text) != "" && size > 0.1) expectedTexts++;
      }
    }
  }
  tally(sheet.marks, sheet.markStyles);
  for (v in sheet.views) tally(v.marks, v.markStyles);

  Expect.equal(sheet.problem(), "");
  final dxfText = SheetDxf.render(sheet).unwrap();
  final doc = switch DxfReader.tryRead(dxfText) {
    case Ok(parsed): parsed;
    case Err(err): throw Exception('DxfReader.tryRead failed: $err');
  };

  Expect.equal(doc.warnings.length, 0);
  Expect.that(approx(doc.millimetresPerUnit, 1.0, 1e-6));
  Expect.that(!doc.assumedUnits);

  final lines = doc.curves.filter(c -> c.entity.startsWith("LINE:"));
  final circles = doc.curves.filter(c -> c.entity.startsWith("CIRCLE:"));
  final arcs = doc.curves.filter(c -> c.entity.startsWith("ARC:"));
  Expect.equal(lines.length, expectedLines);
  Expect.equal(circles.length, expectedCircles);
  Expect.equal(arcs.length, expectedArcs);
  Expect.equal(doc.labels.length, expectedTexts);

  // Verify expected DXF layer names are all populated.
  final curveLayers = [for (c in doc.curves) c.layer];
  for (layer in ["VISIBLE", "HIDDEN", "CENTER", "SECTION", "DIMENSION"]) {
    Expect.that(curveLayers.contains(layer), 'Expected DXF curve layer $layer');
  }
  Expect.that(doc.labels.all(l -> l.layer == "TEXT"));

  function hasLine(layer:String, px1:Float, py1:Float, px2:Float, py2:Float):Bool {
    final dy1 = h - py1;
    final dy2 = h - py2;
    return lines.exists(c -> {
      if (c.layer != layer) return false;
      final s = c.segment;
      final fwd = approx(s.start.x, px1) && approx(s.start.y, dy1) && approx(s.end.x, px2) && approx(s.end.y, dy2);
      final rev = approx(s.start.x, px2) && approx(s.start.y, dy2) && approx(s.end.x, px1) && approx(s.end.y, dy1);
      return fwd || rev;
    });
  }

  // Exact Y-flipped line coordinates and layers (vp origin at paper (20, 20)).
  Expect.that(hasLine("VISIBLE", 30.0, 130.0, 90.0, 130.0), "solid visible line");
  Expect.that(hasLine("HIDDEN", 30.0, 110.0, 90.0, 110.0), "dashed hidden line");
  Expect.that(hasLine("CENTER", 40.0, 50.0, 120.0, 50.0), "section-cut line on CENTER");
  Expect.that(hasLine("HIDDEN", 40.0, 45.0, 80.0, 45.0), "custom dashArray fallback on HIDDEN");

  // Box edges at paper (95, 100) .. (115, 115) on VISIBLE.
  Expect.that(hasLine("VISIBLE", 95.0, 100.0, 115.0, 100.0), "box top");
  Expect.that(hasLine("VISIBLE", 115.0, 100.0, 115.0, 115.0), "box right");
  Expect.that(hasLine("VISIBLE", 115.0, 115.0, 95.0, 115.0), "box bottom");
  Expect.that(hasLine("VISIBLE", 95.0, 115.0, 95.0, 100.0), "box left");

  // Polygon triangle edges on SECTION layer.
  Expect.that(hasLine("SECTION", 95.0, 60.0, 115.0, 60.0), "polygon edge 0");
  Expect.that(hasLine("SECTION", 115.0, 60.0, 105.0, 75.0), "polygon edge 1");
  Expect.that(hasLine("SECTION", 105.0, 75.0, 95.0, 60.0), "polygon edge 2");

  // Circles: exact Y-flipped centers, radii, and layers.
  function hasCircle(layer:String, pcx:Float, pcy:Float, r:Float):Bool {
    return circles.exists(c -> {
      if (c.layer != layer) return false;
      final ctr = c.segment.arcCenter();
      return approx(ctr.x, pcx) && approx(ctr.y, h - pcy) && approx(c.segment.radius, r);
    });
  }
  Expect.that(hasCircle("VISIBLE", 75.0, 80.0, 8.0), "stroked visible circle");
  Expect.that(hasCircle("VISIBLE", 65.0, 75.0, 3.0), "filled + stroked roof-penetration circle");
  Expect.that(hasCircle("DIMENSION", 55.0, 75.0, 1.2), "fill-only note-dot circle");
  Expect.that(hasCircle("HIDDEN", 75.0, 80.0, 14.0), "detail callout ring on parent viewport");

  // Arcs: verify center, radius, endpoints, and midpoint match paper geometry Y-flipped to < 1e-3 mm.
  function verifyArc(layer:String, pcx:Float, pcy:Float, r:Float, startDeg:Float, sweepDeg:Float, label:String):Void {
    final a0 = startDeg * Math.PI / 180.0;
    final a1 = (startDeg + sweepDeg) * Math.PI / 180.0;
    final am = (startDeg + sweepDeg * 0.5) * Math.PI / 180.0;
    final sx = pcx + Math.cos(a0) * r;
    final sy = h - (pcy + Math.sin(a0) * r);
    final ex = pcx + Math.cos(a1) * r;
    final ey = h - (pcy + Math.sin(a1) * r);
    final mx = pcx + Math.cos(am) * r;
    final my = h - (pcy + Math.sin(am) * r);
    final matched = arcs.exists(c -> {
      if (c.layer != layer) return false;
      final seg = c.segment;
      final ctr = seg.arcCenter();
      if (!approx(ctr.x, pcx) || !approx(ctr.y, h - pcy) || !approx(seg.radius, r)) return false;
      final mid = seg.point(0.5);
      if (!approx(mid.x, mx) || !approx(mid.y, my)) return false;
      final fwd = approx(seg.start.x, sx) && approx(seg.start.y, sy) && approx(seg.end.x, ex) && approx(seg.end.y, ey);
      final rev = approx(seg.start.x, ex) && approx(seg.start.y, ey) && approx(seg.end.x, sx) && approx(seg.end.y, sy);
      return fwd || rev;
    });
    Expect.that(matched, 'Arc round-trip mismatch for $label');
  }
  verifyArc("VISIBLE", 50.0, 85.0, 10.0, 0.0, 90.0, "+90 deg arc");
  verifyArc("HIDDEN", 75.0, 45.0, 7.0, 0.0, -90.0, "-90 deg arc");
  verifyArc("VISIBLE", 110.0, 45.0, 9.0, 30.0, 240.0, "+240 deg large arc");

  // Labels: exact Y-flipped coordinates, R12 ASCII escapes, rotation, and annotation texts.
  final symLabel = doc.labels.find(l -> l.text == "%%C16 %%P0.2 45%%D");
  Expect.that(symLabel != null);
  if (symLabel != null) {
    Expect.that(approx(symLabel.position.x, 45.0) && approx(symLabel.position.y, h - 38.0));
    Expect.that(approx(symLabel.height, 2.8) && approx(symLabel.angle, 0.0));
  }
  final vertLabel = doc.labels.find(l -> l.text == "AXIS-Y");
  Expect.that(vertLabel != null);
  if (vertLabel != null) {
    Expect.that(approx(vertLabel.position.x, 32.0) && approx(vertLabel.position.y, h - 85.0));
    Expect.that(approx(vertLabel.height, 2.5) && approx(vertLabel.angle, Math.PI * 0.5));
  }
  Expect.that(doc.labels.exists(l -> l.text == "60 mm"), "assoc dim text");
  Expect.that(doc.labels.exists(l -> l.text == "Detail A"), "detail caption text");
  Expect.that(doc.labels.count(l -> l.text == "A") >= 3, "section cut + detail callout A labels");
}

@:test function wave3GdtSurfaceFinishDatumAndAutoBalloons():Void {
  final sheet = Sheet("W3", "Wave3", "Shop Print", "M301", "A3", false);
  final tr = ViewportTransform(1.0, 0.0, 80.0, 8.0, 8.0);
  final vp = Viewport.paper("Front", 40.0, 40.0, PaperContent(120.0, 100.0, []), tr);
  vp.addMark(Box(8.0, 8.0, 100.0, 80.0, "#ffffff", 0.3), MarkStyle(styleName: "visible"));
  vp.addMark(Line(15.0, 15.0, 95.0, 75.0, Sheet.dark, 0.14), MarkStyle(styleName: "section-hatch"));
  sheet.views.push(vp);

  // Full 3-datum GD&T frame with MMC modifier & leader arrowhead
  SheetAnnotations.appendGdtFrame(sheet,
    GdtSpec("g1", "⌖", "∅0.1", "A", "B", 180.0, 50.0, 110.0, 75.0, "C", "Ⓜ"));
  // Surface finish: machined (bar), cast (circle), any (plain checkmark)
  SheetAnnotations.appendSurfaceFinish(sheet,
    SurfaceFinishSpec("sf1", "Ra 1.6", "machined", 180.0, 78.0, 120.0, 82.0));
  SheetAnnotations.appendSurfaceFinish(sheet,
    SurfaceFinishSpec("sf2", "Ra 6.3", "cast", 180.0, 98.0, 120.0, 100.0));
  SheetAnnotations.appendSurfaceFinish(sheet,
    SurfaceFinishSpec("sf3", "Ra 12.5", "any", 180.0, 118.0, 120.0, 118.0));
  // Datum feature triangles A and B
  SheetAnnotations.appendDatum(sheet, DatumSpec("d1", "A", 180.0, 134.0, 148.0, 134.0));
  SheetAnnotations.appendDatum(sheet, DatumSpec("d2", "B", 180.0, 148.0, 148.0, 148.0));

  // Auto-balloon layout solver with 8 items (no 6-item cap, no overlaps, inside margins)
  final anchors = [
    for (i in 0...8)
      AutoBalloonAnchor('${i + 1}', 55.0 + (i % 4) * 28.0, 55.0 + (i >= 4 ? 50.0 : 12.0))
  ];
  final balloons = SheetAnnotations.layoutAutoBalloons(sheet, vp, anchors);
  Expect.equal(balloons.length, 8);
  for (i in 0...balloons.length) {
    final a = balloons[i];
    Expect.that(a.x >= 10.0 && a.x <= sheet.width - 10.0 && a.y >= 10.0 && a.y <= sheet.height - 32.0);
    for (j in i + 1...balloons.length) {
      final b = balloons[j];
      final dist = Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
      Expect.that(dist >= 8.0, 'Auto-balloons $i and $j overlap (dist=$dist)');
    }
    SheetAnnotations.appendBalloon(sheet, a);
  }

  // Detail view reports exact magnification ratio caption
  final detailVp = SheetAnnotations.buildDetailViewport(sheet,
    DetailCalloutSpec("Detail B", "B", "Front", 50.0, 40.0, 12.0, 2.0));
  Expect.that(detailVp != null);
  if (detailVp != null) {
    sheet.views.push(detailVp);
    final hasScaleRatio = detailVp.marks.exists(m -> switch m {
      case Label(_, _, text, _, _): text.contains(":1)");
      default: false;
    });
    Expect.that(hasScaleRatio, "Detail view caption uses exact :1 scale ratio");
  }

  Expect.equal(sheet.problem(), "");

  // SVG: <g class="hatch">, GD&T/surface/datum in callouts, all 8 balloons
  final svg = SheetSvg.render(sheet).unwrap();
  Expect.that(svg.contains('<g class="hatch">'), "SVG groups section-hatch lines");
  Expect.that(svg.contains('data-style="surface-finish"'), "SVG tags surface-finish");
  Expect.that(svg.contains('data-style="datum"'), "SVG tags datum");
  Expect.that(svg.contains('Ra 1.6') && svg.contains('Ra 6.3') && svg.contains('Ra 12.5'));
  Expect.that(svg.contains("Ⓜ") && svg.contains("C"));

  // DXF R12: 0 DxfReader warnings, HATCH & CALLOUTS layers, transliterated symbols
  final dxf = SheetDxf.render(sheet).unwrap();
  final doc = switch DxfReader.tryRead(dxf) {
    case Ok(parsed): parsed;
    case Err(err): throw Exception('DxfReader failed on Wave 3 sheet: $err');
  };
  Expect.equal(doc.warnings.length, 0);
  Expect.that(doc.curves.exists(c -> c.layer == "HATCH"), "DXF emits HATCH layer");
  Expect.that(doc.curves.exists(c -> c.layer == "CALLOUTS"), "DXF emits CALLOUTS layer");
  Expect.that(doc.labels.exists(l -> l.text.contains("(M)")), "DXF transliterates MMC Ⓜ to (M)");
  Expect.equal(SheetDxf.toR12Ascii("↗ 0.05 Ⓜ"), "RUNOUT 0.05 (M)");
  Expect.equal(SheetDxf.toR12Ascii("√ Ra 1.6"), "Ra  Ra 1.6");

  // PDF/A-2b renders cleanly
  final pdf = SheetPdf.render([sheet], "Wave3ShopPrint").unwrap();
  Expect.equal(pdf.sub(0, 8).toString(), "%PDF-1.7");
}
