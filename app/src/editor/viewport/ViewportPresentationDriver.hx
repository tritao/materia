package app.editor.viewport;

import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import app.ui.EditorPerspectiveViewport;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import std.collections.ReadonlyMap;

/** Presentation state updates, camera framing, and explode-offset handle editing extracted from `EditorPerspectiveViewport`. */
class ViewportPresentationDriver {
  /** Drag an occurrence along its existing parent-frame direction; new offsets start along parent Z. */
  public static function beginOffsetEdit(vp:EditorPerspectiveViewport, id:Null<String>,
      save:(ExplodeOffset) -> Void):Bool {
    cancelOffsetEdit(vp);
    final controller = vp.presentation;
    if (!vp.editingEnabled() || controller == null || id == null || !ViewportPresentation.isAssemblyObject(id))
      return false;
    final item = vp.scene.object(id);
    if (item == null) return false;
    final occurrence = ViewportPresentation.occurrenceId(id);
    final draft = ViewportPresentation.offsetDraft(controller.record, occurrence, item, vp.presentationScale);
    vp.offsetOriginal = controller;
    vp.offsetSelectionRevision = vp.scene.selectionRevision;
    vp.offsetDraft = draft;
    vp.offsetSaved = save;
    previewOffset(vp, draft.distance);
    vp.preparePresentationFrame();
    final initial = vp.presentationFrame();
    if (initial == null) {
      cancelOffsetEdit(vp);
      return false;
    }
    final first = initial.poses.get(occurrence);
    if (first == null) {
      cancelOffsetEdit(vp);
      return false;
    }
    final before = [first.x, first.y, first.z];
    final distance = draft.distance;
    previewOffset(vp, distance + 1);
    vp.preparePresentationFrame();
    final extended = vp.presentationFrame();
    if (extended == null) {
      cancelOffsetEdit(vp);
      return false;
    }
    final second = extended.poses.get(occurrence);
    if (second == null) {
      cancelOffsetEdit(vp);
      return false;
    }
    vp.offsetAxis = [second.x - before[0], second.y - before[1], second.z - before[2]];
    previewOffset(vp, distance);
    vp.offsetHandleLength = Math.max(vp.camera.distance * 0.12,
      Math.max(item.width, Math.max(item.height, item.depth)));
    vp.host.requestFrame();
    return true;
  }

  public static function previewOffset(vp:EditorPerspectiveViewport, distance:Float):Void {
    final original = vp.offsetOriginal;
    final draft = vp.offsetDraft;
    if (original == null || draft == null) return;
    final updatedDraft = ViewportPresentation.withDistance(draft, distance);
    vp.offsetDraft = updatedDraft;
    vp.setPresentationController(ViewportPresentation.withOffset(original, updatedDraft));
    vp.presentationRevision = "";
    vp.presentationResult = null;
    vp.lightingRevision++;
    vp.host.requestFrame();
  }

  public static function cancelOffsetEdit(vp:EditorPerspectiveViewport):Void {
    if (vp.offsetOriginal != null) vp.setPresentationController(vp.offsetOriginal);
    vp.offsetOriginal = null;
    vp.offsetDraft = null;
    vp.offsetSaved = null;
    vp.offsetAxis = [];
    vp.presentationRevision = "";
    vp.presentationResult = null;
    vp.lightingRevision++;
    vp.host.requestFrame();
  }

  public static function finishOffsetEdit(vp:EditorPerspectiveViewport, keep:Bool):Void {
    final draft = vp.offsetDraft;
    final save = vp.offsetSaved;
    cancelOffsetEdit(vp);
    if (keep && draft != null && save != null) {
      final activePresentation = vp.presentation;
      if (activePresentation != null) {
        activePresentation.selectProcedure(null);
        activePresentation.setExplode(1);
      }
      save(draft);
    }
  }

  public static function offsetHandle(vp:EditorPerspectiveViewport, width:Float, height:Float):Null<Array<Float>> {
    final draft = vp.offsetDraft;
    if (draft == null || vp.offsetAxis.length != 3) return null;
    final item = ViewportPresentation.occurrenceItem(vp.scene, draft.select.occurrence);
    if (item == null) return null;
    final pose = vp.presentationPoseById.get(item.id);
    final at = pose == null ? [item.x, item.y, item.z] : pose.position;
    final start = vp.camera.project(at[0], at[1], at[2], width, height);
    final end = vp.camera.project(at[0] + vp.offsetAxis[0] * vp.offsetHandleLength,
      at[1] + vp.offsetAxis[1] * vp.offsetHandleLength,
      at[2] + vp.offsetAxis[2] * vp.offsetHandleLength,
      width,
      height);
    return start == null || end == null ? null : [start.x, start.y, end.x, end.y];
  }

