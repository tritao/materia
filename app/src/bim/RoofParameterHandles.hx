package app.bim;

import app.drawing.DrawingSurface;
import app.ui.EditorScene;
import app.ui.PerspectiveCamera;
import app.ui.ViewportParameters;
import archkit.Plan;
import archkit.RoofEdit;
import bimkit.core.Roof;
import bimkit.core.RoofEnd;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;

private typedef RoofGrip = {end:RoofEnd, overhang:Bool, x:Float, y:Float, anchorX:Float, anchorY:Float}
private class RoofDrag {
  public final base:Plan;
  public final id:String;
  public final end:RoofEnd;
  public final initial:Int;
  public final overhang:Bool;
  public var value:Int;
  public var preview:Plan;
  public var valid:Bool;

  public function new(base:Plan, id:String, end:RoofEnd, initial:Int, overhang:Bool) {
    this.base = base;
    this.id = id;
    this.end = end;
    this.initial = initial;
    this.overhang = overhang;
    this.value = initial;
    this.preview = base;
    this.valid = true;
  }
}

/** Screen-space axes keep both gestures available from any camera angle. */
class RoofParameterHandles implements ViewportParameters implements std.Disposable {
  final state:ArchitectureSession;
  final scene:EditorScene;
  final surface = new DrawingSurface();
  var drag:Null<RoofDrag>;

  public function new(state:ArchitectureSession, scene:EditorScene) {
    this.state = state;
    this.scene = scene;
  }

  public function key():String return state.draft == state.accepted ? scene.selectedId : "";

  function selected():Null<Roof> {
    final id = scene.selectedId;
    if (state.draft != state.accepted || !id.startsWith("hxon:") || !scene.isVisible(id)) return null;
    return state.plan.building.roofs.find(r -> "hxon:" + r.spec.id == id);
  }

  function grips(roof:Roof, camera:PerspectiveCamera, width:Float, height:Float, display:Roof):Array<RoofGrip> {
    final result:Array<RoofGrip> = [];
    for (end in roof.ends) {
      final pitch = RoofEdit.pitchEditable(state.plan, roof.spec.id, end);
      final lengthEditable = RoofEdit.overhangEditable(state.plan, roof.spec.id, end);
      if (!pitch && !lengthEditable) continue;
      final edge = display.ends.find(e -> e.owner == end.owner && e.face == end.face);
      if (edge == null) continue;
      final x = edge.x() / 1000, y = edge.y() / 1000, z = display.endHeight(edge) / 1000;
      final at = camera.project(x, y, z, width, height);
      if (at == null) continue;
      final side = end.face == "north" || end.face == "east" ? 1 : -1;
      final outer = camera.project(x + (end.horizontal ? 0 : side), y + (end.horizontal ? side : 0), z, width, height);
      if (outer == null) continue;
      final dx = outer.x - at.x, dy = outer.y - at.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      if (length < 0.001) continue;
      if (at.x < 0 || at.x > width || at.y < 0 || at.y > height) continue;
      final px = Math.max(40, Math.min(width - 40, at.x + dx * 54 / length));
      final py = Math.max(28, Math.min(height - 28, at.y + dy * 54 / length));
      final offset = pitch && lengthEditable ? 13 : 0;
      if (result.exists(g -> Math.abs(g.x - px) < 80 && Math.abs(g.y - py) < 26 + offset)) continue;
      if (pitch) result.push({end: end, overhang: false, x: px, y: py - offset, anchorX: at.x, anchorY: at.y});
      if (lengthEditable) result.push({end: end, overhang: true, x: px, y: py + offset, anchorX: at.x, anchorY: at.y});
    }
    return result;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final active = drag;
    final roof = selected();
    if (roof == null) return;
    surface.beginPaint();
    final display = active?.preview?.building?.roofs?.find(r -> r.spec.id == roof.spec.id) ?? roof;
    if (display == null) return;
    final handles = grips(roof, camera, width, height, display);
    final dark = Color.rgba(0.10, 0.19, 0.31, 1);
    for (g in handles) {
      final line = new PathBuilder();
      line.moveTo(g.anchorX, g.anchorY).lineTo(g.x, g.y);
      canvas.strokeTransient(line.build(), dark, 1);
      canvas.fillRoundedRect(new Rect(g.anchorX - 3, g.anchorY - 3, 6, 6), 3, dark);
    }
    for (g in handles) {
      final current = active != null && active.end.owner == g.end.owner && active.end.face == g.end.face
        && active.overhang == g.overhang;
      final ink = (active != null
        && current) ? (active.valid ? Color.rgba(0.06, 0.34, 0.8, 1) : Color.rgba(0.72, 0.12, 0.1, 1))
        : dark;
      canvas.fillRoundedRect(new Rect(g.x - 39, g.y - 12, 78, 24), 6, ink);
      final amount = active != null && current ? active.value : value(roof, g);
      final text = g.overhang ? "↔ " + amount + " mm" : "↕ " + amount + "%";
      surface.label(canvas, fonts, text, g.x, g.y, 74, Color.rgba(1, 1, 1, 1), 13);
    }
  }

  static function value(roof:Roof, g:RoofGrip):Int
    return g.overhang ? (g.end.eave?.overhang ?? roof.spec.overhang) : (g.end.slope?.pitch ?? roof.spec.pitch);

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final roof = selected();
    if (roof == null) return false;
    for (g in grips(roof, camera, width, height, roof)) {
      if (Math.abs(x - g.x) <= 39 && Math.abs(y - g.y) <= 12) {
        final initial = value(roof, g);
        drag = new RoofDrag(state.plan, roof.spec.id, g.end, initial, g.overhang);
        return true;
      }
    }
    return false;
  }

  function current(active:RoofDrag):Bool {
    final id = "hxon:" + active.id;
    return scene.selectedId == id && scene.isVisible(id) && state.draft == state.accepted;
  }

  public function move(dx:Float, dy:Float):Void {
    final active = drag;
    if (active == null || state.plan != active.base || !current(active)) return;
    final amount = active.overhang ? (Math.max(0, active.initial + Math.round(dx) * 10)).toInt()
      : (Math.max(1, active.initial - Math.round(dy / 2))).toInt();
    if (amount == active.value) return;
    active.value = amount;
    active.valid = false;
    final next:Result<Plan, String> = amount == active.initial ? Ok(active.base)
      : active.overhang ? RoofEdit.setOverhang(active.base, active.id, active.end, amount)
      : RoofEdit.setPitch(active.base, active.id, active.end, amount);
    switch next {
      case Err(problem): state.reportPreviewError(problem);
      case Ok(candidate):
        if (state.previewGeometry(candidate)) {
          active.preview = candidate;
          active.valid = true;
        }
    }
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    drag = null;
    if (active == null || state.plan != active.base) return;
    if (commit && active.valid && active.preview != active.base && current(active)) {
      if (state.create(Ok(active.preview))) return;
    }
    if (active.preview != active.base) state.previewGeometry(active.base, commit);
    else if (!commit && !active.valid) state.reportPreviewError("");
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }
}
