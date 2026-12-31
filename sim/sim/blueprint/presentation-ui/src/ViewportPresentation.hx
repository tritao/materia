package materia.sim.blueprint.presentation.ui;

import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;
import materia.project.presentation.PresentationEvaluator.PresentationFrame;
import materia.project.scene.PresentationCopies;
import materia.project.scene.ProjectSceneId;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneView;
import materia.sim.blueprint.ui.BlueprintScene;
import std.collections.ReadonlyMap;

/** Where a presentation view points the camera: a scene point, the size to fit around it, and the angle. */
class ViewportPresentationFocus {
  public function new(public final point:Array<Float>, public final span:Float, public final yaw:Float,
      public final pitch:Float) {}
}

/** Inputs for capturing the current viewport camera and presentation state as a saved view. */
typedef CapturePresentationViewContext = {
  final controller:PresentationController;
  final frame:PresentationFrame;
  final scene:SceneSurface;
  final camera:PerspectiveCamera;
  final poses:Map<String, ScenePoseOverride>;
  final scale:Float;
  final aspect:Float;
}

/**
 * Maps between an assembly presentation, which works in the assembly's units and occurrence frames, and the scene, which
 * works in scene units and part centres. `scale` is scene units per assembly unit; `centers` holds each part
 * definition's centre in its own frame. The viewport keeps the state; these functions only read what they are given.
 */
class ViewportPresentation {
  /** Whether a scene object id belongs to a generated project or ADR-006 blueprint assembly. */
  public static function isAssemblyObject(id:String):Bool
    return ProjectSceneId.isProject(id) || id.startsWith(BlueprintScene.OBJECT_PREFIX);

  /** The assembly occurrence a scene object shows. */
  public static function occurrenceId(id:String):String {
    if (ProjectSceneId.isProject(id)) return id.removePrefix(ProjectSceneId.PREFIX);
    if (id.startsWith(BlueprintScene.OBJECT_PREFIX)) return id.removePrefix(BlueprintScene.OBJECT_PREFIX);
    return id;
  }

  /** The scene object showing an occurrence: a project or blueprint part, or a plain object of that name. */
  public static function occurrenceItem(scene:SceneSurface, id:String):Null<SceneItemView> {
    var item = scene.sceneObject(ProjectSceneId.of(id));
    if (item != null) return item;
    item = scene.sceneObject(BlueprintScene.objectId(id));
    return item ?? scene.sceneObject(id);
  }

  static function definitionCenter(centers:Null<ReadonlyMap<String, Array<Float>>>, definition:String):Array<Float> {
    final center = centers?.get(definition);
    return center ?? [0.0, 0.0, 0.0];
  }

  static function unionBounds(first:Null<Array<Float>>, second:Array<Float>):Array<Float> {
    if (first == null) return second.copy();
    return [
      Math.min(first[0], second[0]),
      Math.min(first[1], second[1]),
      Math.min(first[2], second[2]),
      Math.max(first[3], second[3]),
      Math.max(first[4], second[4]),
      Math.max(first[5], second[5])
    ];
  }

  /** Each occurrence's assembly frame, from its live pose where there is one and its authored place otherwise. */
  public static function solvedFrames(scene:SceneSurface, flat:AssemblyDefinition,
      centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float,
      livePose:(String) -> Null<ScenePoseOverride>):Map<String, AssemblyFrame> {
    final solved = Map<String, AssemblyFrame>();
    for (part in flat.occurrences) {
      final item = occurrenceItem(scene, part.id);
      if (item == null) throw 'Missing presentation scene occurrence "${part.id}"';
      final runtime = livePose(item.id);
      final position = runtime?.position ?? [item.x, item.y, item.z];
      var rotation = runtime?.rotation ?? item.rotation;
      if (rotation == null) rotation = [0, 0, 0, 1];
      final pose:AssemblyFrame = AssemblyFrame(0, 0, 0, rotation[0], rotation[1], rotation[2], rotation[3]);
      final center = definitionCenter(centers, part.definition);
      final delta = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      solved.set(part.id, AssemblyFrames.withTranslation(pose,
        position[0] / scale - delta.x,
        position[1] / scale - delta.y,
        position[2] / scale - delta.z));
    }
    return solved;
  }

