package materia.framing.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.arch.Plan;
import materia.bim.ui.ArchitectureSession;
import materia.framing.authoring.SteelEdit;

private typedef StudGrip = {
  id:String, host:String, member:String, end:String, initial:Int,
  x:Float, y:Float, z:Float, vertical:Bool, px:Float, py:Float,
  camera:PerspectiveCamera, width:Float, height:Float
}

private class StudDrag {
  public var preview:Plan;
  public var value:Int;
  public var valid:Bool;

  public function new(public final grip:StudGrip, public final base:Plan, public final revision:Int) {
    this.preview = base;
    this.value = grip.initial;
    this.valid = true;
  }
}

/** Project the pointer onto the baseline through the stud centre. All positions
    are measured from the untrimmed wall start, as in the layout inspector. */
class StudHandles implements ViewportParameters implements std.Disposable {
  final surface = DrawingSurface();
  var drag:Null<StudDrag>;

  public function new(final state:ArchitectureSession, final scene:SceneSurface, final bench:LgsWorkbench) {}

  public function key():String {
    if (bench.currentPreview(state) != null) return "preview-" + bench.previewRevision;
    if (!bench.active() || state.draft != state.accepted) return "";
    return bench.inspection == "Off" ? scene.selectedId : bench.inspection + "-" + bench.previewRevision + "-"
      + state.revision() + "-" + scene.selectedId;
  }

  function selected(camera:PerspectiveCamera, width:Float, height:Float):Null<StudGrip> {
    if (bench.inspection != "Off") return null;
    final id = key();
    if (!id.contains(":derived:") || !scene.isVisible(id)) return null;
    final item = scene.sceneObject(id);
    final frame = FramingBimCapability.resolved(state.geometry);
    if (item == null || frame == null) return null;
    final host = materia.bim.ui.ArchitectureGeometry.sourceId(id);
    final run = frame.walls.find(r -> r.wall.id == host);
    if (run == null) return null;
    final entry = run.schedule.find(e -> id == "hxon:" + host + ":derived:" + e.member.component.id);
    if (entry == null || entry.member.role != "stud" || entry.member.bayEnd == "") return null;
    final at = camera.project(item.x, item.y, item.z, width, height);
    if (at == null || at.x < 0 || at.x > width || at.y < 0 || at.y > height) return null;
    final m = entry.member;
    final grip:StudGrip = {
      id: id,
      host: host,
      member: m.component.id,
      end: m.bayEnd,
      initial: Math.round(m.component.along + run.wall.startTrim),
      vertical: run.wall.vertical,
      x: item.x,
      y: item.y,
      z: item.z,
      px: at.x,
      py: at.y,
      camera: camera,
      width: width,
      height: height
    };
    return displacement(grip, 0, 0) == null ? null : grip;
  }

  // Closest point between a camera ray and the wall axis. Avoid end-on views.
  static function displacement(g:StudGrip, dx:Float, dy:Float):Null<Float> {
    final ray = g.camera.screenRay(g.px + dx, g.py + dy, g.width, g.height);
    final across = g.vertical ? ray.directionX : ray.directionY;
    final along = g.vertical ? ray.directionY : ray.directionX;
    final crossDistance = g.vertical ? g.x - ray.originX : g.y - ray.originY;
    final denominator = across * across + ray.directionZ * ray.directionZ;
    if (denominator < 0.0025) return null;
    final t = (crossDistance * across + (g.z - ray.originZ) * ray.directionZ) / denominator;
    if (t <= 0) return null;
    return 1000 * ((g.vertical ? ray.originY - g.y : ray.originX - g.x) + t * along);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final g = selected(camera, width, height);
    if (g == null || Math.abs(x - g.px) > 47 || Math.abs(y - g.py) > 14) return false;
    drag = StudDrag(g, state.plan, camera.revision);
    return true;
  }

  function current(d:StudDrag):Bool return state.plan == d.base && key() == d.grip.id
    && scene.isVisible(d.grip.id) && d.revision == d.grip.camera.revision;

