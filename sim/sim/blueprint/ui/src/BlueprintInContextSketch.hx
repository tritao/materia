package materia.sim.blueprint.ui;

import app.core.ui.PerspectiveCamera;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.ModelessFaceSketchController;
import materia.cad.ui.ModelessFaceSketchController.ExternalSnapPoint;
import materia.cad.ui.ModelessFaceSketchController.FacePointer;
import materia.cad.ui.ViewportSketchOverlay;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.editing.EditorDocument;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

/** What an in-context face sketch is opened with. */
typedef InContextSketchSource = {
  /** The shared part being edited. */
  final source:String;
  /** Where the edited occurrence sits (mm). */
  final pose:Transform3;
  /** The neighbours' points, in the part's own frame (mm). */
  final snaps:ReadonlyArray<ExternalSnapPoint>;
  /** Told after every input, so that a pulled region reaches the edit and a finished drawing is put away. */
  final settle:() -> Void;
}

/**
 * Modeless face sketching on the part edited in context. The part is opened on its own, out of sight, and drawn on by
 * the CAD workbench's `ModelessFaceSketchController`; pointers are taken from the assembly viewport into the part's frame.
 */
class BlueprintInContextSketch implements std.Disposable {
  public final part:HxonPartProject;
  public final controller:ModelessFaceSketchController;
  final scene:BlueprintDetachedPartScene;
  final pose:Transform3;
  final settle:() -> Void;
  var camera:Null<BlueprintPartFrameCamera> = null;
  var overlay:Null<ViewportSketchOverlay> = null;
  var pointerX:Float = 0.0;
  var pointerY:Float = 0.0;

  public function new(source:InContextSketchSource) {
    final opened = HxonPartProject.openWith(source.source, EditorDocument("in-context-sketch"),
      (_, _, _) -> BlueprintDetachedPartScene());
    part = opened.part;
    scene = opened.scene;
    pose = source.pose;
    settle = source.settle;
    final made = ModelessFaceSketchController.of(scene);
    if (made == null) {
      part.close();
      throw Exception("The part cannot be drawn on");
    }
    controller = made;
    controller.externalSnapPoints = source.snaps;
  }

  public function dispose():Void {
    overlay?.dispose();
    overlay = null;
    controller.dispose();
    part.close();
  }

  public function begin(tool:String):Bool {
    final started = controller.begin(tool);
    settle();
    return started;
  }

  /** A press of the assembly viewport; false leaves it to the viewport. */
  public function pointerDown(pointer:FacePointer, clicks:Int = 1):Bool {
    final used = controller.pointerDown(local(pointer), clicks);
    settle();
    return used;
  }

  public function pointerMove(pointer:FacePointer):Bool {
    final used = controller.pointerMove(local(pointer));
    settle();
    return used;
  }

  public function pointerUp(pointer:FacePointer, keep:Bool = true):Void {
    controller.pointerUp(local(pointer), keep);
    // A click on a region opens a depth handle in a part's own viewport, which an assembly has no room for.
    if (part.featureDraft != null) part.cancelFeature();
    settle();
  }

  /** A key while drawing, the quick tools' letters included; false for one the drawing has no use for. */
  public function key(key:UiKey, modifiers:UiModifier):Bool {
    var used = controller.key(key, modifiers);
    if (!used && !modifiers.contains(UiModifier.Control) && !modifiers.contains(UiModifier.Alt)
      && !modifiers.contains(UiModifier.Super)) {
      final tool = ModelessFaceSketchController.tools().find(t -> t.key == key);
      used = tool != null && controller.begin(tool.name);
    }
    if (used) settle();
    return used;
  }

  public function paint(canvas:Canvas, fonts:FontCollection, viewer:PerspectiveCamera, width:Float,
      height:Float):Void {
    final through = follow(viewer);
    var painter = overlay;
    if (painter == null) {
      painter = ViewportSketchOverlay(scene, through, fonts);
      overlay = painter;
    }
    painter.paint(canvas, width, height, false, pointerX, pointerY);
  }

  function follow(viewer:PerspectiveCamera):BlueprintPartFrameCamera {
    final existing = camera;
    if (existing != null) {
      existing.follow(viewer);
      return existing;
    }
    final made = BlueprintPartFrameCamera(viewer, pose);
    camera = made;
    return made;
  }

  function local(pointer:FacePointer):FacePointer {
    pointerX = pointer.x;
    pointerY = pointer.y;
    return FacePointer(camera: follow(pointer.camera),
      x: pointer.x,
      y: pointer.y,
      width: pointer.width,
      height: pointer.height,
      shift: pointer.shift,
      ctrl: pointer.ctrl,
      grid: pointer.grid);
  }
}
