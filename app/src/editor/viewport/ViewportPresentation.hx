package app.editor.viewport;

import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.PerspectiveCamera;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;
import nativekit.scene.SceneView;
import projectkit.presentation.PresentationEvaluator.PresentationFrame;
import projectkit.scene.PresentationCopies;
import std.collections.ReadonlyMap;

/** Where a presentation view points the camera: a scene point, the size to fit around it, and the angle. */
class ViewportPresentationFocus {
  public final point:Array<Float>;
  public final span:Float;
  public final yaw:Float;
  public final pitch:Float;

  public function new(point:Array<Float>, span:Float, yaw:Float, pitch:Float) {
    this.point = point;
    this.span = span;
    this.yaw = yaw;
    this.pitch = pitch;
  }
}

/**
 * Maps between an assembly presentation, which works in the assembly's units and occurrence frames, and the scene, which
 * works in scene units and part centres. `scale` is scene units per assembly unit; `centers` holds each part
 * definition's centre in its own frame. The viewport keeps the state; these functions only read what they are given.
 */
class ViewportPresentation {
  /** Whether a scene object id belongs to a generated project or ADR-006 blueprint assembly. */
  public static function isAssemblyObject(id:String):Bool
    return projectkit.scene.ProjectSceneId.isProject(id) || id.startsWith(app.blueprint.BlueprintScene.OBJECT_PREFIX);

  /** The assembly occurrence a scene object shows. */
  public static function occurrenceId(id:String):String {
    if (projectkit.scene.ProjectSceneId.isProject(id)) return id.removePrefix(projectkit.scene.ProjectSceneId.PREFIX);
    if (id.startsWith(app.blueprint.BlueprintScene.OBJECT_PREFIX))
      return id.removePrefix(app.blueprint.BlueprintScene.OBJECT_PREFIX);
    return id;
  }

  /** The scene object showing an occurrence: a project or blueprint part, or a plain object of that name. */
  public static function occurrenceItem(scene:EditorScene, id:String):Null<EditorSceneObject> {
    var item = scene.object(projectkit.scene.ProjectSceneId.of(id));
    if (item != null) return item;
    item = scene.object(app.blueprint.BlueprintScene.objectId(id));
    return item ?? scene.object(id);
  }

  static function definitionCenter(centers:Null<ReadonlyMap<String, Array<Float>>>, definition:String):Array<Float> {
    var center = centers?.get(definition);
    return center ?? [0.0, 0.0, 0.0];
  }

  /** Each occurrence's assembly frame, from its live pose where there is one and its authored place otherwise. */
  public static function solvedFrames(scene:EditorScene, flat:AssemblyDefinition,
      centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float,
      livePoses:Null<Map<String, SimulationPoseVisual>>):Map<String, AssemblyFrame> {
    var solved = new Map<String, AssemblyFrame>();
    for (part in flat.occurrences) {
      var item = occurrenceItem(scene, part.id);
      if (item == null) throw 'Missing presentation scene occurrence "${part.id}"';
      var runtime = livePoses?.get(item.id);
      var position = runtime?.position ?? [item.x, item.y, item.z];
      var rotation = runtime?.rotation ?? item.rotation;
      if (rotation == null) rotation = [0, 0, 0, 1];
      var pose:AssemblyFrame = new AssemblyFrame(0, 0, 0, rotation[0], rotation[1], rotation[2], rotation[3]);
      var center = definitionCenter(centers, part.definition);
      var delta = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      solved.set(part.id, AssemblyFrames.withTranslation(pose,
        position[0] / scale - delta.x,
        position[1] / scale - delta.y,
        position[2] / scale - delta.z));
    }
    return solved;
  }

