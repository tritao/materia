package materia.cad.ui;

import materia.drawing.Sheet;
import materia.drawing.SheetAnnotations.AssocDimSpec;
import materia.drawing.SheetAnnotations.BalloonSpec;
import materia.drawing.SheetAnnotations.DatumSpec;
import materia.drawing.SheetAnnotations.DiameterDimSpec;
import materia.drawing.SheetAnnotations.GdtSpec;
import materia.drawing.SheetAnnotations.LinearDimSpec;
import materia.drawing.SheetAnnotations.SurfaceFinishSpec;
import materia.drawing.ui.SheetAnnotationDrag;
import materia.cad.ui.MechanicalDrawingSession.DraggableAnnotationRef;

/** Where an annotation is being moved to, in paper millimetres. */
internal typedef AnnotationMove = {
  final targetX:Float;
  final targetY:Float;
  /** Distance moved from the drag's start, which a dimension line turns into its offset. */
  final dx:Float;
  final dy:Float;
  final originOffsetMm:Float;
  /** Grid to snap to; zero does not snap. */
  final snapGridMm:Float;
}

/** Hit-testing, drag origins and grid-snapped placement of the annotations on a `MechanicalDrawingSession` sheet. */
internal class DrawingAnnotationDrag {
  /** Hit-test draggable annotations (balloons, GD&T frames, surface finish, datums, dimensions) in paper mm. */
  internal static function hitTestAnnotation(session:MechanicalDrawingSession, sheet:Null<Sheet>, paperX:Float,
      paperY:Float, toleranceMm:Float):Null<DraggableAnnotationRef> {
    final balloonRadius = 3.6 + toleranceMm * 0.5;
    final balloon = SheetAnnotationDrag.topmost(session.balloons,
      b -> SheetAnnotationDrag.withinRadiusSq(paperX, paperY, b.x, b.y, balloonRadius * balloonRadius));
    if (balloon != null) return Balloon(balloon.id);
    final datumHalf = 2.8 + toleranceMm * 0.5;
    final datum = SheetAnnotationDrag.topmost(session.datums,
      d -> SheetAnnotationDrag.withinBox(paperX, paperY, d.x, d.y, datumHalf, datumHalf));
    if (datum != null) return Datum(datum.id);
    final gdt = SheetAnnotationDrag.topmost(session.gdtFrames, g -> {
      final frameW = Math.max(24.0, (g.tolerance.codePointCount() + 4) * 2.5 + 14.0);
      return SheetAnnotationDrag.withinRect(paperX, paperY, g.x - 1.5, g.y - 1.5, g.x + frameW, g.y + 7.5);
    });
    if (gdt != null) return Gdt(gdt.id);
    final finish = SheetAnnotationDrag.topmost(session.surfaceFinishes,
      sf -> SheetAnnotationDrag.withinRect(paperX, paperY, sf.x - 3.0, sf.y - 9.0, sf.x + 14.0, sf.y + 2.0));
    if (finish != null) return SurfaceFinish(finish.id);
    final dimRadiusSq = toleranceMm * toleranceMm + 16.0;
    function onDimLabel(x1:Float, y1:Float, x2:Float, y2:Float, offsetMm:Float):Bool {
      final at = SheetAnnotationDrag.linearDimMidpoint(x1, y1, x2, y2, offsetMm);
      return at != null && SheetAnnotationDrag.withinRadiusSq(paperX, paperY, at.x, at.y, dimRadiusSq);
    }
    final dim = SheetAnnotationDrag.topmost(session.dimensions, d -> onDimLabel(d.x1, d.y1, d.x2, d.y2, d.offsetMm));
    if (dim != null) return Dim(dim.id);
    if (sheet == null) return null;
    final assoc = SheetAnnotationDrag.topmost(session.assocDimensions, ad -> {
      final vp = sheet.viewportById(ad.viewId);
      final p1 = vp?.modelToPaper(ad.x1Model, ad.y1Model);
      final p2 = vp?.modelToPaper(ad.x2Model, ad.y2Model);
      return p1 != null && p2 != null && onDimLabel(p1.x, p1.y, p2.x, p2.y, ad.offsetMm);
    });
    if (assoc != null) return AssocDim(assoc.id);
    final diameter = SheetAnnotationDrag.topmost(session.diameterDims, dd -> {
      final vp = sheet.viewportById(dd.viewId);
      final tr = vp?.transform;
      if (vp == null || tr == null) return false;
      final center = vp.modelToPaper(dd.cxModel, dd.cyModel);
      if (center == null) return false;
      final paperR = dd.radiusModel * tr.scaleFactor;
      final ang = Math.atan2(dd.leaderDy, dd.leaderDx);
      final endX = center.x + Math.cos(ang) * paperR + dd.leaderDx;
      final endY = center.y + Math.sin(ang) * paperR + dd.leaderDy;
      final landingX = endX + (dd.leaderDx >= 0.0 ? 6.0 : -6.0);
      return SheetAnnotationDrag.withinBox(paperX, paperY, landingX, endY, 8.0 + toleranceMm, 4.0 + toleranceMm);
    });
    return diameter == null ? null : DiameterDim(diameter.id);
  }

