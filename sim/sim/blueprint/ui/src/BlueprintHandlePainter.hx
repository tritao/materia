package materia.sim.blueprint.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.ui.PerspectiveCamera;
import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPose;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferenceKind;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.CouplingArcVisual;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.InferredDofVisual;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.IntegrityIssueKind;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthKind;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import materia.sim.blueprint.ui.BlueprintJointGizmo.JointGizmoHandle;
import materia.sim.blueprint.ui.BlueprintMateTypes.PortMarker3D;
import materia.sim.blueprint.ui.BlueprintOccurrenceSolids.BoundsMm;
import materia.sim.blueprint.ui.BlueprintViewportHandles.DimensionHandle3D;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.Vec3;

/**
 * Draws what `BlueprintViewportHandles` lets the pointer work with, and the live state of the assembly around it, onto
 * the viewport's 2D canvas. It decides nothing: the handles say what is shown.
 */
class BlueprintHandlePainter implements std.Disposable {
  final surface = DrawingSurface();

  public function new(@:borrowed final blueprint:BlueprintAssemblySession, final solids:BlueprintOccurrenceSolids) {}

  public function begin():Void surface.beginPaint();

  public function dispose():Void surface.dispose();

  /** The cue of a snapped copy gesture. */
  public function paintInference(cue:InferenceResult, canvas:Canvas, fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float, height:Float):Void
    ViewportInferenceOverlay.paint(canvas, surface, fonts, camera, width, height, cue);

