package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.bim.core.Roof;
import materia.bim.core.RoofEnd;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

/** Model-space eaves, screen-space handles. Keep picking and drawing in sync. */
class RoofHandles {
  static function handle(frame:PlanFrame, end:RoofEnd):Rect
    return Rect(frame.x(end.x()) - 13, frame.y(end.y()) - 11, 26, 22);

  public static function pick(frame:PlanFrame, roof:Roof, x:Float, y:Float):Null<RoofEnd> {
    if (roof.spec.form == "hip") {
      for (end in roof.ends) {
        final r = handle(frame, end);
        if (x >= r.x && x <= r.x + r.width && y >= r.y && y <= r.y + r.height) return end;
      }
    }
    return null;
  }

  public static function paint(frame:PlanFrame, roof:Roof, surface:DrawingSurface, canvas:Canvas,
      fonts:Null<FontCollection>, t:ThemeTokens):Void {
    for (edge in roof.surface.edges) {
      if (edge.kind == Seam) continue;
      final a = roof.surface.vertices[edge.a];
      final b = roof.surface.vertices[edge.b];
      final path = PathBuilder();
      path.moveTo(frame.x(a.x), frame.y(a.y));
      path.lineTo(frame.x(b.x), frame.y(b.y));
      canvas.strokeTransient(path.build(), t.accent, edge.kind == Perimeter ? 2 : 1);
    }
    for (part in roof.trim) {
      if (part.label == "Parapet") {
        function strip(x:Float, y:Float, right:Float, north:Float):Void {
          canvas.fillRoundedRect(Rect(frame.x(x), frame.y(north), (right - x) * frame.view.scale,
            (north - y) * frame.view.scale), 0, t.accent);
        }
        for (face in part.panels.faces) {
          final a = face[0];
          final b = face[2];
          strip(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.max(a.x, b.x), Math.max(a.y, b.y));
        }
        // Draw the two base segments either side of each scupper.
        for (wall in part.prisms) {
          final base = wall.path[0].z;
          var a = wall.path[0];
          for (b in wall.path) {
            if (a.z == base && b.z == base && b.u > a.u) {
              if (wall.vertical) strip(wall.start, a.u, wall.end, b.u);
              else strip(a.u, wall.start, b.u, wall.end);
            }
            a = b;
          }
        }
      }
    }
    for (p in roof.spec.penetrations) {
      final cut = roof.openings.find(o -> o.id == p.id);
      if (cut == null) continue;
      function ring(points:Array<materia.bim.core.RoofSurface.RoofVertex>, fill:Bool):Void {
        final path = PathBuilder();
        final last = points[points.length - 1];
        path.moveTo(frame.x(last.x), frame.y(last.y));
        for (v in points) path.lineTo(frame.x(v.x), frame.y(v.y));
        final shape = path.build();
        if (fill) canvas.fillTransient(shape, t.surfaceRaised);
        canvas.strokeTransient(shape, t.accent, fill ? 1.5 : 0.8);
      }
      ring(cut.envelope(), false);
      ring(cut.polygon(), true);
    }
    for (d in roof.spec.dormers) {
      final host = switch materia.bim.core.RoofOpening.plane(roof.surface, d.x, d.y) {
        case Ok(found): found;
        case Err(reason): throw Exception('Dormer ${d.id} has no host plane: $reason');
      };
      final cut = roof.openings.find(o -> o.id == d.id);
      if (cut == null) continue;
      final l = frame.x(cut.left());
      final r = frame.x(cut.right());
      final top = frame.y(cut.north());
      final b = frame.y(cut.south());
      final ring = cut.polygon();
      final border = PathBuilder();
      final last = ring[ring.length - 1];
      border.moveTo(frame.x(last.x), frame.y(last.y));
      for (p in ring) border.lineTo(frame.x(p.x), frame.y(p.y));
      final outline = border.build();
      canvas.fillTransient(outline, t.surfaceRaised);
      canvas.strokeTransient(outline, t.accent, 1.5);
      final acrossX = Math.abs(host.dy) > Math.abs(host.dx);
      final front = if (acrossX)(if (host.dy > 0) b else top) else if (host.dx > 0) l else r;
      if (cut.outline.length > 0 && d.overhang > 0) {
        final eaves = PathBuilder();
        final points = materia.bim.core.DormerJunction(d, host, roof.spec.thickness).eaves();
        final start = points[points.length - 1];
        eaves.moveTo(frame.x(start.x), frame.y(start.y));
        for (p in points) eaves.lineTo(frame.x(p.x), frame.y(p.y));
        canvas.strokeTransient(eaves.build(), t.accent, 0.8);
      }
      final path = PathBuilder();
      if (d.form == "gable") {
        path.moveTo(acrossX ? (l + r) / 2 : l, acrossX ? top : (top + b) / 2);
        path.lineTo(acrossX ? (l + r) / 2 : r, acrossX ? b : (top + b) / 2);
        canvas.strokeTransient(path.build(), t.accent, 1);
      }
      final window = PathBuilder();
      window.moveTo(acrossX ? l + 0.2 * (r - l) : front, acrossX ? front : top + 0.2 * (b - top));
      window.lineTo(acrossX ? r - 0.2 * (r - l) : front, acrossX ? front : b - 0.2 * (b - top));
      canvas.strokeTransient(window.build(), t.accent, 4);
    }
    for (s in roof.spec.skylights) {
      final cut = s.opening();
      final left = frame.x(cut.left());
      final right = frame.x(cut.right());
      final top = frame.y(cut.north());
      final bottom = frame.y(cut.south());
      canvas.fillRoundedRect(Rect(left, top, right - left, bottom - top), 0, t.surfaceRaised);
      final path = PathBuilder();
      for (inset in [0.0, s.frame.thickness * frame.view.scale]) {
        path.moveTo(left + inset, top + inset);
        path.lineTo(right - inset, top + inset);
        path.lineTo(right - inset, bottom - inset);
        path.lineTo(left + inset, bottom - inset);
        path.lineTo(left + inset, top + inset);
      }
      path.moveTo(left, top);
      path.lineTo(right, bottom);
      path.moveTo(left, bottom);
      path.lineTo(right, top);
      canvas.strokeTransient(path.build(), t.accent, 1.3);
    }
    for (part in roof.trim) {
      for (run in part.runs) {
        function x(u:Float):Float return frame.x(run.horizontal ? u : run.centre);
        function y(u:Float):Float return frame.y(run.horizontal ? run.centre : u);
        final path = PathBuilder();
        path.moveTo(x(run.start), y(run.start));
        path.lineTo(x(run.end), y(run.end));
        canvas.strokeTransient(path.build(), t.accent, 1);
        final u = run.outlet;
        if (u != null) canvas.fillRoundedRect(Rect(x(u) - 3, y(u) - 3, 6, 6), 1, t.accent);
      }
    }
    if (roof.spec.form == "hip") {
      for (end in roof.ends) {
        final r = handle(frame, end);
        final gable = end.gableId != null;
        canvas.fillRoundedRect(r, 5, gable ? t.accent : t.surfaceRaised);
        canvas.drawRectBorder(r, 1, t.accent);
        surface.label(canvas, fonts, gable ? "G" : "H", {
          cx: r.x + r.width / 2,
          cy: r.y + r.height / 2,
          max: 24,
          color: gable ? t.textOnAccent : t.textPrimary,
          size: 13
        });
      }
    }
  }
}