  internal static function readAnnotationOrigin(session:MechanicalDrawingSession,
      ref:DraggableAnnotationRef):Null<{
        x:Float,
        y:Float,
        offsetMm:Float
      }> {
    return switch ref {
      case Balloon(id):
        final b = session.balloons.find(item -> item.id == id);
        b == null ? null : {x: b.x, y: b.y, offsetMm: 0.0};
      case Gdt(id):
        final g = session.gdtFrames.find(item -> item.id == id);
        g == null ? null : {x: g.x, y: g.y, offsetMm: 0.0};
      case SurfaceFinish(id):
        final sf = session.surfaceFinishes.find(item -> item.id == id);
        sf == null ? null : {x: sf.x, y: sf.y, offsetMm: 0.0};
      case Datum(id):
        final d = session.datums.find(item -> item.id == id);
        d == null ? null : {x: d.x, y: d.y, offsetMm: 0.0};
      case Dim(id):
        final d = session.dimensions.find(item -> item.id == id);
        d == null ? null : {x: d.x1, y: d.y1, offsetMm: d.offsetMm};
      case AssocDim(id):
        final ad = session.assocDimensions.find(item -> item.id == id);
        ad == null ? null : {x: ad.x1Model, y: ad.y1Model, offsetMm: ad.offsetMm};
      case DiameterDim(id):
        final dd = session.diameterDims.find(item -> item.id == id);
        dd == null ? null : {x: dd.leaderDx, y: dd.leaderDy, offsetMm: 0.0};
    };
  }

  internal static function applyAnnotationPosition(session:MechanicalDrawingSession, sheet:Null<Sheet>,
      ref:DraggableAnnotationRef, move:AnnotationMove):Bool {
    final targetX = move.targetX;
    final targetY = move.targetY;
    final dx = move.dx;
    final dy = move.dy;
    final origOffsetMm = move.originOffsetMm;
    final snapGridMm = move.snapGridMm;
    function snapVal(v:Float):Float
      return SheetAnnotationDrag.snapMm(v, snapGridMm, 1e-4);
    final maxW = sheet != null ? sheet.width - 10.0 : 410.0;
    final maxH = sheet != null ? sheet.height - 32.0 : 265.0;
    final at = SheetAnnotationDrag.clampToRect(snapVal(targetX), snapVal(targetY), 10.0, 10.0, maxW, maxH);

    return switch ref {
      case Balloon(id):
        for (i in 0...session.balloons.length) {
          final b = session.balloons[i];
          if (b.id != id) continue;
          session.balloons[i] = BalloonSpec(b.id, b.itemNumber, at.x, at.y, b.targetX, b.targetY);
          return true;
        }
        false;
      case Gdt(id):
        for (i in 0...session.gdtFrames.length) {
          final g = session.gdtFrames[i];
          if (g.id != id) continue;
          session.gdtFrames[i] = GdtSpec(g.id, g.symbol, g.tolerance, g.datumA, g.datumB, at.x, at.y,
            g.targetX, g.targetY, g.datumC, g.modifier);
          return true;
        }
        false;
      case SurfaceFinish(id):
        for (i in 0...session.surfaceFinishes.length) {
          final sf = session.surfaceFinishes[i];
          if (sf.id != id) continue;
          session.surfaceFinishes[i] = SurfaceFinishSpec(sf.id, sf.ra, sf.process, at.x, at.y,
            sf.targetX, sf.targetY);
          return true;
        }
        false;
      case Datum(id):
        for (i in 0...session.datums.length) {
          final d = session.datums[i];
          if (d.id != id) continue;
          session.datums[i] = DatumSpec(d.id, d.label, at.x, at.y, d.targetX, d.targetY);
          return true;
        }
        false;
      case Dim(id):
        for (i in 0...session.dimensions.length) {
          final d = session.dimensions[i];
          if (d.id != id) continue;
          final moved = SheetAnnotationDrag.normalOffset(d.x1, d.y1, d.x2, d.y2, dx, dy);
          if (moved == null) return false;
          session.dimensions[i] = LinearDimSpec(d.id, d.x1, d.y1, d.x2, d.y2, snapVal(origOffsetMm + moved), d.label);
          return true;
        }
        false;
      case AssocDim(id):
        for (i in 0...session.assocDimensions.length) {
          final ad = session.assocDimensions[i];
          if (ad.id != id) continue;
          final vp = sheet?.viewportById(ad.viewId);
          final p1 = vp?.modelToPaper(ad.x1Model, ad.y1Model);
          final p2 = vp?.modelToPaper(ad.x2Model, ad.y2Model);
          if (p1 == null || p2 == null) return false;
          final moved = SheetAnnotationDrag.normalOffset(p1.x, p1.y, p2.x, p2.y, dx, dy);
          if (moved == null) return false;
          session.assocDimensions[i] = AssocDimSpec(ad.id, ad.viewId, ad.x1Model, ad.y1Model, ad.x2Model, ad.y2Model,
            snapVal(origOffsetMm + moved));
          return true;
        }
        false;
      case DiameterDim(id):
        for (i in 0...session.diameterDims.length) {
          final dd = session.diameterDims[i];
          if (dd.id != id) continue;
          session.diameterDims[i] = DiameterDimSpec(dd.id, dd.viewId, dd.cxModel, dd.cyModel, dd.radiusModel,
            dd.isDiameter, snapVal(targetX), snapVal(targetY));
          return true;
        }
        false;
    };
  }
}
