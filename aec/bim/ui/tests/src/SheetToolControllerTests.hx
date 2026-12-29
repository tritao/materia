package materia.bim.ui.tests;

import materia.drawing.ui.SheetToolController;
import materia.drawing.ui.SheetToolController.SheetAnnotationTool;
import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.Sheets;
import materia.drawing.Sheet;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet.ViewportTransform;
import materia.drawing.SheetSnap;
import std.fs.Files;

/** Verifies shared `SheetToolController` reticle, snapped-dim, and detail resolution on AEC and mechanical sheets. */
class SheetToolControllerTests {
  static function check(ok:Bool, reason:String):Void {
    if (!ok) throw Exception(reason);
  }

  public static function run():Void {
    checkAecSheet();
    checkMechanicalSheet();
    println("SheetToolControllerTests: AEC & mechanical reticles, snapped dims, and detail targets passed");
  }

  static function checkAecSheet():Void {
    final source =
      Files.readText(materia.project.scene.RepositoryFiles.resolve("aec/arch/examples/house.hxon")).unwrap();
    final plan = Plan.load(source).unwrap();
    final page = Sheets.compose(plan, "f10").unwrap();
    final snaps = SheetSnap.extract(page);
    final groundVerts = snaps.filter(t -> t.viewId == "f11" && t.kind == "vertex");
    final groundMids = snaps.filter(t -> t.viewId == "f11" && t.kind == "midpoint");
    final upperVerts = snaps.filter(t -> t.viewId == "f12" && t.kind == "vertex");
    check(groundVerts.length >= 4 && groundMids.length >= 2 && upperVerts.length >= 2,
      "AEC sheet extracted snaps across floor plan viewports");

    final groundVp = page.viewportById("f11");
    check(groundVp != null, "Ground floor viewport f11 exists");
    if (groundVp == null) return;
    final swPaper = groundVp.modelToPaper(0.0, 0.0);
    final nePaper = groundVp.modelToPaper(10000.0, 8000.0);
    check(swPaper != null && nePaper != null, "Ground floor model corners map to paper");
    if (swPaper == null || nePaper == null) return;

    final v0 = SheetSnap.nearest(groundVerts, swPaper.x, swPaper.y, 4.0);
    final v1 = SheetSnap.nearest(groundVerts, nePaper.x, nePaper.y, 4.0);
    final m0 = groundMids[0];
    check(v0 != null && v1 != null, "Ground floor outer corners exist as vertex snap targets");
    if (v0 == null || v1 == null) return;

    check(SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.Select, v0.paperX, v0.paperY) == null,
      "Select tool produces no hover reticle");