  public static function paintOffset(vp:EditorPerspectiveViewport, canvas:Canvas, width:Float, height:Float):Void {
    if (!vp.editingEnabled()) return;
    final handle = offsetHandle(vp, width, height);
    if (handle == null) return;
    final path = PathBuilder();
    path.moveTo(handle[0], handle[1]).lineTo(handle[2], handle[3]);
    final color = Color.rgba(1, 0.55, 0.1, 1);
    canvas.strokeTransient(path.build(), color, 3);
    canvas.fillRect(Rect(handle[2] - 6, handle[3] - 6, 12, 12), color);
  }

  public static function setPresentation(vp:EditorPerspectiveViewport, record:Null<AssemblyPresentation>,
      definition:Null<AssemblyDefinition>, centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float,
      readOnly:Bool):Void {
    // Ordinary editor refreshes rebind the same generated record while the preview owns a temporary controller.
    if (vp.offsetOriginal != null && vp.offsetOriginal.matchesSource(record, definition) && !readOnly) {
      return;
    }
    if (vp.offsetOriginal != null) cancelOffsetEdit(vp);
    vp.readOnly = readOnly;
    final current = vp.presentation;
    if (current == null && (record == null || definition == null)) return;
    if (current != null && current.matchesSource(record, definition)) return;
    final next = record == null || definition == null ? null : PresentationController(definition, record);
    if (next != null && current != null && definition != null && current.matchesDefinition(definition)) {
      next.retainCursor(current);
    }
    vp.setPresentationController(next);
    vp.presentationCenters = centers;
    vp.presentationScale = scale;
    vp.presentationRevision = "";
    vp.presentationResult = null;
    vp.presentationCameraDirty = true;
    vp.presentationTarget = null;
    vp.lightingRevision++;
    vp.host.requestFrame();
  }

  public static function selectView(vp:EditorPerspectiveViewport, id:String):Void {
    if (vp.offsetOriginal != null) cancelOffsetEdit(vp);
    final controller = vp.presentation;
    if (controller == null) return;
    controller.selectView(id);
    vp.presentationCameraDirty = true;
    vp.presentationTarget = null;
    vp.inspectionZoom = 1;
    vp.clearHover();
    vp.lightingRevision++;
    vp.host.requestFrame();
  }

  public static function reset(vp:EditorPerspectiveViewport):Void {
    if (vp.offsetOriginal != null) cancelOffsetEdit(vp);
    final controller = vp.presentation;
    if (controller == null) {
      vp.resetView();
      return;
    }
    controller.reset();
    // The next frame places the camera; a transition still running would move it away again.
    vp.camera.stopTransition();
    vp.presentationCameraDirty = true;
    vp.presentationTarget = null;
    vp.inspectionZoom = 1;
    vp.orbitPivot = null;
    vp.clearHover();
    vp.lightingRevision++;
    vp.host.requestFrame();
  }

