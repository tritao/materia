package materia.framing.ui;

import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;

/** Snapshot per resolved model. Inspection never edits scene colours or visibility. */
class ConnectionOverlay {
  public final audit:ConnectionAudit;
  public final issues:Array<AuditFinding>;
  public var selectedFloor = "";
  var focusedFloor = "";
  var cachedFocus:Null<ConnectionFocus>;

  public function floorFocus():Null<ConnectionFocus> {
    if (focusedFloor == selectedFloor) return cachedFocus;
    focusedFloor = selectedFloor;
    cachedFocus = null;
    final run = frame.floors.find(f -> f.panel.id == selectedFloor);
    if (run == null || run.panel.latticePattern != "" || run.panel.floorFoundation > 0) return null;
    for (rim in ["start", "end"]) {
      if (run.storey.frameFixings.exists(s -> s.frame == selectedFloor && s.rim == rim)) continue;
      final targets = materia.framing.RimLayout.supports(frame, run, rim);
      final issue = materia.framing.RimDiagnostic.inspect(frame, run, rim, targets);
      if (issue != null) {
        cachedFocus = ConnectionFocus.rim(issue);
        break;
      }
      if (cachedFocus == null) cachedFocus = ConnectionFocus.member(audit, selectedFloor + "/rim/" + rim, "");
    }
    return cachedFocus;
  }

  public function new(final frame:ResolvedFraming) {
    audit = ConnectionAudit(frame);
    issues = audit.findings.filter(f -> f.severity != "info");
  }

  public function matches(next:ResolvedFraming):Bool return frame == next;

  public static function sceneId(key:String):String {
    final pair = key.splitOnce("/");
    return "hxon:" + (pair == null ? key : pair.before + ":derived:" + pair.after);
  }

  public static function selected(scene:SceneSurface):String {
    final id = scene.selectedId;
    return id.startsWith("hxon:") ? id.removePrefix("hxon:").replace(":derived:", "/") : "";
  }

  public function target(f:AuditFinding):String {
    final member = f.host + "/" + f.member;
    if (audit.hasMember(member)) return member;
    return audit.drilledMember(f.connection) ?? f.host;
  }

  public function paint(scene:SceneSurface, canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float,
      problems:Bool):Void {
    final matrix = camera.viewProjection(width / Math.max(1.0, height));
    final key = selected(scene);
    final route = audit.steps(key);
    final teal = Color.rgba(0.01, 0.8, 0.71, 1);
    final orange = Color.rgba(1, 0.6, 0.04, 1);
    final red = Color.rgba(0.96, 0.17, 0.12, 1);
    final dark = Color.rgba(0.06, 0.08, 0.12, 0.85);
    function line(id:String, color:Color, size:Float):Void {
      final axis = audit.memberAxis(id);
      if (axis.length == 0) return;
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
      if (segment == null) return;
      final path = PathBuilder();
      path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
      canvas.strokeTransient(path.build(), dark, size + 2);
      canvas.strokeTransient(path.build(), color, size);
    }
    function marker(id:String, problem:Bool, last:Bool):Void {
      final hole = audit.fixingPoint(id);
      final obj = scene.sceneObject(sceneId(id));
      final p = if (hole != null) camera.project(hole.x / 1000, hole.y / 1000, hole.z / 1000, width,
        height) else if (obj != null) camera.project(obj.x, obj.y, obj.z, width, height) else null;
      if (p == null) return;
      final path = PathBuilder();
      final x = p.x;
      final y = p.y;
      final r = last ? 7.0 : 4.5;
      if (problem) {
        path.moveTo(x - r, y - r).lineTo(x + r, y + r);
        path.moveTo(x - r, y + r).lineTo(x + r, y - r);
      } else {
        path.moveTo(x - r, y).lineTo(x, y - r).lineTo(x + r, y).lineTo(x, y + r).lineTo(x - r, y);
        if (last) path.moveTo(x - r - 2, y + r + 3).lineTo(x + r + 2, y + r + 3);
      }
      canvas.strokeTransient(path.build(), dark, 5);
      canvas.strokeTransient(path.build(), problem ? red : orange, 2.5);
    }
    if (problems) {
      final drawn:Map<String, Bool> = [];
      for (issue in issues) {
        final id = target(issue);
        if (!drawn.exists(id)) {
          line(id, red, id == key ? 6 : 3);
          drawn.set(id, true);
        }
        if (issue.connection != "" && audit.fixingPoint(issue.connection) != null)
          marker(issue.connection, true, false);
        else if (issue.code != "NO_FOUNDATION_PATH") marker(id, true, false);
      }
      return;
    }
    if (route.length == 0) {
      if (audit.hasMember(key)) line(key, red, 5);
      return;
    }
    for (step in route) line(step.from, teal, 4);
    line(key, Color.rgba(1, 0.91, 0.25, 1), 5);
    for (i in 0...route.length) marker(route[i].fastener, false, i == route.length - 1);
  }
}
