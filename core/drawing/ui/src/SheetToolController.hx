package materia.drawing.ui;

import materia.drawing.ui.PaperSheetCanvas.PaperSnapReticle;
import materia.drawing.Sheet;
import materia.drawing.SheetSnap;
import materia.drawing.SheetSnap.SheetSnapTarget;

/** Shared interactive 2D drafting tool modes across architectural and mechanical sheets. */
enum SheetAnnotationTool {
  Select;
  SnappedDim;
  SectionCut;
  Detail;
  Diameter;
  Balloon;
  Gdt;
}

/** Resolved 2-click snapped linear dimension in either viewport model space or paper space fallback. */
enum SnappedDimResolution {
  Assoc(viewId:String, x1Model:Float, y1Model:Float, x2Model:Float, y2Model:Float, offsetMm:Float);
  Paper(x1Paper:Float, y1Paper:Float, x2Paper:Float, y2Paper:Float, offsetMm:Float);
}

/**
 * Shared hover-reticle, 2-click snapped-dimension, section-cut, and detail-callout target resolution over
 * `materia.drawing.Sheet` and `materia.drawing.SheetSnap`. Used by both `MechanicalDrawingSession` and AEC `SheetView`.
 */
class SheetToolController {
  static function startViewportId(sheet:Null<Sheet>, targets:Array<SheetSnapTarget>,
      pendingStart:Null<{x:Float, y:Float}>):Null<String> {
    if (pendingStart == null) return null;
    final s0 = SheetSnap.nearest(targets, pendingStart.x, pendingStart.y, 7.0);
    if (s0 != null) return s0.viewId;
    final vp0 = sheet?.pick(pendingStart.x, pendingStart.y);
    return vp0 != null && vp0.transform != null ? vp0.id : null;
  }

  static function snapLabel(hit:SheetSnapTarget):String {
    return switch hit.kind {
      case "circle": 'Center ∅${formatNum(hit.radiusModel * 2.0)}';
      case "midpoint": "Midpoint";
      default: "Vertex";
    };
  }

  /** Resolve the live hover snap reticle for `mode` at `(paperX, paperY)`. */
  public static function resolveReticle(sheet:Null<Sheet>, targets:Array<SheetSnapTarget>, mode:SheetAnnotationTool,
      paperX:Float, paperY:Float, ?pendingStart:{x:Float, y:Float}, ?detailLabel:String):Null<PaperSnapReticle> {
    return switch mode {
      case SnappedDim:
        final startViewId = startViewportId(sheet, targets, pendingStart);
        final hit = (startViewId != null ? SheetSnap.nearest(targets, paperX, paperY, 7.0, startViewId) : null)
          ?? SheetSnap.nearest(targets, paperX, paperY, 7.0);
        if (hit == null) null else {
          kind: hit.kind,
          paperX: hit.paperX,
          paperY: hit.paperY,
          label: snapLabel(hit)
        };
      case SectionCut:
        final startViewId = startViewportId(sheet, targets, pendingStart);
        final picked = sheet?.pick(paperX, paperY);
        if (startViewId != null && picked != null && picked.id != startViewId) return null;
        final hit = startViewId != null
          ? SheetSnap.nearest(targets, paperX, paperY, 7.0, startViewId)
          : SheetSnap.nearest(targets, paperX, paperY, 7.0);
        if (hit != null && (sheet == null || sheet.viewportById(hit.viewId)?.transform != null)) {
          {kind: hit.kind, paperX: hit.paperX, paperY: hit.paperY, label: snapLabel(hit)};
        } else if (picked != null && picked.transform != null && (startViewId == null || picked.id == startViewId)) {
          {kind: "point", paperX: paperX, paperY: paperY,
            label: pendingStart == null ? "Section start" : "Section end"};
        } else {
          null;
        }
      case Diameter:
        final hit = SheetSnap.nearestCircle(targets, paperX, paperY, 10.0);
        if (hit == null) null else {
          kind: "circle",
          paperX: hit.paperX,
          paperY: hit.paperY,
          label: '∅${formatNum(hit.radiusModel * 2.0)} mm'
        };
      case Detail:
        final label = detailLabel ?? "Detail crop";
        final picked = sheet?.pick(paperX, paperY);
        if (picked != null && picked.transform != null) {
          final snap = SheetSnap.nearest(targets, paperX, paperY, 5.0, picked.id);
          if (snap != null) {
            {kind: "detail", paperX: snap.paperX, paperY: snap.paperY, label: label};
          } else {
            {kind: "detail", paperX: paperX, paperY: paperY, label: label};
          }
        } else {
          final snap = SheetSnap.nearest(targets, paperX, paperY, 5.0);
          final vp = snap == null ? null : sheet?.viewportById(snap.viewId);
          if (snap != null && vp != null && vp.transform != null) {
            {kind: "detail", paperX: snap.paperX, paperY: snap.paperY, label: label};
          } else {
            null;
          }
        }
      case Select | Balloon | Gdt:
        null;
    };
  }