  /** The scene poses that show an evaluated frame; it owns each generated occurrence's final transform in the view. */
  public static function scenePoses(scene:SceneSurface, flat:AssemblyDefinition, frame:PresentationFrame,
      centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float):Array<ScenePoseOverride> {
    final poses:Array<ScenePoseOverride> = [];
    for (part in flat.occurrences) {
      final pose = frame.poses.get(part.id);
      if (pose == null) continue;
      final center = definitionCenter(centers, part.definition);
      final world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      final item = occurrenceItem(scene, part.id);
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
  public static function apply(view:SceneView, target:ViewportPresentationTarget, frame:PresentationFrame,
      readOnly:Bool):Void {
    final scene = target.sceneSurface();
    if (readOnly) {
      view.clearSelectionOverrides();
      view.clearHoverOverrides();
    }
    for (id in frame.highlight) {
      final item = occurrenceItem(scene, id);
      if (item == null) continue;
      target.applyHighlightTint(view, item.id);
    }
    for (item in scene.sceneItems()) {
      final mode = frame.visibility.get(occurrenceId(item.id));
      if (mode == null || mode == Shown) continue;
      target.applyVisibilityMode(view, item.id, mode == Hidden);
    }
  }

  /**
   * Where `view` points the camera, or null when nothing it names is shown. `shownBounds` gives an object's displayed
   * bounds, null for a hidden one.
   */
  public static function focus(view:ViewCamera, scene:SceneSurface, definition:AssemblyDefinition,
      poses:Map<String, ScenePoseOverride>, scale:Float,
      shownBounds:(SceneItemView) -> Null<Array<Float>>):Null<ViewportPresentationFocus> {
    switch view {
      case Anchored(anchor, offset, size, yaw, pitch):
        final item = occurrenceItem(scene, anchor.occurrence);
        if (item == null) return null;
        final pose = poses.get(item.id);
        final center = pose?.position ?? [item.x, item.y, item.z];
        return ViewportPresentationFocus([
          center[0] + offset.x * scale,
          center[1] + offset.y * scale,
          center[2] + offset.z * scale
        ], size * scale, yaw, pitch);
      case Frame(select, yaw, pitch, margin):
        var bounds:Null<Array<Float>> = null;
        final flat = AssemblyDefinitionFlattener.flattenView(definition);
        for (selector in select) {
          for (id in PresentationCodec.resolve(flat, selector)) {
            final item = occurrenceItem(scene, id);
            final next = item == null ? null : shownBounds(item);
            if (next != null) bounds = unionBounds(bounds, next);
          }
        }
        if (bounds == null) return null;
        final point = [(bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2];
        final span = Math.max(bounds[3] - bounds[0], Math.max(bounds[4] - bounds[1], bounds[5] - bounds[2])) * margin;
        return ViewportPresentationFocus(point, span, yaw, pitch);
    }
  }

  /** The current camera, sections and explode as an authored view anchored to the first occurrence. */
  public static function captureView(id:String, label:String,
      context:CapturePresentationViewContext):PresentationView {
    final controller = context.controller;
    final frame = context.frame;
    final scene = context.scene;
    final camera = context.camera;
    final poses = context.poses;
    final scale = context.scale;
    final aspect = context.aspect;
    final selected = controller.record.views.filter(v -> v.id == frame.view)[0];
    final flat = AssemblyDefinitionFlattener.flattenView(controller.definition);
    final anchor = flat.occurrences[0].id;
    final item = occurrenceItem(scene, anchor);
    if (item == null) throw "Missing view anchor";
    final pose = poses.get(item.id);
    final center = pose?.position ?? [item.x, item.y, item.z];
    final factor = 0.5 / Math.tan(materia.scene.PerspectiveCamera.FOV_Y * Math.PI / 360) * 1.15 * Math.max(1,
      1 / aspect);
    final value = PresentationView(id, label, Anchored({occurrence: anchor, subtree: false},
      AssemblyVector((camera.targetX - center[0]) / scale,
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
    final view = controller.record.views.filter(candidate -> candidate.id == frame.view)[0];
    final display = view.displayTransform;
    if (display == null) return planes;
    final inverse = AssemblyFrames.inverse(display);
    return [for (plane in planes) {
      occurrence: null,
      point: AssemblyVector.of(AssemblyFrames.transformPoint(inverse,
        plane.point.x, plane.point.y, plane.point.z)),
      normal: AssemblyVector.of(AssemblyFrames.transformVector(inverse,
        plane.normal.x,
        plane.normal.y,
        plane.normal.z))
    }];
  }

  /** The offset to edit for an occurrence: a copy of its own, or a new one along parent Z. */
  public static function offsetDraft(record:AssemblyPresentation, occurrence:String, item:SceneItemView,
      scale:Float):ExplodeOffset {
    var draft:ExplodeOffset = {
      select: {occurrence: occurrence, subtree: false},
      direction: AssemblyVector(0, 0, 1),
      distance: Math.max(item.width, Math.max(item.height, item.depth)) * 2 / scale,
      stage: 1,
      source: Authored
    };
    for (offset in record.explode) {
      if (offset.select.occurrence == occurrence && !offset.select.subtree) {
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
    final copied = PresentationCopies.presentation(original.record);
    final nextExplode = [for (offset in copied.explode) if (offset.select.occurrence != draft.select.occurrence
      || offset.select.subtree != draft.select.subtree) offset];
    nextExplode.push(PresentationCopies.explodeOffset(draft));
    final record:AssemblyPresentation = {
      schemaVersion: copied.schemaVersion,
      definition: copied.definition,
      defaultView: copied.defaultView,
      views: copied.views,
      explode: nextExplode,
      procedures: copied.procedures
    };
    final next = PresentationController(original.definition, record);
    next.retainCursor(original);
    next.selectProcedure(null);
    next.setExplode(1);
    return next;
  }
}
