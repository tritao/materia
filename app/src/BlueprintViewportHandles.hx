package app;

import app.BlueprintJointGizmo.JointGizmoHandle;
import app.BlueprintPortSnapTool.PortMarker3D;
import app.ViewportParameters.ViewportDraft;
import app.drawing.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;

private enum BlueprintDragMode {
  None;
  PortClick;
  JointSlide(camera:PerspectiveCamera, width:Float, height:Float, startX:Float, startY:Float);
}

/**
 * Live 3D viewport overlay & pointer adapter bridging `BlueprintPortSnapTool`,
 * `BlueprintJointGizmo`, and `BlueprintIntegrityOverlay` into `EditorPerspectiveViewport`.
 */
class BlueprintViewportHandles implements ViewportParameters implements ViewportDraft implements std.Disposable {
  final session:ProjectDocumentSession;
  final blueprint:BlueprintAssemblySession;
  final surface = new DrawingSurface();
  var dragMode:BlueprintDragMode = None;

  public function new(session:ProjectDocumentSession, blueprint:BlueprintAssemblySession) {
    this.session = session;
    this.blueprint = blueprint;
  }

  public function key():String {
    return blueprint.revision + ":" + blueprint.jointPreviewRevision + ":" + blueprint.integrityRevision + ":"
      + blueprint.authoringToolRevision + ":" + blueprint.portSnapTool.revision + ":"
      + blueprint.jointGizmo.revision + ":" + blueprint.integrityOverlay.revision;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    if (session.blueprintAssembly != blueprint || blueprint.closed) return;
    surface.beginPaint();
    paintIntegrityOverlay(canvas, fonts, camera, width, height);
    paintJointGizmos(canvas, fonts, camera, width, height);
    if (blueprint.portSnapTool.active) paintPortMarkers(canvas, fonts, camera, width, height);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    if (session.blueprintAssembly != blueprint || blueprint.closed) return false;
    final ray = camera.screenRay(x, y, width, height);
    final origin = [ray.originX, ray.originY, ray.originZ];
    final dir = [ray.directionX, ray.directionY, ray.directionZ];
    final pickRadius = Math.max(0.03, camera.distance * 0.045);

    if (blueprint.portSnapTool.active) {
      _ = blueprint.portSnapTool.clickRay(origin, dir, pickRadius);
      dragMode = PortClick;
      return true;
    }

    final handle = blueprint.jointGizmo.beginDragAtRay(origin, dir, Math.max(0.04, pickRadius));
    if (handle != null) {
      dragMode = JointSlide(camera, width, height, x, y);
      return true;
    }
    return false;
  }

  public function move(dx:Float, dy:Float):Void {
    if (dragMode is JointSlide(camera, width, height, startX, startY)) {
      final ray = camera.screenRay(startX + dx, startY + dy, width, height);
      _ = blueprint.jointGizmo.updateDrag([ray.originX, ray.originY, ray.originZ],
        [ray.directionX, ray.directionY, ray.directionZ]);
    }
  }

  public function finish(commit:Bool):Void {
    if (dragMode is JointSlide(_, _, _, _, _)) {
      if (commit) blueprint.jointGizmo.endDrag();
      else _ = blueprint.jointGizmo.cancelDrag();
    }
    dragMode = None;
  }

  public function preparePreview():Bool return false;
  public function previewKey():String return "";
  public function applyPreview(view:nativekit.scene.SceneView):Void _ = view;
  public function previewBounds():Null<Array<Float>> return null;

  public function cancelDraft():Bool {
    if (blueprint.portSnapTool.active) {
      blueprint.portSnapTool.cancel();
      return true;
    }
    if (blueprint.jointGizmo.isDragging()) {
      _ = blueprint.jointGizmo.cancelDrag();
      dragMode = None;
      return true;
    }
    return false;
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }

  function paintPortMarkers(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final arrowLen = Math.max(0.025, camera.distance * 0.04);
    for (marker in blueprint.portSnapTool.portMarkers()) {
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
      final line = new PathBuilder().moveTo(at.x, at.y).lineTo(tip.x, tip.y).build();
      canvas.strokeTransient(line, color, marker.role == Source ? 3.0 : 2.0);
    }
    final radius = marker.role == Source ? 6.0 : 4.5;
    canvas.fillRoundedRect(new Rect(at.x - radius, at.y - radius, radius * 2.0, radius * 2.0), radius, color);
    if (marker.role != Incompatible) {
      surface.label(canvas, fonts, marker.ref, at.x + 8.0, at.y - 10.0, 180.0, Color.rgba(0.95, 0.97, 1.0, 1.0), 11.0);
    }
  }

  function paintJointGizmos(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (handle in blueprint.jointGizmo.gizmoHandles()) {
      paintOneJointHandle(canvas, fonts, camera, width, height, handle);
    }
  }

  function paintOneJointHandle(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, handle:JointGizmoHandle):Void {
    final color = handle.isActive ? Color.rgba(1.0, 0.58, 0.08, 1.0) : Color.rgba(0.94, 0.48, 0.10, 0.9);
    if (handle.kind == "prismatic") {
      final seg = camera.projectSegment(handle.trackStart[0], handle.trackStart[1], handle.trackStart[2],
        handle.trackEnd[0], handle.trackEnd[1], handle.trackEnd[2], width, height);
      if (seg != null) {
        final track = new PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build();
        canvas.strokeTransient(track, color, handle.isActive ? 4.0 : 2.5);
      }
      final grip = camera.project(handle.handlePosition[0], handle.handlePosition[1], handle.handlePosition[2],
        width, height);
      if (grip != null) {
        canvas.fillRoundedRect(new Rect(grip.x - 5.0, grip.y - 5.0, 10.0, 10.0), 5.0, color);
        if (handle.isActive) {
          final text = '${handle.label}: ${Math.round(handle.previewValue * 10.0) / 10.0} ${handle.unit}';
          surface.label(canvas, fonts, text, grip.x + 10.0, grip.y - 12.0, 190.0,
            Color.rgba(1.0, 1.0, 1.0, 1.0), 12.0);
        }
      }
      return;
    }

    final ring = new PathBuilder();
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
      final text = '${handle.label}: ${Math.round(handle.previewValue * 10.0) / 10.0} ${handle.unit}';
      surface.label(canvas, fonts, text, pivotPt.x + 10.0, pivotPt.y - 12.0, 190.0,
        Color.rgba(1.0, 1.0, 1.0, 1.0), 12.0);
    }
  }

  function paintIntegrityOverlay(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final overlay = blueprint.integrityOverlay;
    if (!overlay.enabled || !overlay.active) return;

    final clashColor = Color.rgba(0.95, 0.20, 0.18, 0.95);
    for (clash in overlay.clashPairs) {
      final seg = camera.projectSegment(clash.pointA[0], clash.pointA[1], clash.pointA[2], clash.pointB[0],
        clash.pointB[1], clash.pointB[2], width, height);
      if (seg == null) continue;
      canvas.strokeTransient(new PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        clashColor, 2.5);
      canvas.fillRect(new Rect(seg[0].x - 3.0, seg[0].y - 3.0, 6.0, 6.0), clashColor);
      canvas.fillRect(new Rect(seg[1].x - 3.0, seg[1].y - 3.0, 6.0, 6.0), clashColor);
    }

    final gapColor = Color.rgba(0.98, 0.66, 0.16, 0.95);
    for (link in overlay.floatingMateLinks) {
      final seg = camera.projectSegment(link.fromPoint[0], link.fromPoint[1], link.fromPoint[2], link.toPoint[0],
        link.toPoint[1], link.toPoint[2], width, height);
      if (seg == null) continue;
      canvas.strokeTransient(new PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        gapColor, 2.5);
      canvas.fillRect(new Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), gapColor);
      canvas.fillRect(new Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), gapColor);
      final midX = (seg[0].x + seg[1].x) * 0.5;
      final midY = (seg[0].y + seg[1].y) * 0.5;
      final gapText = '${Math.round(link.gapMm * 10.0) / 10.0} mm gap';
      surface.label(canvas, fonts, gapText, midX + 6.0, midY - 10.0, 120.0, gapColor, 11.0);
    }
  }
}