  public function move(dx:Float, dy:Float):Void {
    final d = drag;
    if (d == null || !current(d)) return;
    final g = d.grip;
    final delta = displacement(g, dx, dy);
    if (delta == null || Math.abs(delta) > 10000000) {
      d.valid = false;
      state.reportPreviewError("Orbit the view to see the stud's travel.");
      return;
    }
    final value = Math.abs(delta) < 12.5 ? g.initial : Math.round((g.initial + delta) / 25) * 25;
    if (d.value == value && d.valid) return;
    d.value = value;
    d.valid = false;
    final result:Result<Plan, String> = value == g.initial ? Ok(d.base) : SteelEdit.move(d.base, g.host, g.member,
      g.end, value);
    switch result {
      case Err(problem): state.reportPreviewError(problem);
      case Ok(candidate):
        if (state.previewGeometry(candidate)) {
          d.preview = candidate;
          d.valid = true;
        }
    }
  }

  public function finish(commit:Bool):Void {
    final d = drag;
    drag = null;
    if (d == null || state.plan != d.base) return;
    if (commit && current(d) && d.valid && d.preview != d.base && state.create(Ok(d.preview))) return;
    if (d.preview != d.base) state.previewGeometry(d.base, commit && !d.valid);
    else if (!commit && !d.valid) state.reportPreviewError("");
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final layout = bench.currentPreview(state);
    if (layout != null) {
      final matrix = camera.viewProjection(width / Math.max(1.0, height));
      final path = PathBuilder();
      final conflicts = PathBuilder();
      var visible = false;
      var blocked = false;
      final affected:Map<String, Bool> = [];
      for (hit in layout.clashes) {
        for (part in [hit.a, hit.b]) affected.set(part.host + "/" + part.member, true);
      }
      for (run in layout.frame.walls) {
        final w = run.wall;
        if (!layout.changed.exists(w.id) && layout.clashes.length == 0) continue;
        final base = run.storey.elevation;
        for (entry in run.schedule) {
          final m = entry.member;
          final c = m.component;
          final strap = m.strap;
          final conflict = affected.exists(w.id + "/" + c.id);
          if (!conflict && !layout.changed.exists(w.id)) continue;
          final horizontal = c.section?.horizontal ?? (c.width > c.height);
          final x0 = if (strap != null) strap.along(0) else if (m.trackSlope != 0) m.flangeX(0) else if (horizontal)
            c.along else m.centerX();
          final x1 = if (strap != null) strap.along(m.length) else if (m.trackSlope != 0) m.flangeX(m.length)
            else if (horizontal) c.along + c.width else m.centerX();
          final z0 = if (strap != null) strap.height(0) else if (m.trackSlope != 0) m.flangeZ(0) else if (horizontal)
            m.centerZ() else c.base;
          final z1 = if (strap != null) strap.height(m.length) else if (m.trackSlope != 0) m.flangeZ(m.length)
            else if (horizontal) m.centerZ() else c.base + c.height;
          final segment = camera.projectSegmentWithMatrix(matrix, {
            x0: (w.vertical ? w.x - c.offset : w.left() + x0) / 1000,
            y0: (w.vertical ? w.bottom() + x0 : w.y + c.offset) / 1000,
            z0: (base + z0) / 1000,
            x1: (w.vertical ? w.x - c.offset : w.left() + x1) / 1000,
            y1: (w.vertical ? w.bottom() + x1 : w.y + c.offset) / 1000,
            z1: (base + z1) / 1000
          }, width, height);
          if (segment == null) continue;
          final lines = conflict ? conflicts : path;
          lines.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
          if (conflict) blocked = true;
          else visible = true;
        }
      }
      final audit = layout.audit;
      function drawMembers(id:String, schedule:Array<materia.framing.FramingMachining.MemberSchedule>):Void {
        for (entry in schedule) {
          final axis = audit.memberAxis(id + "/" + entry.member.component.id);
          if (axis.length != 2) continue;
          final a = axis[0];
          final b = axis[1];
          final segment = camera.projectSegmentWithMatrix(matrix, {
            x0: a.x / 1000,
            y0: a.y / 1000,
            z0: a.z / 1000,
            x1: b.x / 1000,
            y1: b.y / 1000,
            z1: b.z / 1000
          }, width, height);
          if (segment == null) continue;
          path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
          visible = true;
        }
      }
      for (floor in layout.frame.floors) {
        if (layout.supports.floors.contains(floor.panel.id))
          drawMembers(floor.panel.id, floor.schedule);
      }
      for (unit in layout.frame.cassettes) {
        if (layout.supports.roofs.contains(unit.roof.spec.id))
          drawMembers(unit.id, unit.schedule);
      }
      if (visible) canvas.strokeTransient(path.build(), Color.rgba(0.01, 0.65, 0.59, 1), 1.6);
      if (blocked) canvas.strokeTransient(conflicts.build(), Color.rgba(0.9, 0.15, 0.10, 1), 3);
      final markers = PathBuilder();
      var marked = false;
      for (anchor in layout.anchors) {
        final pt = camera.project(anchor.x / 1000, anchor.y / 1000, anchor.run.storey.elevation / 1000, width, height);
        if (pt == null) continue;
        markers.moveTo(pt.x - 4, pt.y).lineTo(pt.x + 4, pt.y);
        markers.moveTo(pt.x, pt.y - 4).lineTo(pt.x, pt.y + 4);
        marked = true;
      }
      for (seat in layout.bearings) {
        final pt = camera.project(seat.x / 1000, seat.y / 1000, seat.z / 1000, width, height);
        if (pt == null) continue;
        markers.moveTo(pt.x - 4, pt.y - 4).lineTo(pt.x + 4, pt.y + 4);
        markers.moveTo(pt.x - 4, pt.y + 4).lineTo(pt.x + 4, pt.y - 4);
        marked = true;
      }
      for (unit in layout.frame.cassettes) {
        if (layout.supports.roofs.contains(unit.roof.spec.id)) {
          for (pin in unit.rivets) {
            if (!pin.id.endsWith("/foot") && !pin.id.endsWith("/wall")) continue;
            final point = audit.fixingPoint(pin.id);
            if (point == null) continue;
            final pt = camera.project(point.x / 1000, point.y / 1000, point.z / 1000, width, height);
            if (pt == null) continue;
            markers.moveTo(pt.x - 4, pt.y - 4).lineTo(pt.x + 4, pt.y + 4);
            markers.moveTo(pt.x - 4, pt.y + 4).lineTo(pt.x + 4, pt.y - 4);
            marked = true;
          }
        }
      }
      if (marked) canvas.strokeTransient(markers.build(), Color.rgba(1, 0.56, 0.06, 1), 2.5);
      final selectedIssue = bench.highlight;
      for (review in layout.supports.reviews) {
        final d = review.diagnostic;
        if (d != null && selectedIssue?.diagnostic != d)
          ConnectionFocus.rim(d).paint(audit, canvas, camera, width, height, false);
      }
      selectedIssue?.paint(audit, canvas, camera, width, height, true);
      return;
    }
    if (bench.inspection != "Off") {
      final overlay = bench.overlay(state);
      if (overlay != null) {
        overlay.paint(scene, canvas, camera, width, height, bench.inspection == "Issues");
        if (bench.inspection == "Issues" && overlay.selectedFloor != "") {
          final floor = overlay.floorFocus();
          floor?.paint(overlay.audit, canvas, camera, width, height, true);
        }
      }
      return;
    }
    final d = drag;
    if (d != null && !current(d)) return;
    final g = d?.grip ?? selected(camera, width, height);
    if (g == null) return;
    final value = d?.value ?? g.initial;
    final offset = (value - g.initial) / 1000;
    final at = camera.project(g.x + (g.vertical ? 0 : offset), g.y + (g.vertical ? offset : 0), g.z, width, height);
    if (at == null) return;
    final ink = if (d == null) Color.rgba(0.10, 0.19, 0.31, 1) else if (d.valid) Color.rgba(0.06, 0.34, 0.8,
      1) else Color.rgba(0.72, 0.12, 0.1, 1);
    surface.beginPaint();
    if (d != null) {
      final line = PathBuilder();
      line.moveTo(g.px, g.py).lineTo(at.x, at.y);
      canvas.strokeTransient(line.build(), ink, 2);
      canvas.fillRoundedRect(Rect(g.px - 3, g.py - 3, 6, 6), 3, ink);
    }
    canvas.fillRoundedRect(Rect(at.x - 47, at.y - 14, 94, 28), 7, ink);
    surface.label(canvas, fonts, "↔ " + value + " mm", {
      cx: at.x,
      cy: at.y,
      max: 90,
      color: Color.rgba(1, 1, 1, 1),
      size: 13
    });
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }
}