  /** The scene poses that show an evaluated frame; it owns each generated occurrence's final transform in the view. */
  public static function scenePoses(scene:EditorScene, flat:AssemblyDefinition, frame:PresentationFrame,
      centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float):Array<SimulationPoseVisual> {
    var poses:Array<SimulationPoseVisual> = [];
    for (part in flat.occurrences) {
      var pose = frame.poses.get(part.id);
      if (pose == null) continue;
      var center = definitionCenter(centers, part.definition);
      var world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      var item = occurrenceItem(scene, part.id);
      if (item == null) continue;
      poses.push({
        id: item.id,
        position: [world.x * scale, world.y * scale, world.z * scale],
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    return poses;
  }

  /** Applies the frame's highlights, hidden parts and ghosted parts to a render or pick view. */
  public static function apply(view:SceneView, scene:EditorScene, frame:PresentationFrame, readOnly:Bool):Void {
    if (readOnly) {
      view.clearSelectionOverrides();
      view.clearHoverOverrides();
    }
    for (id in frame.highlight) {
      var item = occurrenceItem(scene, id);
      if (item == null) continue;
      for (node in [scene.info(item.id).node()].concat(scene.runtimePartNodes(item.id))) {
        view.setDiagnosticTint(node,
          scene.presentationHighlightMaterial());
      }
    }
    for (item in scene.items()) {
      var mode = frame.visibility.get(occurrenceId(item.id));
      if (mode == null || mode == Shown) continue;
      var nodes = [scene.info(item.id).node()].concat(scene.runtimePartNodes(item.id));
      for (node in nodes) {
        if (mode == Hidden) view.setVisibility(node, false);
        else view.setMaterial(node, scene.translucentViewMaterial());
      }
    }
  }

  /**
   * Where `view` points the camera, or null when nothing it names is shown. `shownBounds` gives an object's displayed
   * bounds, null for a hidden one.
   */
  public static function focus(view:ViewCamera, scene:EditorScene, definition:AssemblyDefinition,
      poses:Map<String, SimulationPoseVisual>, scale:Float,
      shownBounds:(EditorSceneObject) -> Null<Array<Float>>):Null<ViewportPresentationFocus> {
    switch view {
      case Anchored(anchor, offset, size, yaw, pitch):
        var item = occurrenceItem(scene, anchor.occurrence);
        if (item == null) return null;
        var pose = poses.get(item.id);
        var center = pose?.position ?? [item.x, item.y, item.z];
        return new ViewportPresentationFocus([
          center[0] + offset.x * scale,
          center[1] + offset.y * scale,
          center[2] + offset.z * scale
        ], size * scale, yaw, pitch);
      case Frame(select, yaw, pitch, margin):
        var bounds:Null<Array<Float>> = null;
        var flat = AssemblyDefinitionFlattener.flattenView(definition);
        for (selector in select) {
          for (id in PresentationCodec.resolve(flat, selector)) {
            var item = occurrenceItem(scene, id);
            var next = item == null ? null : shownBounds(item);
            if (next != null) bounds = ViewportFraming.union(bounds, next);
          }
        }
        if (bounds == null) return null;
        var point = [(bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2];
        var span = Math.max(bounds[3] - bounds[0], Math.max(bounds[4] - bounds[1], bounds[5] - bounds[2])) * margin;
        return new ViewportPresentationFocus(point, span, yaw, pitch);
    }
  }

  /** The current camera, sections and explode as an authored view anchored to the first occurrence. */
  public static function captureView(id:String, label:String, controller:PresentationController,
      frame:PresentationFrame, scene:EditorScene, camera:PerspectiveCamera, poses:Map<String, SimulationPoseVisual>,
      scale:Float, aspect:Float):PresentationView {
    var selected = controller.record.views.filter(v -> v.id == frame.view)[0];
    var flat = AssemblyDefinitionFlattener.flattenView(controller.definition);
    var anchor = flat.occurrences[0].id;
    var item = occurrenceItem(scene, anchor);
    if (item == null) throw "Missing view anchor";
    var pose = poses.get(item.id);
    var center = pose?.position ?? [item.x, item.y, item.z];
    var factor = 0.5 / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360) * 1.15 * Math.max(1,
      1 / aspect);
    var value = new PresentationView(id, label, Anchored({occurrence: anchor, subtree: false},
      new AssemblyVector((camera.targetX - center[0]) / scale,
      (camera.targetY - center[1]) / scale,
      (camera.targetZ - center[2]) / scale),
      camera.distance / factor / scale,
      camera.yaw,
      camera.pitch), selected.visibility, sourceSections(controller, frame, frame.sections), controller.cursor.explode,
      Authored);
    if (selected.displayTransform != null) value.displayTransform = selected.displayTransform;
    return PresentationCopies.view(value);
  }

  /** Store authored planes in assembly coordinates, not the view's display frame. */
  public static function sourceSections(controller:PresentationController, frame:PresentationFrame,
      planes:Array<SectionPlane>):Array<SectionPlane> {
    var view = controller.record.views.filter(candidate -> candidate.id == frame.view)[0];
    var display = view.displayTransform;
    if (display == null) return planes;
    var inverse = AssemblyFrames.inverse(display);
    return [for (plane in planes) {
      occurrence: null, point: AssemblyVector.of(AssemblyFrames.transformPoint(inverse,
        plane.point.x, plane.point.y, plane.point.z)), normal: AssemblyVector.of(AssemblyFrames.transformVector(inverse,
        plane.normal.x,
        plane.normal.y,
        plane.normal.z))
    }];
  }

  /** The offset to edit for an occurrence: a copy of its own, or a new one along parent Z. */
  public static function offsetDraft(record:AssemblyPresentation, occurrence:String, item:EditorSceneObject,
      scale:Float):ExplodeOffset {
    var draft:ExplodeOffset = {
      select: {occurrence: occurrence, subtree: false},
      direction: new AssemblyVector(0, 0, 1),
      distance: Math.max(item.width, Math.max(item.height, item.depth)) * 2 / scale,
      stage: 1,
      source: Authored
    };
    for (offset in record.explode) {
      if (offset.select.occurrence == occurrence
        && !offset.select.subtree) {
        draft = PresentationCopies.explodeOffset(offset);
      }
    }
    return {
      select: draft.select,
      direction: draft.direction,
      distance: draft.distance,
      stage: draft.stage,
      source: Authored
    };
  }

  /** A copy of `draft` with an updated distance. */
  public static function withDistance(draft:ExplodeOffset, distance:Float):ExplodeOffset {
    return {
      select: draft.select,
      direction: draft.direction,
      distance: distance,
      stage: draft.stage,
      source: draft.source
    };
  }

  /** `original` fully exploded with `draft` in place of the offset it edits. */
  public static function withOffset(original:PresentationController, draft:ExplodeOffset):PresentationController {
    var copied = PresentationCopies.presentation(original.record);
    var nextExplode = [for (offset in copied.explode) if (offset.select.occurrence != draft.select.occurrence
      || offset.select.subtree != draft.select.subtree) offset];
    nextExplode.push(PresentationCopies.explodeOffset(draft));
    var record:AssemblyPresentation = {
      schemaVersion: copied.schemaVersion,
      definition: copied.definition,
      defaultView: copied.defaultView,
      views: copied.views,
      explode: nextExplode,
      procedures: copied.procedures
    };
    var next = new PresentationController(original.definition, record);
    next.retainCursor(original);
    next.selectProcedure(null);
    next.setExplode(1);
    return next;
  }
}