  public function paintFastPreviewHud(canvas:Canvas, fonts:Null<FontCollection>, width:Float, height:Float,
      readout:Null<String>):Void
    ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, readout);

  /** The edited part's bounds and axes in its place, with the inference of a face being pulled. */
  public function paintInContextEdit(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final edit = blueprint.inContextEdit;
    final id = edit.occurrenceId;
    if (id == null) return;
    final bounds = solids.boundsMm(id);
    final size = Vec3(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY, bounds.maxZ - bounds.minZ).length();
    final frame = PathBuilder();
    addBoxEdges(frame, BlueprintPose.fromTransform3(edit.worldPose), bounds, camera, width, height);
    canvas.strokeTransient(frame.build(), Color.rgba(0.24, 0.78, 0.98, 0.45), 1.2);
    final from = edit.worldMetres(Vec3.zero());
    for (axis in 0...3) {
      final to = edit.worldMetres(SpatialInference3D.worldAxis(axis).scale(size * 0.3));
      final seg = camera.projectSegment({
        x0: from.x,
        y0: from.y,
        z0: from.z,
        x1: to.x,
        y1: to.y,
        z1: to.z
      }, width, height);
      if (seg == null) continue;
      canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        axisColor(axis, false), 2.0);
    }
    if (fonts != null) edit.sketch?.paint(canvas, fonts, camera, width, height);
    if (!edit.isPulling()) return;
    final cue = edit.pullInference();
    if (cue != null) ViewportInferenceOverlay.paintDrag(canvas, surface, fonts, camera, width, height, cue);
    ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, edit.pullText());
  }

  /** Each instance's bounding box as wire edges, with `text` beside the last one. */
  public function paintPatternGhosts(draft:BlueprintPatternDraft, text:String, canvas:Canvas,
      fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float, height:Float):Void {
    final ghosts = draft.ghosts();
    if (ghosts.length == 0) return;
    final bounds = solids.boundsMm(draft.sourceId);
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final color = Color.rgba(0.24, 0.78, 0.98, 0.90);
    final path = PathBuilder();
    for (ghost in ghosts) addBoxEdges(path, ghost.pose, bounds, camera, width, height);
    canvas.strokeTransient(path.build(), color, 1.8);
    final last = ghosts[ghosts.length - 1].pose;
    final at = camera.project(last.ox * scale, last.oy * scale, last.oz * scale, width, height);
    if (at == null) return;
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: at.x,
      cy: at.y + 20.0,
      viewportWidth: width,
      viewportHeight: height,
      text: text,
      bgColor: Color.rgba(0.12, 0.15, 0.20, 0.86),
      borderColor: color
    });
  }

  /** Append the twelve projected edges of `bounds` (mm) placed at `pose`. */
  static function addBoxEdges(path:PathBuilder, pose:BlueprintPose, bounds:BoundsMm, camera:PerspectiveCamera,
      width:Float, height:Float):Void {
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    // Corner `i` takes the maximum along X, Y and Z for bits 1, 2 and 4.
    final corners = [
      for (i in 0...8) pose.transformPoint(i & 1 != 0 ? bounds.maxX : bounds.minX,
        i & 2 != 0 ? bounds.maxY : bounds.minY, i & 4 != 0 ? bounds.maxZ : bounds.minZ)
    ];
    for (i in 0...8) {
      for (bit in [1, 2, 4]) {
        if (i & bit != 0) continue;
        final a = corners[i];
        final b = corners[i | bit];
        final seg = camera.projectSegment({
          x0: a.x * scale,
          y0: a.y * scale,
          z0: a.z * scale,
          x1: b.x * scale,
          y1: b.y * scale,
          z1: b.z * scale
        }, width, height);
        if (seg != null) path.moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y);
      }
    }
  }

  public function paintDimensionHandles(handles:Array<DimensionHandle3D>, canvas:Canvas, fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    if (handles.length == 0) return;

    final pillBg = Color.rgba(0.08, 0.11, 0.17, 0.88);
    final haloColor = Color.rgba(1.0, 1.0, 1.0, 0.35);

    for (handle in handles) {
      final p0 = camera.project(handle.anchorWorldM[0], handle.anchorWorldM[1], handle.anchorWorldM[2], width, height);
      final p1 = camera.project(handle.tipWorldM[0], handle.tipWorldM[1], handle.tipWorldM[2], width, height);
      if (p0 == null || p1 == null) continue;

      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (len < 6.0) continue;

      final ux = dx / len;
      final uy = dy / len;
      final emphasized = handle.isActive || handle.isHovered;
      final color = axisColor(handle.axisIndex, emphasized);

      ViewportHandleGizmo.paintArrow(canvas, p0.x, p0.y, p1.x, p1.y, {
        color: color,
        emphasized: emphasized,
        haloColor: haloColor,
        whiteRingDot: true
      });

      final labelText = '${handle.paramName}: ${handle.formattedValue}';
      final pillW = Math.max(82.0, Math.min(210.0, 18.0 + labelText.codePointCount() * 6.8));
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: p1.x + ux * (pillW * 0.5 + 10.0),
        cy: p1.y + uy * 16.0,
        viewportWidth: width,
        viewportHeight: height,
        text: labelText,
        bgColor: pillBg,
        borderColor: emphasized ? color : null,
        minWidth: 82.0,
        maxWidth: 210.0
      });
    }
  }

  static function axisColor(axisIndex:Int, emphasized:Bool):Color {
    return switch axisIndex {
      case 0: emphasized ? Color.rgba(1.0, 0.36, 0.32, 1.0) : Color.rgba(0.90, 0.22, 0.24, 0.96);
      case 1: emphasized ? Color.rgba(0.22, 0.88, 0.48, 1.0) : Color.rgba(0.10, 0.70, 0.36, 0.96);
      default: emphasized ? Color.rgba(0.36, 0.68, 1.0, 1.0) : Color.rgba(0.16, 0.50, 0.95, 0.96);
    };
  }

  public function paintPortMarkers(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final arrowLen = Math.max(0.025, camera.distance * 0.04);
    for (marker in blueprint.mateTool.portMarkers()) {
      paintOnePortMarker(canvas, fonts, camera, width, height, marker, arrowLen);
    }
  }

  function paintOnePortMarker(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, marker:PortMarker3D, arrowLen:Float):Void {
    final at = camera.project(marker.origin[0], marker.origin[1], marker.origin[2], width, height);
    if (at == null) return;
    final color = switch marker.role {
      case Source: Color.rgba(0.05, 0.72, 0.88, 1.0);
      case CompatibleTarget: Color.rgba(0.14, 0.78, 0.36, 1.0);
      case Incompatible: Color.rgba(0.55, 0.58, 0.64, 0.45);
      case Available: Color.rgba(0.18, 0.52, 0.95, 0.95);
    };
    final tip = camera.project(marker.origin[0] + marker.axisZ[0] * arrowLen,
      marker.origin[1] + marker.axisZ[1] * arrowLen, marker.origin[2] + marker.axisZ[2] * arrowLen, width, height);
    if (tip != null) {
      final line = PathBuilder().moveTo(at.x, at.y).lineTo(tip.x, tip.y).build();
      canvas.strokeTransient(line, color, marker.role == Source ? 3.0 : 2.0);
    }
    final radius = marker.role == Source ? 6.0 : 4.5;
    canvas.fillRoundedRect(Rect(at.x - radius, at.y - radius, radius * 2.0, radius * 2.0), radius, color);
    if (marker.role != Incompatible) {
      surface.label(canvas, fonts, marker.ref, {
        cx: at.x + 8.0,
        cy: at.y - 10.0,
        max: 180.0,
        color: Color.rgba(0.95, 0.97, 1.0, 1.0),
        size: 11.0
      });
    }
  }

  public function paintJointGizmos(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (handle in blueprint.jointGizmo.gizmoHandles()) {
      paintOneJointHandle(canvas, fonts, camera, width, height, handle);
    }
  }

  function paintOneJointHandle(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, handle:JointGizmoHandle):Void {
    final isClashing = blueprint.integrityOverlay.stateForOccurrence(handle.toOccurrence)?.kind
      == IntegrityIssueKind.Clash;
    final color = if (isClashing) {
      Color.rgba(0.96, 0.22, 0.20, 1.0);
    } else if (handle.isActive) {
      handle.isInferred ? Color.rgba(0.14, 0.92, 0.90, 1.0) : Color.rgba(1.0, 0.58, 0.08, 1.0);
    } else if (handle.isInferred) {
      Color.rgba(0.08, 0.80, 0.78, 0.94);
    } else {
      Color.rgba(0.94, 0.48, 0.10, 0.9);
    };
    if (handle.kind == "prismatic") {
      final seg = camera.projectSegment({
        x0: handle.trackStart[0],
        y0: handle.trackStart[1],
        z0: handle.trackStart[2],
        x1: handle.trackEnd[0],
        y1: handle.trackEnd[1],
        z1: handle.trackEnd[2]
      }, width, height);
      if (seg != null) {
        final track = PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build();
        canvas.strokeTransient(track, color, handle.isActive ? 4.0 : 2.5);
      }
      final grip = camera.project(handle.handlePosition[0], handle.handlePosition[1], handle.handlePosition[2],
        width, height);
      if (grip != null) {
        canvas.fillRoundedRect(Rect(grip.x - 5.0, grip.y - 5.0, 10.0, 10.0), 5.0, color);
        if (handle.isActive) {
          final text = '${handle.label}: ${handle.previewValue.roundTo(1)} ${handle.unit}';
          surface.label(canvas, fonts, text, {
            cx: grip.x + 10.0,
            cy: grip.y - 12.0,
            max: 190.0,
            color: Color.rgba(1.0, 1.0, 1.0, 1.0),
            size: 12.0
          });
        }
      }
      return;
    }

    final ring = PathBuilder();
    var started = false;
    final r = handle.ringRadiusM;
    for (i in 0...37) {
      final angle = i * Math.PI / 18.0;
      final ca = Math.cos(angle) * r;
      final sa = Math.sin(angle) * r;
      final px = handle.pivot[0] + handle.tangentU[0] * ca + handle.tangentV[0] * sa;
      final py = handle.pivot[1] + handle.tangentU[1] * ca + handle.tangentV[1] * sa;
      final pz = handle.pivot[2] + handle.tangentU[2] * ca + handle.tangentV[2] * sa;
      final pt = camera.project(px, py, pz, width, height);
      if (pt == null) {
        started = false;
        continue;
      }
      if (!started) {
        ring.moveTo(pt.x, pt.y);
        started = true;
      } else {
        ring.lineTo(pt.x, pt.y);
      }
    }
    if (started) canvas.strokeTransient(ring.build(), color, handle.isActive ? 4.0 : 2.5);
    final pivotPt = camera.project(handle.pivot[0], handle.pivot[1], handle.pivot[2], width, height);
    if (pivotPt != null && handle.isActive) {
      final text = '${handle.label}: ${handle.previewValue.roundTo(1)} ${handle.unit}';
      surface.label(canvas, fonts, text, {
        cx: pivotPt.x + 10.0,
        cy: pivotPt.y - 12.0,
        max: 190.0,
        color: Color.rgba(1.0, 1.0, 1.0, 1.0),
        size: 12.0
      });
    }
  }

  public function paintIntegrityOverlay(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera,
      width:Float,
      height:Float):Void {
    final overlay = blueprint.integrityOverlay;
    if (!overlay.enabled) return;

    if (overlay.active) {
      final clashColor = Color.rgba(0.95, 0.20, 0.18, 0.95);
      for (clash in overlay.clashPairs) {
        final seg = camera.projectSegment({
          x0: clash.pointA[0],
          y0: clash.pointA[1],
          z0: clash.pointA[2],
          x1: clash.pointB[0],
          y1: clash.pointB[1],
          z1: clash.pointB[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          clashColor, 2.5);
        canvas.fillRect(Rect(seg[0].x - 3.0, seg[0].y - 3.0, 6.0, 6.0), clashColor);
        canvas.fillRect(Rect(seg[1].x - 3.0, seg[1].y - 3.0, 6.0, 6.0), clashColor);
      }

      final gapColor = Color.rgba(0.98, 0.66, 0.16, 0.95);
      for (link in overlay.floatingMateLinks) {
        final seg = camera.projectSegment({
          x0: link.fromPoint[0],
          y0: link.fromPoint[1],
          z0: link.fromPoint[2],
          x1: link.toPoint[0],
          y1: link.toPoint[1],
          z1: link.toPoint[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          gapColor, 2.5);
        canvas.fillRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), gapColor);
        canvas.fillRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), gapColor);
        final midX = (seg[0].x + seg[1].x) * 0.5;
        final midY = (seg[0].y + seg[1].y) * 0.5;
        final gapText = '${link.gapMm.roundTo(1)} mm gap';
        surface.label(canvas, fonts, gapText, {
          cx: midX + 6.0,
          cy: midY - 10.0,
          max: 120.0,
          color: gapColor,
          size: 11.0
        });
      }

      for (pair in overlay.dragInterferencePairs) {
        final isCollision = pair.kind == DragInterferenceKind.Collision;
        final pairColor = isCollision ? clashColor : gapColor;
        final seg = camera.projectSegment({
          x0: pair.pointA[0],
          y0: pair.pointA[1],
          z0: pair.pointA[2],
          x1: pair.pointB[0],
          y1: pair.pointB[1],
          z1: pair.pointB[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          pairColor, isCollision ? 3.2 : 2.4);
        canvas.fillRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), pairColor);
        canvas.fillRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), pairColor);
        final midX = (seg[0].x + seg[1].x) * 0.5;
        final midY = (seg[0].y + seg[1].y) * 0.5;
        final label = isCollision ? 'Collision (${(-pair.distanceMm).roundTo(1)} mm)'
          : 'Clearance (${pair.distanceMm.roundTo(1)} mm)';
        surface.label(canvas, fonts, label, {
          cx: midX + 6.0,
          cy: midY - 10.0,
          max: 150.0,
          color: pairColor,
          size: 11.0
        });
      }
    }

    if (!overlay.hasConstraintOverlays()) return;

    for (dof in overlay.inferredDofVisuals) {
      paintInferredDofVisual(canvas, fonts, camera, width, height, dof);
    }
    for (arc in overlay.couplingArcs) {
      paintCouplingArcVisual(canvas, fonts, camera, width, height, arc);
    }
    for (item in overlay.impliedMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
    for (item in overlay.conflictingMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
    for (item in overlay.previewMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
  }

  function paintInferredDofVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, dof:InferredDofVisual):Void {
    final teal = Color.rgba(dof.colorRgb[0], dof.colorRgb[1], dof.colorRgb[2], 0.95);
    final arrowHalfM = Math.max(0.035, Math.min(0.12, camera.distance * 0.055));
    final tipPos = [
      dof.pivotM[0] + dof.axis[0] * arrowHalfM,
      dof.pivotM[1] + dof.axis[1] * arrowHalfM,
      dof.pivotM[2] + dof.axis[2] * arrowHalfM
    ];
    final tipNeg = [
      dof.pivotM[0] - dof.axis[0] * arrowHalfM,
      dof.pivotM[1] - dof.axis[1] * arrowHalfM,
      dof.pivotM[2] - dof.axis[2] * arrowHalfM
    ];
    final pCenter = camera.project(dof.pivotM[0], dof.pivotM[1], dof.pivotM[2], width, height);
    final pPos = camera.project(tipPos[0], tipPos[1], tipPos[2], width, height);
    final pNeg = camera.project(tipNeg[0], tipNeg[1], tipNeg[2], width, height);
    if (pCenter != null && pPos != null) {
      ViewportHandleGizmo.paintArrow(canvas, pCenter.x, pCenter.y, pPos.x, pPos.y, {
        color: teal,
        emphasized: false,
        whiteRingDot: false
      });
    }
    if (dof.kind == "prismatic" && pCenter != null && pNeg != null) {
      ViewportHandleGizmo.paintArrow(canvas, pCenter.x, pCenter.y, pNeg.x, pNeg.y, {
        color: teal,
        emphasized: false,
        whiteRingDot: false
      });
    }
    if (pPos != null) {
      final tag = dof.kind == "prismatic" ? 'DOF: ${dof.childOccurrence} Slide' : 'DOF: ${dof.childOccurrence} Spin';
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: pPos.x + 28.0,
        cy: pPos.y - 12.0,
        viewportWidth: width,
        viewportHeight: height,
        text: tag,
        bgColor: Color.rgba(0.05, 0.16, 0.18, 0.88),
        borderColor: teal,
        minWidth: 74.0,
        maxWidth: 180.0
      });
    }
  }

  function paintCouplingArcVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, arc:CouplingArcVisual):Void {
    final purple = Color.rgba(arc.colorRgb[0], arc.colorRgb[1], arc.colorRgb[2], 0.95);
    final path = PathBuilder();
    var started = false;
    final steps = 16;
    for (i in 0...(steps + 1)) {
      final t = i / steps;
      final mt = 1.0 - t;
      final wx = mt * mt * arc.driverPointM[0] + 2.0 * mt * t * arc.arcApexM[0] + t * t * arc.drivenPointM[0];
      final wy = mt * mt * arc.driverPointM[1] + 2.0 * mt * t * arc.arcApexM[1] + t * t * arc.drivenPointM[1];
      final wz = mt * mt * arc.driverPointM[2] + 2.0 * mt * t * arc.arcApexM[2] + t * t * arc.drivenPointM[2];
      final pt = camera.project(wx, wy, wz, width, height);
      if (pt == null) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(pt.x, pt.y);
        started = true;
      } else {
        path.lineTo(pt.x, pt.y);
      }
    }
    if (started) canvas.strokeTransient(path.build(), purple, 2.5);
    final p0 = camera.project(arc.driverPointM[0], arc.driverPointM[1], arc.driverPointM[2], width, height);
    final p1 = camera.project(arc.drivenPointM[0], arc.drivenPointM[1], arc.drivenPointM[2], width, height);
    final apexPt = camera.project(arc.arcApexM[0], arc.arcApexM[1], arc.arcApexM[2], width, height);
    if (p0 != null) canvas.fillRoundedRect(Rect(p0.x - 3.5, p0.y - 3.5, 7.0, 7.0), 3.5, purple);
    if (p1 != null) canvas.fillRoundedRect(Rect(p1.x - 3.5, p1.y - 3.5, 7.0, 7.0), 3.5, purple);
    if (apexPt != null) {
      final ratioText = BlueprintQuantityInput.formatNumber(arc.ratio, 2);
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: apexPt.x,
        cy: apexPt.y - 12.0,
        viewportWidth: width,
        viewportHeight: height,
        text: '${arc.label} (${ratioText}x)',
        bgColor: Color.rgba(0.14, 0.08, 0.22, 0.90),
        borderColor: purple,
        minWidth: 74.0,
        maxWidth: 190.0
      });
    }
  }

  function paintMateHealthVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, item:MateHealthVisual):Void {
    final color = Color.rgba(item.colorRgb[0], item.colorRgb[1], item.colorRgb[2], 0.96);
    final seg = camera.projectSegment({
      x0: item.fromPointM[0],
      y0: item.fromPointM[1],
      z0: item.fromPointM[2],
      x1: item.toPointM[0],
      y1: item.toPointM[1],
      z1: item.toPointM[2]
    }, width, height);
    if (seg != null) {
      canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        color, item.health == MateHealthKind.Conflicting ? 3.2 : 2.4);
      canvas.fillRoundedRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), 3.5, color);
      canvas.fillRoundedRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), 3.5, color);
    }
    final midPt = camera.project(item.midpointM[0], item.midpointM[1], item.midpointM[2], width, height);
    if (midPt != null) {
      final bg = item.health == MateHealthKind.Conflicting
        ? Color.rgba(0.26, 0.06, 0.06, 0.94)
        : Color.rgba(0.22, 0.15, 0.04, 0.92);
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: midPt.x,
        cy: midPt.y - 14.0,
        viewportWidth: width,
        viewportHeight: height,
        text: item.label,
        bgColor: bg,
        borderColor: color,
        minWidth: 80.0,
        maxWidth: 200.0
      });
    }
  }

  public function paintJointClashHud(status:{text:String, clashing:Bool}, canvas:Canvas, fonts:Null<FontCollection>,
      width:Float, height:Float):Void {
    final bg = status.clashing ? Color.rgba(0.24, 0.05, 0.06, 0.94) : Color.rgba(0.05, 0.19, 0.11, 0.92);
    final accent = status.clashing ? Color.rgba(0.96, 0.24, 0.22, 1.0) : Color.rgba(0.18, 0.84, 0.44, 1.0);
    final textColor = status.clashing ? Color.rgba(1.0, 0.92, 0.92, 1.0) : Color.rgba(0.92, 1.0, 0.95, 1.0);

    final pillW = Math.min(Math.max(88.0, width - 32.0), Math.max(92.0, 34.0 + status.text.codePointCount() * 7.2));
    final pillH = 28.0;
    final x = Math.max(16.0, Math.min(width - pillW - 16.0, (width - pillW) * 0.5));
    final y = Math.min(16.0, Math.max(8.0, height - pillH - 8.0));
    final rect = Rect(x, y, pillW, pillH);

    canvas.fillRoundedRect(rect, 6.0, bg);
    canvas.drawRectBorder(rect, 1.5, accent);
    canvas.fillRoundedRect(Rect(x + 10.0, y + 10.0, 8.0, 8.0), 4.0, accent);
    surface.label(canvas, fonts, status.text, {
      cx: x + pillW * 0.5 + 7.0,
      cy: y + 14.0,
      max: pillW - 26.0,
      color: textColor,
      size: 11.5
    });
  }
}
