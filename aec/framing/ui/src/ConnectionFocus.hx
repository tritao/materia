package materia.framing.ui;

import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.bim.ui.ArchitectureSession;
import materia.framing.ConnectionAudit;
import materia.framing.RimDiagnostic;

/** World coordinates from the preview snapshot, independent of scene selection. */
class ConnectionFocus {
  public final diagnostic:Null<RimDiagnostic>;

  public function new(public final points:Array<RoofVertex>, ?diagnostic:RimDiagnostic) {
    this.diagnostic = diagnostic;
  }

  public static function rim(d:RimDiagnostic):ConnectionFocus return ConnectionFocus([d.a, d.b], d);

  public static function member(audit:ConnectionAudit, key:String, pin:String):ConnectionFocus {
    final pt = pin == "" ? null : audit.fixingPoint(pin);
    return ConnectionFocus(pt == null ? audit.memberAxis(key) : [pt]);
  }

  public function zoom(state:ArchitectureSession):Bool {
    final focus = state.frameRegion;
    if (points.length == 0 || focus == null) return false;
    final a = points[0];
    final b = points[points.length - 1];
    final span = Math.max(Math.abs(a.x - b.x), Math.max(Math.abs(a.y - b.y), Math.abs(a.z - b.z)));
    focus((a.x + b.x) / 2000, (a.y + b.y) / 2000, (a.z + b.z) / 2000, Math.max(0.5, span / 1000 + 0.25));
    return true;
  }

  public function paint(audit:ConnectionAudit, canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float,
      active:Bool):Void {
    final matrix = camera.viewProjection(width / Math.max(1.0, height));
    final red = Color.rgba(0.98, 0.12, 0.1, 1);
    final dark = Color.rgba(0.06, 0.08, 0.12, 0.9);
    function line(axis:Array<RoofVertex>, color:Color, size:Float):Void {
      if (axis.length != 2) return;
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
    function marker(point:RoofVertex):Void {
      final pt = camera.project(point.x / 1000, point.y / 1000, point.z / 1000, width, height);
      if (pt == null) return;
      final x = pt.x;
      final y = pt.y;
      final r = active ? 7.0 : 4.0;
      final path = PathBuilder();
      path.moveTo(x - r, y - r).lineTo(x + r, y + r);
      path.moveTo(x - r, y + r).lineTo(x + r, y - r);
      canvas.strokeTransient(path.build(), dark, 5);
      canvas.strokeTransient(path.build(), red, 3);
    }
    final d = diagnostic;
    if (d != null && active) {
      final seen:Map<String, Bool>= [];
      for (m in d.marks) {
        if (!seen.exists(m.member)) {
          seen.set(m.member, true);
          line(audit.memberAxis(m.member), Color.rgba(1, 0.73, 0.08, 1), 4);
        }
      }
    }
    line(points, red, active ? 6 : 3);
    if (d != null) {
      for (m in d.marks) marker(m.point);
    }
    if (points.length == 1 || active) {
      for (p in points) marker(p);
    }
  }
}
