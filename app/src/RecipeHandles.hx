package app;

import app.drawing.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Rect;
import machinekit.authoring.RecipeDocument;

private typedef PlacementGrip = {
  id:String, axis:String, x:Float, y:Float, initial:Float
}

/** Scrub one placement dimension. Keep the candidate local until pointer release. */
class RecipeHandles implements ViewportParameters {
  final session:ProjectDocumentSession;
  final scene:EditorScene;
  final project:RecipeProject;
  final surface = new DrawingSurface();
  var drag:Null<{base:RecipeDocument, grip:PlacementGrip, value:Float}>;

  public function new(session:ProjectDocumentSession, project:RecipeProject) {
    this.session = session;
    this.project = project;
    scene = session.scene;
  }

  public function key():String return scene.selectedId + ":" + scene.contentRevision + ":" + drag?.value;

  function grips(camera:PerspectiveCamera, width:Float, height:Float):Array<PlacementGrip> {
    final result:Array<PlacementGrip> = [];
    if (!session.canSaveAssembly() || session.mechanical != project) return result;
    final item = scene.object(scene.selectedId);
    if (item == null || !scene.isVisible(scene.selectedId)) return result;
    final base = project.current.source;
    final member = base.document.roots[0].children.find(b -> b.kind == "linkedPart" && b.id != null
      && RecipeScene.objectId(b.id) == scene.selectedId);
    final id = member?.id;
    if (id == null) return result;
    final at = camera.project(item.x, item.y, item.z, width, height);
    if (at == null || at.x < 0 || at.x > width || at.y < 0 || at.y > height) return result;
    final cx = Math.max(100, Math.min(width - 100, at.x));
    final cy = at.y < 126 ? at.y + 64 : at.y - 78;
    final axes = ["x", "y", "z", "yaw"];
    for (i in 0...axes.length) {
      final axis = axes[i];
      final initial = base.placementValue(id, axis);
      if (initial != null) result.push({
        id: id,
        axis: axis,
        initial: initial,
        x: cx + (i % 2 == 0 ? -48 : 48),
        y: cy + (i < 2 ? -14 : 14)
      });
    }
    return result;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    surface.beginPaint();
    for (g in grips(camera, width, height)) {
      final active = drag;
      final selected = active != null && active.grip.axis == g.axis;
      final color = selected ? Color.rgba(0.06, 0.34, 0.8, 1) : Color.rgba(0.09, 0.16, 0.25, 0.96);
      canvas.fillRoundedRect(new Rect(g.x - 46, g.y - 12, 92, 24), 6, color);
      final value = active != null && selected ? active.value : g.initial;
      final label = g.axis.toUpperCase() + " " + value + (g.axis == "yaw" ? "°" : " mm");
      surface.label(canvas, fonts, label, g.x, g.y, 86, Color.rgba(1, 1, 1, 1));
    }
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    for (g in grips(camera, width, height)) if (Math.abs(x - g.x) <= 46 && Math.abs(y - g.y) <= 12) {
      drag = {base: project.current.source, grip: g, value: g.initial};
      return true;
    }
    return false;
  }

  public function move(dx:Float, dy:Float):Void {
    final active = drag;
    if (active != null) active.value = active.grip.initial + Math.round(dx);
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    drag = null;
    if (!commit || active == null || session.mechanical != project || !session.canSaveAssembly()
      || scene.selectedId != RecipeScene.objectId(active.grip.id) || active.value == active.grip.initial) return;
    switch project.apply(active.base, active.base.setPlacement(active.grip.id, active.grip.axis, active.value)) {
      case Err(reason): session.placementError = reason;
      case Ok(_): session.placementError = null;
    }
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }
}