  /**
   * Snap both paper points against `targets`; when both resolve inside the same viewport with
   * `vp.transform != null`, returns an associative model-space `Assoc(...)`, otherwise `Paper(...)`.
   */
  public static function resolveSnappedDim(sheet:Null<Sheet>, targets:Array<SheetSnapTarget>, x1Paper:Float,
      y1Paper:Float, x2Paper:Float, y2Paper:Float, offsetMm:Float = 8.0):SnappedDimResolution {
    final s1 = SheetSnap.nearest(targets, x1Paper, y1Paper, 7.0);
    final s2Same = s1 == null ? null : SheetSnap.nearest(targets, x2Paper, y2Paper, 7.0, s1.viewId);
    final s2 = s2Same ?? SheetSnap.nearest(targets, x2Paper, y2Paper, 7.0);
    final sx1 = s1 != null ? s1.paperX : x1Paper;
    final sy1 = s1 != null ? s1.paperY : y1Paper;
    final sx2 = s2 != null ? s2.paperX : x2Paper;
    final sy2 = s2 != null ? s2.paperY : y2Paper;

    if (s1 != null && s2 != null && s1.viewId == s2.viewId) {
      final vp = sheet?.viewportById(s1.viewId);
      if (sheet == null || (vp != null && vp.transform != null)) {
        return Assoc(s1.viewId, s1.modelX, s1.modelY, s2.modelX, s2.modelY, offsetMm);
      }
    }

    if (sheet != null) {
      final vp1 = s1 != null ? sheet.viewportById(s1.viewId) : sheet.pick(sx1, sy1);
      final vp2 = s2 != null ? sheet.viewportById(s2.viewId) : sheet.pick(sx2, sy2);
      if (vp1 != null && vp2 != null && vp1.id == vp2.id && vp1.transform != null) {
        final m1 = s1 != null && s1.viewId == vp1.id ? {x: s1.modelX, y: s1.modelY} : vp1.paperToModel(sx1, sy1);
        final m2 = s2 != null && s2.viewId == vp2.id ? {x: s2.modelX, y: s2.modelY} : vp2.paperToModel(sx2, sy2);
        if (m1 != null && m2 != null) {
          return Assoc(vp1.id, m1.x, m1.y, m2.x, m2.y, offsetMm);
        }
      }
    }

    return Paper(sx1, sy1, sx2, sy2, offsetMm);
  }

  /**
   * Resolve a 2-click ISO 128-40 section cut line on `sheet`.
   * Snaps both endpoints against `targets`, verifies both lie inside the same scaled viewport,
   * converts to model millimetres, requires endpoints to be at least 10 mm apart, and computes
   * the unit perpendicular `lookDir` rotated +90° CCW from `(dx, dy)` in model XY.
   */
  public static function resolveSectionCut(sheet:Null<Sheet>, targets:Array<SheetSnapTarget>, x1Paper:Float,
      y1Paper:Float, x2Paper:Float, y2Paper:Float):Null<{
        viewId:String,
        x1Model:Float,
        y1Model:Float,
        x2Model:Float,
        y2Model:Float,
        lookX:Float,
        lookY:Float
      }> {
    if (sheet == null) return null;
    final picked1 = sheet.pick(x1Paper, y1Paper);
    final s1Picked = picked1 != null && picked1.transform != null
      ? SheetSnap.nearest(targets, x1Paper, y1Paper, 7.0, picked1.id) : null;
    final s1 = s1Picked ?? SheetSnap.nearest(targets, x1Paper, y1Paper, 7.0);
    final vp1 = s1 != null ? sheet.viewportById(s1.viewId) : picked1;
    if (vp1 == null || vp1.transform == null) return null;

    final picked2 = sheet.pick(x2Paper, y2Paper);
    if (picked2 != null && picked2.id != vp1.id) return null;
    final s2 = SheetSnap.nearest(targets, x2Paper, y2Paper, 7.0, vp1.id);
    if (picked2 == null && s2 == null) return null;

    final m1 = s1 != null && s1.viewId == vp1.id ? {x: s1.modelX, y: s1.modelY} : vp1.paperToModel(x1Paper, y1Paper);
    final m2 = s2 != null && s2.viewId == vp1.id ? {x: s2.modelX, y: s2.modelY} : vp1.paperToModel(x2Paper, y2Paper);
    if (m1 == null || m2 == null) return null;

    final dx = m2.x - m1.x;
    final dy = m2.y - m1.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (!len.isFinite() || len < 10.0) return null;

    final rawLookX = -dy / len;
    final rawLookY = dx / len;
    return {
      viewId: vp1.id,
      x1Model: m1.x,
      y1Model: m1.y,
      x2Model: m2.x,
      y2Model: m2.y,
      lookX: Math.abs(rawLookX) < 1e-12 ? 0.0 : rawLookX,
      lookY: Math.abs(rawLookY) < 1e-12 ? 0.0 : rawLookY
    };
  }

  /**
   * Resolve a detail-callout target on `sheet`: snaps to nearby geometry inside a scaled viewport
   * or falls back to the viewport under `(paperX, paperY)` with `vp.transform != null`.
   */
  public static function resolveDetailTarget(sheet:Null<Sheet>, targets:Array<SheetSnapTarget>, paperX:Float,
      paperY:Float):Null<{
        viewId:String,
        cxModel:Float,
        cyModel:Float
      }> {
    if (sheet == null) return null;
    final picked = sheet.pick(paperX, paperY);
    if (picked != null && picked.transform != null) {
      final snap = SheetSnap.nearest(targets, paperX, paperY, 5.0, picked.id);
      if (snap != null) return {viewId: picked.id, cxModel: snap.modelX, cyModel: snap.modelY};
      final modelPt = picked.paperToModel(paperX, paperY);
      return modelPt == null ? null : {viewId: picked.id, cxModel: modelPt.x, cyModel: modelPt.y};
    }
    final snap = SheetSnap.nearest(targets, paperX, paperY, 5.0);
    if (snap != null) {
      final vp = sheet.viewportById(snap.viewId);
      if (vp != null && vp.transform != null) {
        return {viewId: vp.id, cxModel: snap.modelX, cyModel: snap.modelY};
      }
    }
    return null;
  }

  static function formatNum(v:Float):String {
    final r = v.roundTo(1);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
