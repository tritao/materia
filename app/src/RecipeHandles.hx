package app;

import app.ApplicationSimulation.SimulationPoseVisual;
import app.drawing.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import machinekit.authoring.RecipeDocument;

private typedef PlacementDrag = {
  base:RecipeDocument, id:String, axis:Int, gizmo:PlacementGizmo, x:Float, y:Float,
  start:Float, initial:Float, value:Float, center:Array<Float>
}

/** The mesh is already placed in world space. Preview a relative motion about the authored origin. */
class RecipeHandles implements ViewportParameters {
  final session:ProjectDocumentSession;
  final scene:EditorScene;
  final project:RecipeProject;
  final preview:Null<SimulationPoseVisual>->Void;
  final surface = new DrawingSurface();
  var drag:Null<PlacementDrag>;

  public function new(session:ProjectDocumentSession, project:RecipeProject, preview:Null<SimulationPoseVisual>->Void) {
    this.session = session;
    this.project = project;
    this.preview = preview;
    scene = session.scene;
  }

  public function key():String return scene.selectedId + ":" + scene.contentRevision + ":" + drag?.value;

  function selected():Null<String> {
    if (!session.canSaveAssembly() || session.mechanical != project || !scene.isVisible(scene.selectedId)) return null;
    final member = project.current.source.document.roots[0].children.find(b -> b.kind == "linkedPart" && b.id != null
      && RecipeScene.objectId(b.id) == scene.selectedId);
    return member?.id;
  }

  function gizmo(id:String, camera:PerspectiveCamera, width:Float, height:Float):PlacementGizmo {
    final base = project.current.source;
    final origin = [for (v in base.placementOrigin(id)) v / 1000];
    final active = drag;
    if (active != null && active.axis < 3) origin[active.axis] = active.value / 1000;
    return new PlacementGizmo(camera, width, height, origin,
      [for (axis in PlacementGizmo.axes) base.placementValue(id, axis) != null]);
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    surface.beginPaint();
    final id = selected();
    if (id != null) gizmo(id, camera, width, height).paint(canvas, fonts, surface, drag?.axis ?? -1, drag?.value ?? 0);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final id = selected();
    final item = scene.object(scene.selectedId);
    if (id == null || item == null || drag != null) return false;
    final tool = gizmo(id, camera, width, height);
    final axis = tool.hit(x, y);
    if (axis < 0) return false;
    final base = project.current.source;
    final start = tool.coordinate(axis, x, y);
    final initial = base.placementValue(id, PlacementGizmo.axes[axis]);
    if (start == null || initial == null) return false;
    drag = {
      base: base,
      id: id,
      axis: axis,
      gizmo: tool,
      x: x,
      y: y,
      start: start,
      initial: initial,
      value: initial,
      center: [item.x, item.y, item.z]
    };
    return true;
  }

  public function move(dx:Float, dy:Float):Void {
    final active = drag;
    if (active == null) return;
    if (selected() != active.id || active.base != project.current.source) {
      finish(false);
      return;
    }
    final axis = active.axis;
    final next = active.gizmo.coordinate(axis, active.x + dx, active.y + dy);
    if (next == null) return;
    var delta = next - active.start;
    if (axis == 3) delta += 360 * Math.round((active.value - active.initial - delta) / 360);
    delta = Math.round(delta * 10) / 10;
    if (active.value == active.initial + delta) return;
    active.value = active.initial + delta;
    final p = active.center.copy();
    final radians = axis == 3 ? delta * Math.PI / 180 : 0.0;
    if (axis < 3) p[axis] += delta / 1000;
    else {
      final origin = active.gizmo.origin;
      final x = p[0] - origin[0], y = p[1] - origin[1];
      p[0] = origin[0] + x * Math.cos(radians) - y * Math.sin(radians);
      p[1] = origin[1] + x * Math.sin(radians) + y * Math.cos(radians);
    }
    preview({
      id: RecipeScene.objectId(active.id),
      position: p,
      rotation: [0, 0, Math.sin(radians / 2), Math.cos(radians / 2)]
    });
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    drag = null;
    if (active == null) return;
    preview(null);
    if (!commit || selected() != active.id || active.base != project.current.source
      || active.value == active.initial) return;
    switch project.apply(active.base,
      active.base.setPlacement(active.id, PlacementGizmo.axes[active.axis], active.value)) {
      case Err(reason): session.placementError = reason;
      case Ok(_): session.placementError = null;
    }
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }
}
