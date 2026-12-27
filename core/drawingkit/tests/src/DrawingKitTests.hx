package drawingkit.tests;

import drawingkit.Sheet;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.Viewport;
import drawingkit.Sheet.ViewportTransform;
import drawingkit.SheetAnnotations;
import drawingkit.SheetAnnotations.AssocDimSpec;
import drawingkit.SheetAnnotations.BalloonSpec;
import drawingkit.SheetAnnotations.DetailCalloutSpec;
import drawingkit.SheetAnnotations.DiameterDimSpec;
import drawingkit.SheetAnnotations.GdtSpec;
import drawingkit.SheetAnnotations.LinearDimSpec;
import drawingkit.SheetAnnotations.SectionCutSpec;
import drawingkit.SheetDxf;
import drawingkit.SheetSnap;
import drawingkit.SheetSvg;
#if !wasm
import drawingkit.SheetPdf;
#end
import std.test.Expect;

function approx(a:Float, b:Float, eps:Float = 1e-3):Bool return Math.abs(a - b) <= eps;

@:test function viewportTransformMatchesStandardProjection():Void {
  final sheet = new Sheet("S1", "Test", "Plan", "A101", "A3", false);
  final vp = new Viewport("plan", "Ground Floor", 20, 20, 50, 1000, -500, 6000, 3500);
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
  final noTr = Viewport.paper("notes", 180, 20, new PaperContent(50, 30, []));
  Expect.that(noTr.transform == null);
  Expect.that(noTr.modelToPaper(0, 0) == null);
  Expect.that(noTr.paperToModel(180, 20) == null);

  final customTr = new ViewportTransform(0.5, -20.0, 40.0, 10.0, 8.0);
  final mech = Viewport.paper("front", 200, 20, new PaperContent(80, 60, []), customTr);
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
  final sheet = new Sheet("C1", "Drafting", "Circles and Arcs", "M101", "A4", false);
  // Circle on center layer
  sheet.addMark(Circle(60.0, 50.0, 12.0, Sheet.accent, 0.25),
    new MarkStyle(dashArray: "4.0 1.0 0.8 1.0", styleName: "center"));
  // Positive 90 deg arc in paper space (0 deg +X to 90 deg +Y down -> DXF 270 deg CCW to 0 deg)
  sheet.addMark(Arc(110.0, 50.0, 15.0, 0.0, 90.0, Sheet.dark, 0.3), new MarkStyle(styleName: "visible"));
  // Negative 90 deg arc in paper space (0 deg +X to -90 deg -Y up -> DXF 0 deg CCW to 90 deg)
  sheet.addMark(Arc(160.0, 50.0, 15.0, 0.0, -90.0, Sheet.dark, 0.3), new MarkStyle(styleName: "hidden"));
  // Large arc (> 180 deg)
  sheet.addMark(Arc(60.0, 100.0, 10.0, 30.0, 240.0, Sheet.dark, 0.25));
  // Full 360 deg arc rendered cleanly as circle in SVG and DXF
  sheet.addMark(Arc(110.0, 100.0, 8.0, 0.0, 360.0, Sheet.dark, 0.25));
  // Filled + stroked circle (e.g. round roof penetration) and fill-only dot (stroke=0)
  sheet.addMark(Circle(155.0, 100.0, 5.0, Sheet.dark, 0.25),
    new MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  sheet.addMark(Circle(175.0, 100.0, 0.8, Sheet.accent, 0.0),
    new MarkStyle(styleName: "note-dot", fill: Sheet.accent));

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

  #if !wasm
  final pdfBytes = SheetPdf.render([sheet], "CirclesAndArcs").unwrap();
  final header = pdfBytes.length >= 7 ? pdfBytes.sub(0, 7).toString() : "";
  Expect.that(pdfBytes.length > 1000 && header == "%PDF-1.");
  #end
}

@:test function sheetSnapExtractsGeometrySkipsAnnotationsAndDetectsCircles():Void {
  final sheet = new Sheet("S2", "Snap", "Test", "M102", "A3", false);
  // 1:1 viewport in model mm: origin (10, 10) corresponds to model (0, 100)
  final tr = new ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
  final vp = Viewport.paper("Front", 20.0, 20.0, new PaperContent(120.0, 120.0, []), tr);

  // Straight visible line (model (0,0) -> (40,0))
  vp.addMark(Line(tr.localX(0.0), tr.localY(0.0), tr.localX(40.0), tr.localY(0.0), Sheet.dark, 0.25),
    new MarkStyle(styleName: "visible"));
  // Architectural Box (model (50, 20) to (80, 50))
  vp.addMark(Box(tr.localX(50.0), tr.localY(50.0), 30.0, 30.0, "#ffffff", 0.2));
  // Native Circle (model center (20, 60), radius 8)
  vp.addMark(Circle(tr.localX(20.0), tr.localY(60.0), 8.0, Sheet.dark, 0.25), new MarkStyle(styleName: "visible"));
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
      new MarkStyle(styleName: "visible"));
  }
  // Skipped marks: hidden line, dimension line, caption rule, decorative markers & door swings
  vp.addMark(Line(tr.localX(5.0), tr.localY(5.0), tr.localX(15.0), tr.localY(5.0), Sheet.dark, 0.16),
    new MarkStyle(styleName: "hidden"));
  vp.addMark(Line(tr.localX(1.0), tr.localY(95.0), tr.localX(10.0), tr.localY(95.0), Sheet.accent, 0.2),
    new MarkStyle(styleName: "dimension"));
  vp.addMark(Line(0.0, vp.height - 10.0, vp.width, vp.height - 10.0, Sheet.accent, 0.35));
  vp.addMark(Arc(tr.localX(10.0), tr.localY(25.0), 8.0, 0.0, 90.0, Sheet.dark, 0.12),
    new MarkStyle(styleName: "door-swing"));
  vp.addMark(Circle(tr.localX(30.0), tr.localY(25.0), 2.0, Sheet.dark, 0.22),
    new MarkStyle(styleName: "elevation-marker", fill: "#ffffff"));
  vp.addMark(Circle(tr.localX(40.0), tr.localY(25.0), 0.75, Sheet.accent, 0.0),
    new MarkStyle(styleName: "note-dot", fill: Sheet.accent));
  vp.addMark(Circle(tr.localX(45.0), tr.localY(25.0), 0.6, Sheet.dark, 0.0),
    new MarkStyle(styleName: "dim-dot", fill: Sheet.dark));
  // Kept structural/engineering circles: roof-penetration and thread-minor
  vp.addMark(Circle(tr.localX(25.0), tr.localY(85.0), 4.0, Sheet.dark, 0.25),
    new MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  vp.addMark(Arc(tr.localX(42.0), tr.localY(85.0), 5.0, 45.0, 270.0, Sheet.dark, 0.18),
    new MarkStyle(styleName: "thread-minor"));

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
  final sheet = new Sheet("S3", "Assembly", "Unified Drafting", "M103", "A3", false);
  final tr = new ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
  final vp = Viewport.paper("Front", 20.0, 20.0, new PaperContent(120.0, 120.0, []), tr);

  // Add part outline, interior hole, filled circle, and intersecting arc
  vp.addMark(Box(tr.localX(0.0), tr.localY(100.0), 100.0, 100.0, "#ffffff", 0.3));
  vp.addMark(Line(tr.localX(0.0), tr.localY(50.0), tr.localX(100.0), tr.localY(50.0), Sheet.dark, 0.25),
    new MarkStyle(styleName: "visible"));
  vp.addMark(Circle(tr.localX(50.0), tr.localY(50.0), 6.0, Sheet.dark, 0.25), new MarkStyle(styleName: "visible"));
  vp.addMark(Circle(tr.localX(44.0), tr.localY(54.0), 2.0, Sheet.dark, 0.2),
    new MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
  // Larger circle partially intersecting detail crop around (50, 50) r=15
  vp.addMark(Circle(tr.localX(65.0), tr.localY(50.0), 10.0, Sheet.dark, 0.25), new MarkStyle(styleName: "visible"));
  vp.addMark(Arc(tr.localX(50.0), tr.localY(50.0), 12.0, 0.0, 180.0, Sheet.dark, 0.25));
  sheet.views.push(vp);

  // Linear, associative, and diameter dimensions
  SheetAnnotations.appendLinearDim(sheet, new LinearDimSpec("ld1", 30.0, 160.0, 80.0, 160.0, 8.0), 0.5);
  Expect.that(SheetAnnotations.appendAssocDim(sheet, new AssocDimSpec("ad1", "Front", 0.0, 0.0, 100.0, 0.0, 10.0)));
  Expect.that(!SheetAnnotations.appendAssocDim(sheet, new AssocDimSpec("ad2", "Missing", 0.0, 0.0, 10.0, 0.0)));
  Expect.that(SheetAnnotations.appendDiameterDim(sheet, new DiameterDimSpec("dd1", "Front", 50.0, 50.0, 6.0, true)));
  Expect.that(SheetAnnotations.appendDiameterDim(sheet, new DiameterDimSpec("rd1", "Front", 50.0, 50.0, 12.0, false)));

  // Balloon (native Circle) & GD&T frame
  SheetAnnotations.appendBalloon(sheet, new BalloonSpec("b1", "1", 155.0, 40.0, 120.0, 55.0));
  SheetAnnotations.appendGdtFrame(sheet, new GdtSpec("g1", "⌖", "∅0.1", "A", "B", 155.0, 60.0, 120.0, 70.0));

  // Horizontal, vertical, and angled ISO 128-40 section cuts
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    new SectionCutSpec("A", "Front", 0.0, 50.0, 100.0, 50.0, 0.0, 1.0)));
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    new SectionCutSpec("B", "Front", 50.0, 0.0, 50.0, 100.0, 1.0, 0.0)));
  Expect.that(SheetAnnotations.appendSectionCut(sheet,
    new SectionCutSpec("C", "Front", 10.0, 10.0, 90.0, 90.0, -1.0, 1.0)));

  // Build detail viewport centered on (50, 50) radius 15 mm at 2.0x magnification
  final detailVp = SheetAnnotations.buildDetailViewport(sheet,
    new DetailCalloutSpec("Detail D", "D", "Front", 50.0, 50.0, 15.0, 2.0), 4.0, 2.0);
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