  public static function updatePresentation(vp:EditorPerspectiveViewport):Void {
    final controller = vp.presentation;
    if (controller == null) {
      vp.presentationResult = null;
      vp.presentationPoses = [];
      vp.presentationPoseById = [];
      return;
    }
    final cursor = controller.cursor;
    final animating = controller.animating;
    final key = vp.scene.visualRevision + ":" + vp.runtimeRevision + ":" + vp.simulationActive
      + ":" + vp.presentationGeometryFingerprint;
    if (vp.presentationResult != null && key == vp.presentationInputKey && controller == vp.presentationInputController
      && cursor == vp.presentationInputCursor && animating == vp.presentationInputAnimating) {
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(controller.definition);
    final solved = ViewportPresentation.solvedFrames(vp.scene, flat, vp.presentationCenters, vp.presentationScale,
      vp.simulationActive ? vp.simulationPoseById : null);
    var result = controller.evaluate(solved, vp.presentationGeometryFingerprint, vp.simulationActive);
    if (result.jointOverrides.keys().hasNext()) {
      final solve = vp.solvePresentationJoints;
      if (solve == null) throw "Procedure joint motions require an engineering pose provider";
      result = controller.evaluate(solve(result.jointOverrides), vp.presentationGeometryFingerprint,
        vp.simulationActive);
    }
    final nextPoses = ViewportPresentation.scenePoses(vp.scene, flat, result, vp.presentationCenters,
      vp.presentationScale);
    final nextPoseById:Map<String, SimulationPoseVisual> = [];
    for (pose in nextPoses) nextPoseById.set(pose.id, pose);
    if (vp.simulationActive) {
      for (live in vp.simulationPoses) {
        if (!nextPoseById.exists(live.id)) {
          nextPoseById.set(live.id, live);
          nextPoses.push(live);
        }
      }
    }
    vp.presentationPoses = nextPoses;
    vp.presentationPoseById = nextPoseById;
    vp.presentationResult = result;
    vp.cameraController.clearTransformCache();
    vp.presentationInputKey = key;
    vp.presentationInputController = controller;
    vp.presentationInputCursor = cursor;
    vp.presentationInputAnimating = animating;
    vp.presentationRevision = key + ":" + ++vp.presentationFrameSerial;
  }

  public static function updateCamera(vp:EditorPerspectiveViewport):Void {
    final frame = vp.presentationResult;
    if (frame == null) return;
    // Step transport changes geometry, not camera intent. Reframe only on an explicit
    // view change/reset; framing moving or disappearing parts causes camera jumps.
    final reframe = vp.presentationCameraDirty || vp.presentationTarget == null
      || vp.presentationCameraView != frame.view;
    if (!reframe) {
      if (frame.camera is Frame(_, _, _, _)) {
        return;
      }
    }
    final controller = vp.presentation;
    if (controller == null) return;
    final focus = ViewportPresentation.focus(frame.camera, vp.scene, controller.definition, vp.presentationPoseById,
      vp.presentationScale,
      item -> !vp.scene.isVisible(item.id) || vp.presentationHidden(item.id) ? null : vp.displayBounds(item));
    if (focus == null) return;
    final point = focus.point;
    final previous = vp.presentationTarget;
    if (reframe || previous == null) {
      vp.camera.setAngle(focus.yaw, focus.pitch);
      vp.camera.setTarget(point[0],
        point[1],
        point[2],
        Math.max(0.0001,
        focus.span * 0.5 / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360) * 1.15 * Math.max(1,
        1 / vp.aspect())));
      vp.presentationCameraDirty = false;
    } else {
      final dx = point[0] - previous[0];
      final dy = point[1] - previous[1];
      final dz = point[2] - previous[2];
      vp.camera.setTarget(vp.camera.targetX + dx, vp.camera.targetY + dy, vp.camera.targetZ + dz, vp.camera.distance);
      if (vp.orbitPivot != null) {
        vp.orbitPivot[0] += dx;
        vp.orbitPivot[1] += dy;
        vp.orbitPivot[2] += dz;
      }
    }
    vp.presentationTarget = point;
    vp.presentationCameraView = frame.view;
  }

  public static function selectProcedure(vp:EditorPerspectiveViewport, id:Null<String>):Void {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return;
    controller.selectProcedure(id);
    if (id != null) vp.presentationControlsExpanded = true;
    procedureChanged(vp);
  }

  public static function nextStep(vp:EditorPerspectiveViewport):Void {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return;
    controller.next();
    procedureChanged(vp);
  }

  public static function previousStep(vp:EditorPerspectiveViewport):Void {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return;
    controller.previous();
    procedureChanged(vp);
  }

  public static function restartProcedure(vp:EditorPerspectiveViewport):Void {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return;
    controller.restart();
    procedureChanged(vp);
  }

  static function procedureChanged(vp:EditorPerspectiveViewport):Void {
    vp.clearHover();
    vp.host.requestFrame();
  }

  public static function advance(vp:EditorPerspectiveViewport, seconds:Float):Bool {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return false;
    final changed = controller.advance(seconds);
    if (changed) {
      vp.clearHover();
      vp.host.requestFrame();
    }
    return changed;
  }

  public static function setExplode(vp:EditorPerspectiveViewport, value:Float):Void {
    final controller = vp.presentation;
    if (controller == null || vp.simulationActive) return;
    controller.setExplode(value);
    vp.clearHover();
    vp.host.requestFrame();
  }

  public static function setZoom(vp:EditorPerspectiveViewport, zoom:Float):Void {
    final next = Math.max(0.2, Math.min(8, zoom));
    if (next != vp.inspectionZoom) {
      vp.inspectionZoom = next;
      vp.lightingRevision++;
      vp.host.requestFrame();
    }
  }

  public static function captureView(vp:EditorPerspectiveViewport, id:String, label:String):PresentationView {
    vp.preparePresentationFrame();
    final controller = vp.presentation;
    final frame = vp.presentationResult;
    if (controller == null || frame == null) throw "No assembly presentation to save";
    return ViewportPresentation.captureView(id, label, {
      controller: controller,
      frame: frame,
      scene: vp.scene,
      camera: vp.camera,
      poses: vp.presentationPoseById,
      scale: vp.presentationScale,
      aspect: vp.aspect()
    });
  }
}