    final vRet = SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SnappedDim, v0.paperX + 0.15,
      v0.paperY - 0.15);
    check(vRet != null && vRet.kind == "vertex" && Math.abs(vRet.paperX - v0.paperX) < 1e-4,
      "AEC SnappedDim reticle snaps to wall vertex");

    final mRet = SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SnappedDim, m0.paperX,
      m0.paperY, {x: v0.paperX, y: v0.paperY});
    check(mRet != null && (mRet.kind == "midpoint" || mRet.kind == "vertex"),
      "AEC SnappedDim reticle resolves second point with pending start");

    final dRet = SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.Detail, v0.paperX, v0.paperY,
      null, "Detail callout");
    check(dRet != null && dRet.kind == "detail" && dRet.label == "Detail callout",
      "AEC Detail reticle activates inside scaled floor plan viewport");

    switch SheetToolController.resolveSnappedDim(page, snaps, v0.paperX + 0.15, v0.paperY - 0.15, v1.paperX - 0.15,
      v1.paperY + 0.15, 9.0) {
      case Assoc(viewId, x1, y1, x2, y2, off):
        check(viewId == "f11" && Math.abs(x1 - v0.modelX) < 1e-3 && Math.abs(y1 - v0.modelY) < 1e-3
          && Math.abs(x2 - v1.modelX) < 1e-3 && Math.abs(y2 - v1.modelY) < 1e-3 && Math.abs(off - 9.0) < 1e-6,
          "Same-view AEC snapped dim resolves to exact Assoc model coordinates");
      case Paper(_, _, _, _, _):
        throw Exception("Expected Assoc resolution for same-viewport AEC clicks");
    }

    // Cross-viewport dimension falls back to Paper resolution.
    final cross = SheetToolController.resolveSnappedDim(page, snaps, v0.paperX, v0.paperY, upperVerts[0].paperX,
      upperVerts[0].paperY, 8.0);
    check(cross.match(Paper(_, _, _, _, _)), "Cross-viewport dimension falls back to Paper");

    final det = SheetToolController.resolveDetailTarget(page, snaps, v0.paperX + 0.15, v0.paperY - 0.15);
    check(det != null && det.viewId == "f11" && Math.abs(det.cxModel - v0.modelX) < 1e-3
      && Math.abs(det.cyModel - v0.modelY) < 1e-3, "AEC detail target snaps to vertex model coords");
    check(SheetToolController.resolveDetailTarget(page, snaps, 2.0, 2.0) == null,
      "Detail target outside any viewport returns null");

    // SectionCut reticles (first click, second click, open interior point, outside, and cross-viewport rejection).
    final secVRet = SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SectionCut, v0.paperX + 0.15,
      v0.paperY - 0.15);
    check(secVRet != null && secVRet.kind == "vertex" && Math.abs(secVRet.paperX - v0.paperX) < 1e-4,
      "AEC SectionCut reticle snaps to wall vertex before first click");
    final secMRet = SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SectionCut, m0.paperX,
      m0.paperY, {x: v0.paperX, y: v0.paperY});
    check(secMRet != null && (secMRet.kind == "midpoint" || secMRet.kind == "vertex"),
      "AEC SectionCut reticle snaps to second point with pending start");
    check(SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SectionCut, upperVerts[0].paperX,
      upperVerts[0].paperY, {x: v0.paperX, y: v0.paperY}) == null,
      "AEC SectionCut reticle rejects second point in another viewport");
    check(SheetToolController.resolveReticle(page, snaps, SheetAnnotationTool.SectionCut, 2.0, 2.0) == null,
      "AEC SectionCut reticle outside any viewport returns null");

    // Horizontal section cut across f11 (no snaps): lookDir is +90 deg CCW -> (0, 1).
    final h1 = groundVp.modelToPaper(1500.0, 4000.0);
    final h2 = groundVp.modelToPaper(8500.0, 4000.0);
    final vStart = groundVp.modelToPaper(5000.0, 1500.0);
    final vEnd = groundVp.modelToPaper(5000.0, 6500.0);
    check(h1 != null && h2 != null && vStart != null && vEnd != null, "Section cut sample points map to paper");
    if (h1 == null || h2 == null || vStart == null || vEnd == null) return;

    final hCut = SheetToolController.resolveSectionCut(page, [], h1.x, h1.y, h2.x, h2.y);
    check(hCut != null && hCut.viewId == "f11" && Math.abs(hCut.x1Model - 1500.0) < 1.0
      && Math.abs(hCut.x2Model - 8500.0) < 1.0 && Math.abs(hCut.lookX) < 1e-6 && Math.abs(hCut.lookY - 1.0) < 1e-6,
      "Horizontal section cut resolves +90 deg CCW lookDir (0, 1)");

    // Vertical section cut across f11 (bottom to top): lookDir is +90 deg CCW -> (-1, 0).
    final vCut = SheetToolController.resolveSectionCut(page, [], vStart.x, vStart.y, vEnd.x, vEnd.y);
    check(vCut != null && vCut.viewId == "f11" && Math.abs(vCut.lookX + 1.0) < 1e-6 && Math.abs(vCut.lookY) < 1e-6,
      "Vertical section cut resolves +90 deg CCW lookDir (-1, 0)");

    // Diagonal snapped section cut: unit perpendicular vector rotated +90 deg CCW.
    final dCut = SheetToolController.resolveSectionCut(page, snaps, v0.paperX + 0.15, v0.paperY - 0.15,
      v1.paperX - 0.15, v1.paperY + 0.15);
    check(dCut != null && dCut.viewId == "f11", "Diagonal snapped section cut resolves inside f11");
    if (dCut != null) {
      final ddx = dCut.x2Model - dCut.x1Model;
      final ddy = dCut.y2Model - dCut.y1Model;
      final lookLen = Math.sqrt(dCut.lookX * dCut.lookX + dCut.lookY * dCut.lookY);
      final dot = ddx * dCut.lookX + ddy * dCut.lookY;
      final crossZ = ddx * dCut.lookY - ddy * dCut.lookX;
      check(Math.abs(lookLen - 1.0) < 1e-6 && Math.abs(dot) < 1e-4 && crossZ > 0.0,
        "Diagonal section cut produces unit +90 deg CCW perpendicular lookDir");

      // Round-trip through SheetEdit.addSectionCut + Sheets.compose.
      final updated = SheetEdit.addSectionCut(plan, "f10", {
        viewId: dCut.viewId,
        x1ModelMm: dCut.x1Model,
        y1ModelMm: dCut.y1Model,
        x2ModelMm: dCut.x2Model,
        y2ModelMm: dCut.y2Model,
        lookX: dCut.lookX,
        lookY: dCut.lookY
      }).unwrap();
      final updatedSheet = updated.binding.value.sheet.find(s -> s.header.id == "f10");
      check(updatedSheet != null && updatedSheet.sectionCut.length == 1
        && updatedSheet.sectionCut[0].view == "f11",
        "SheetEdit.addSectionCut persists resolved section cut on f10");
      final composed = Sheets.compose(updated, "f10").unwrap();
      final composedVp = composed.viewportById("f11");
      var hasSectionMark = false;
      if (composedVp != null) {
        for (_ => style in composedVp.markStyles) {
          if (style.styleName == "section-cut") {
            hasSectionMark = true;
            break;
          }
        }
      }
      check(hasSectionMark, "Sheets.compose renders ISO 128-40 section-cut marks on f11");
    }

    // Distinct-point (< 10 mm) and cross-viewport rejection.
    final tooClose = groundVp.modelToPaper(1505.0, 4000.0);
    if (tooClose != null) {
      check(SheetToolController.resolveSectionCut(page, [], h1.x, h1.y, tooClose.x, tooClose.y) == null,
        "Section cut shorter than 10 mm in model space is rejected");
    }
    check(SheetToolController.resolveSectionCut(page, snaps, v0.paperX, v0.paperY, v0.paperX, v0.paperY) == null,
      "Zero-length section cut is rejected");
    check(SheetToolController.resolveSectionCut(page, snaps, v0.paperX, v0.paperY, upperVerts[0].paperX,
      upperVerts[0].paperY) == null, "Cross-viewport section cut is rejected");
    check(SheetToolController.resolveSectionCut(page, snaps, 2.0, 2.0, v1.paperX, v1.paperY) == null,
      "Section cut starting outside viewports is rejected");
  }

  static function checkMechanicalSheet():Void {
    final sheet = Sheet("M1", "Flange", "Mechanical", "M101", "A3", false);
    final tr = ViewportTransform(1.0, 0.0, 100.0, 10.0, 10.0);
    final vp = Viewport.paper("Top", 20.0, 20.0, PaperContent(120.0, 120.0, []), tr);
    vp.addMark(Box(tr.localX(0.0), tr.localY(100.0), 100.0, 100.0, "#ffffff", 0.3),
      MarkStyle(styleName: "visible"));
    vp.addMark(Circle(tr.localX(50.0), tr.localY(50.0), 8.0, Sheet.dark, 0.25), MarkStyle(styleName: "visible"));
    sheet.views.push(vp);

    final snaps = SheetSnap.extract(sheet);
    final centerPaper = vp.modelToPaper(50.0, 50.0);
    final cornerPaper = vp.modelToPaper(0.0, 100.0);
    check(centerPaper != null && cornerPaper != null, "Mechanical viewport transforms points");
    if (centerPaper == null || cornerPaper == null) return;

    final diaRet = SheetToolController.resolveReticle(sheet, snaps, SheetAnnotationTool.Diameter,
      centerPaper.x + 8.0, centerPaper.y);
    check(diaRet != null && diaRet.kind == "circle" && diaRet.label == "∅16 mm",
      'Mechanical Diameter reticle highlights Ø16 bore (got ${diaRet?.label})');

    final centerRet = SheetToolController.resolveReticle(sheet, snaps, SheetAnnotationTool.SnappedDim,
      centerPaper.x + 0.5, centerPaper.y - 0.5);
    check(centerRet != null && centerRet.kind == "circle" && centerRet.label == "Center ∅16",
      'Mechanical SnappedDim reticle snaps to bore center (got ${centerRet?.label})');

    switch SheetToolController.resolveSnappedDim(sheet, snaps, cornerPaper.x + 0.5, cornerPaper.y + 0.5,
      centerPaper.x - 0.5, centerPaper.y + 0.5, 6.0) {
      case Assoc(viewId, x1, y1, x2, y2, off):
        check(viewId == "Top" && Math.abs(x1 - 0.0) < 1e-3 && Math.abs(y1 - 100.0) < 1e-3
          && Math.abs(x2 - 50.0) < 1e-3 && Math.abs(y2 - 50.0) < 1e-3 && Math.abs(off - 6.0) < 1e-6,
          "Mechanical snapped dim resolves corner-to-bore Assoc coordinates");
      case Paper(_, _, _, _, _):
        throw Exception("Expected Assoc resolution inside Top viewport");
    }

    final detNearBore = SheetToolController.resolveDetailTarget(sheet, snaps, centerPaper.x + 1.0, centerPaper.y);
    check(detNearBore != null && detNearBore.viewId == "Top" && Math.abs(detNearBore.cxModel - 50.0) < 1e-3
      && Math.abs(detNearBore.cyModel - 50.0) < 1e-3, "Mechanical detail target snaps onto bore center");

    final openPaper = vp.modelToPaper(25.0, 25.0);
    check(openPaper != null, "Open interior point mapped");
    if (openPaper != null) {
      final detOpen = SheetToolController.resolveDetailTarget(sheet, snaps, openPaper.x, openPaper.y);
      check(detOpen != null && detOpen.viewId == "Top" && Math.abs(detOpen.cxModel - 25.0) < 1e-3
        && Math.abs(detOpen.cyModel - 25.0) < 1e-3, "Detail target falls back to viewport paperToModel");
    }
  }
}

@:test function sheetToolController():Void SheetToolControllerTests.run();
