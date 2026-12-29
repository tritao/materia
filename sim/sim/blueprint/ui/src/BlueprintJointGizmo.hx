package materia.sim.blueprint.ui;

import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPose;
import materia.kinematics.AssemblyMateInference.InferredJointKind;
import materia.kinematics.AssemblyMateInference.InferredMateJoint;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintKinematicController.FlexibleSubAssemblyJointState;
import materia.sim.blueprint.ui.BlueprintKinematicController.KinematicJointState;
import materia.spatial.LengthUnit;

/** 3D visual and interaction descriptor for one explicit or inferred kinematic joint gizmo handle (world metres). */
typedef JointGizmoHandle = {
  final jointKey:String;
  final id:Null<String>;
  final label:String;
  final kind:String;
  final unit:String;
  final fromOccurrence:String;
  final toOccurrence:String;
  final pivot:Array<Float>;
  final handlePosition:Array<Float>;
  final axis:Array<Float>;
  final tangentU:Array<Float>;
  final tangentV:Array<Float>;
  final trackStart:Array<Float>;
  final trackEnd:Array<Float>;
  final ringRadiusM:Float;
  final min:Null<Float>;
  final max:Null<Float>;
  final sliderMin:Float;
  final sliderMax:Float;
  final home:Float;
  final value:Float;
  final previewValue:Float;
  final isPreviewDirty:Bool;
  final isActive:Bool;
  final isInferred:Bool;
  final inferredMateIds:Array<String>;
}

private class ActiveJointDrag {
  public final jointKey:String;
  public final kind:String;
  public final isInferred:Bool;
  public final toOccurrence:String;
  public final pivot:Array<Float>;
  public final axis:Array<Float>;
  public final tangentU:Array<Float>;
  public final tangentV:Array<Float>;
  public final startValue:Float;
  public var previousAngleDeg:Float;
  public var accumulatedDeltaDeg:Float;

  public function new(handle:JointGizmoHandle, public final startCoord:Float,
      public final grabAssemblyUnits:Array<Float>, public final pivotAssemblyUnits:Array<Float>,
      public final leverUnits:Float, public final metresPerUnit:Float) {
    this.jointKey = handle.jointKey;
    this.kind = handle.kind;
    this.isInferred = handle.isInferred;
    this.toOccurrence = handle.toOccurrence;
    this.pivot = handle.pivot.copy();
    this.axis = handle.axis.copy();
    this.tangentU = handle.tangentU.copy();
    this.tangentV = handle.tangentV.copy();
    this.startValue = handle.previewValue;
    this.previousAngleDeg = startCoord;
    this.accumulatedDeltaDeg = 0.0;
  }
}

/**
 * 3D kinematic joint-drag gizmo controller for ADR-006 `BlueprintAssemblySession`.
 *
 * Computes world-space handle descriptors for BOTH explicit kinematic mates (`prismatic`,
 * `revolute`, `continuous`) AND inferred 1-DOF joints from `EvaluatedAssembly.inferredJoints`
 * (`planar + coaxial -> Revolute`, `2x planar -> Prismatic`), supports ray-pick handle selection,
 * and drives live motion along the joint axis or around the joint pivot without dirtying `.assembly.hxon`.
 */
class BlueprintJointGizmo {
  public static inline final DEFAULT_PICK_RADIUS_M:Float = 0.06;
  public static inline final DEFAULT_RING_RADIUS_M:Float = 0.06;
  public static inline final MIN_PRISMATIC_SPAN_M:Float = 0.08;
  static inline final INFERRED_PRISMATIC_HALF_RANGE:Float = 150.0;
  static inline final INFERRED_LEVER_UNITS:Float = 100.0;

  var activeDrag:Null<ActiveJointDrag> = null;
  var inferredPreviewValues:Map<String, Float> = Map();

  public private(set) var hoveredJointKey:Null<String> = null;
  public private(set) var revision:Int = 0;

  public function new(final session:BlueprintAssemblySession) {}

  /** Whether a 3D pointer drag is currently in progress. */
  public function isDragging():Bool return activeDrag != null;

  /** Key of the kinematic joint currently being dragged, or null when idle. */
  public function activeJointKey():Null<String> return activeDrag?.jointKey;

  /** Update hovered handle key for viewport highlight feedback. */
  public function setHoveredJointKey(jointKey:Null<String>):Void {
    if (hoveredJointKey == jointKey) return;
    hoveredJointKey = jointKey;
    touch();
  }

  /**
   * Build 3D handle descriptors for every explicit kinematic mate (`prismatic`, `revolute`,
   * `continuous`) AND every inferred 1-DOF joint in `EvaluatedAssembly.inferredJoints`.
   */
  public function gizmoHandles():Array<JointGizmoHandle> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return [];

    final joints = session.kinematicJoints();
    final out:Array<JointGizmoHandle> = [];
    final explicitChildOccs = Map<String, Bool>();
    for (joint in joints) {
      final mate = findMateForJoint(assembly, joint);
      if (mate == null) continue;
      final handle = buildHandle(assembly, joint, mate);
      if (handle != null) {
        out.push(handle);
        explicitChildOccs.set(handle.toOccurrence, true);
      }
    }

    for (inferred in assembly.inferredJoints) {
      if (explicitChildOccs.exists(inferred.childBody)) continue;
      final handle = buildInferredHandle(assembly, inferred);
      if (handle != null) out.push(handle);
    }

    for (flex in session.flexibleSubAssemblyJoints()) {
      final handle = buildFlexibleHandle(assembly, flex);
      if (handle != null) out.push(handle);
    }
    return out;
  }

  function buildFlexibleHandle(assembly:EvaluatedAssembly,
      flex:FlexibleSubAssemblyJointState):Null<JointGizmoHandle> {
    final occ = assembly.occurrence(flex.occurrenceId);
    if (occ == null) return null;
    final w = occ.pose.transformVector(flex.axisVec[0], flex.axisVec[1], flex.axisVec[2]);
    final axis = normalize3(w.x, w.y, w.z);
    if (axis == null) return null;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final pivot = [occ.pose.ox * scale, occ.pose.oy * scale, occ.pose.oz * scale];
    final basis = orthonormalPlaneBasis(axis);
    final isPrismatic = flex.kind == "prismatic";
    final handlePos = if (isPrismatic) {
      final offsetM = flex.previewValue * scale;
      [pivot[0] + axis[0] * offsetM, pivot[1] + axis[1] * offsetM, pivot[2] + axis[2] * offsetM];
    } else {
      pivot.copy();
    };
    final trackStart = if (isPrismatic) {
      final loM = flex.sliderMin * scale;
      [pivot[0] + axis[0] * loM, pivot[1] + axis[1] * loM, pivot[2] + axis[2] * loM];
    } else {
      pivot.copy();
    };
    final trackEnd = if (isPrismatic) {
      final hiM = flex.sliderMax * scale;
      [pivot[0] + axis[0] * hiM, pivot[1] + axis[1] * hiM, pivot[2] + axis[2] * hiM];
    } else {
      pivot.copy();
    };
    return {
      jointKey: flex.key,
      id: flex.key,
      label: flex.label,
      kind: flex.kind,
      unit: flex.unit,
      fromOccurrence: flex.occurrenceId,
      toOccurrence: flex.toOccurrence != "" ? flex.toOccurrence : flex.occurrenceId,
      pivot: pivot,
      handlePosition: handlePos,
      axis: axis,
      tangentU: basis.u,
      tangentV: basis.v,
      trackStart: trackStart,
      trackEnd: trackEnd,
      ringRadiusM: DEFAULT_RING_RADIUS_M,
      min: flex.min,
      max: flex.max,
      sliderMin: flex.sliderMin,
      sliderMax: flex.sliderMax,
      home: flex.home,
      value: flex.value,
      previewValue: flex.previewValue,
      isPreviewDirty: flex.isPreviewDirty,
      isActive: activeDrag != null && activeDrag.jointKey == flex.key,
      isInferred: false,
      inferredMateIds: []
    };
  }

  /** Ray-pick the closest kinematic joint handle within `maxDistanceM` (metres) of `(rayOrigin, rayDir)`. */
  public function pickJointHandle(rayOrigin:Array<Float>, rayDir:Array<Float>,
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):Null<JointGizmoHandle> {
    if (rayOrigin.length < 3 || rayDir.length < 3 || !Math.isFinite(maxDistanceM) || maxDistanceM <= 0.0) {
      return null;
    }
    final dir = normalize3(rayDir[0], rayDir[1], rayDir[2]);
    if (dir == null) return null;

    var best:Null<JointGizmoHandle> = null;
    var bestDist = maxDistanceM;

    for (handle in gizmoHandles()) {
      final dist = handleRayDistance(handle, rayOrigin, dir);
      if (dist != null && dist <= bestDist) {
        best = handle;
        bestDist = dist;
      }
    }
    return best;
  }

  /** Begin a continuous 3D pointer drag on `jointKey` from an initial world ray `(rayOrigin, rayDir)`. */
  public function beginDrag(jointKey:String, rayOrigin:Array<Float>,
      rayDir:Array<Float>):Result<JointGizmoHandle, String> {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return Err("No open blueprint assembly");
    if (rayOrigin.length < 3 || rayDir.length < 3) return Err("Invalid 3D drag ray");
    final dir = normalize3(rayDir[0], rayDir[1], rayDir[2]);
    if (dir == null) return Err("Zero-length drag ray direction");

    var handle:Null<JointGizmoHandle> = null;
    for (candidate in gizmoHandles()) {
      if (candidate.jointKey == jointKey || (candidate.id != null && candidate.id == jointKey)) {
        handle = candidate;
        break;
      }
    }
    if (handle == null) return Err('Unknown kinematic joint "$jointKey"');

    final startCoord = projectRayToCoordinate(handle.kind, handle.pivot, handle.axis, handle.tangentU,
      handle.tangentV, rayOrigin, dir);
    if (startCoord == null) return Err('Pointer ray is parallel to joint "${handle.jointKey}" drag constraint');

    final metresPerUnit = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final pivotUnits = [
      handle.pivot[0] / metresPerUnit,
      handle.pivot[1] / metresPerUnit,
      handle.pivot[2] / metresPerUnit
    ];
    var grabUnits = pivotUnits.copy();
    if (handle.isInferred) {
      final childOcc = assembly.occurrence(handle.toOccurrence);
      if (handle.kind == "prismatic") {
        if (childOcc != null) grabUnits = [childOcc.pose.ox, childOcc.pose.oy, childOcc.pose.oz];
      } else {
        grabUnits = [
          pivotUnits[0] + handle.tangentU[0] * INFERRED_LEVER_UNITS,
          pivotUnits[1] + handle.tangentU[1] * INFERRED_LEVER_UNITS,
          pivotUnits[2] + handle.tangentU[2] * INFERRED_LEVER_UNITS
        ];
      }
      _ = try session.beginConstrainedDrag(handle.toOccurrence, grabUnits[0], grabUnits[1], grabUnits[2]);
    }

    activeDrag = ActiveJointDrag(handle, startCoord, grabUnits, pivotUnits, INFERRED_LEVER_UNITS, metresPerUnit);
    touch();
    return Ok(handle);
  }

  /** Ray-pick a joint handle and immediately begin dragging it, returning the picked handle or null. */
  public function beginDragAtRay(rayOrigin:Array<Float>, rayDir:Array<Float>,
      maxDistanceM:Float = DEFAULT_PICK_RADIUS_M):Null<JointGizmoHandle> {
    final picked = pickJointHandle(rayOrigin, rayDir, maxDistanceM);
    if (picked == null) return null;
    return switch beginDrag(picked.jointKey, rayOrigin, rayDir) {
      case Ok(handle): handle;
      case Err(_): null;
    };
  }

  /**
   * Update the active 3D joint drag with the current pointer ray `(rayOrigin, rayDir)`.
   * Explicit joints drive `BlueprintAssemblySession.setJointPreview(...)`; inferred 1-DOF joints
   * drive live constrained drag along the inferred axis/rotation with zero OCCT recompilation.
   */
  public function updateDrag(rayOrigin:Array<Float>, rayDir:Array<Float>):Result<Float, String> {
    final drag = activeDrag;
    if (drag == null) return Err("No active joint gizmo drag");
    if (rayOrigin.length < 3 || rayDir.length < 3) return Err("Invalid 3D drag ray");
    final dir = normalize3(rayDir[0], rayDir[1], rayDir[2]);
    if (dir == null) return Err("Zero-length drag ray direction");

    final coord = projectRayToCoordinate(drag.kind, drag.pivot, drag.axis, drag.tangentU, drag.tangentV,
      rayOrigin, dir);
    if (coord == null) {
      final current = currentPreviewValue(drag.jointKey) ?? drag.startValue;
      return Ok(current);
    }

    final targetValue = if (drag.kind == "prismatic") {
      drag.startValue + (coord - drag.startCoord);
    } else {
      final stepDeg = wrapSigned180(coord - drag.previousAngleDeg);
      drag.previousAngleDeg = coord;
      drag.accumulatedDeltaDeg += stepDeg;
      drag.startValue + drag.accumulatedDeltaDeg;
    };

    if (drag.isInferred) {
      final delta = targetValue - drag.startValue;
      final target = if (drag.kind == "prismatic") {
        final deltaUnits = delta * CadSceneGeometry.METRES_PER_MILLIMETRE / drag.metresPerUnit;
        [
          drag.grabAssemblyUnits[0] + drag.axis[0] * deltaUnits,
          drag.grabAssemblyUnits[1] + drag.axis[1] * deltaUnits,
          drag.grabAssemblyUnits[2] + drag.axis[2] * deltaUnits
        ];
      } else {
        final rad = delta * Math.PI / 180.0;
        final c = Math.cos(rad);
        final s = Math.sin(rad);
        [
          drag.pivotAssemblyUnits[0] + (drag.tangentU[0] * c + drag.tangentV[0] * s) * drag.leverUnits,
          drag.pivotAssemblyUnits[1] + (drag.tangentU[1] * c + drag.tangentV[1] * s) * drag.leverUnits,
          drag.pivotAssemblyUnits[2] + (drag.tangentU[2] * c + drag.tangentV[2] * s) * drag.leverUnits
        ];
      };
      _ = try session.updateConstrainedDrag(target[0], target[1], target[2]);
      inferredPreviewValues.set(drag.jointKey, targetValue);
      touch();
      return Ok(targetValue);
    }

    final flexParts = drag.jointKey.splitOnce("::");
    if (flexParts != null && flexParts.before != "" && flexParts.after != "") {
      final applied = try session.setFlexibleJointPreview(flexParts.before, flexParts.after, targetValue);
      touch();
      return Ok(applied);
    }

    final applied = try session.setJointPreview(drag.jointKey, targetValue);
    touch();
    return Ok(applied);
  }

  /** Finish the active joint drag, keeping the live preview coordinate in the 3D scene. */
  public function endDrag():Void {
    final drag = activeDrag;
    if (drag == null) return;
    activeDrag = null;
    if (drag.isInferred && session.constrainedDragActive) {
      session.finishConstrainedDragPreview();
    }
    touch();
  }

  /** Cancel the active joint drag and restore the joint's pre-drag preview coordinate. */
  public function cancelDrag():Result<Float, String> {
    final drag = activeDrag;
    if (drag == null) return Err("No active joint gizmo drag");
    activeDrag = null;
    if (drag.isInferred) {
      session.cancelConstrainedDrag();
      if (Math.abs(drag.startValue) <= 1e-9) inferredPreviewValues.remove(drag.jointKey);
      else inferredPreviewValues.set(drag.jointKey, drag.startValue);
      touch();
      return Ok(drag.startValue);
    }
    final flexParts = drag.jointKey.splitOnce("::");
    if (flexParts != null && flexParts.before != "" && flexParts.after != "") {
      final restored = session.setFlexibleJointPreview(flexParts.before, flexParts.after, drag.startValue);
      touch();
      return restored;
    }
    final restored = session.setJointPreview(drag.jointKey, drag.startValue);
    touch();
    return restored;
  }

  /** Reset internal drag/hover state without mutating the assembly (used on close/reopen). */
  public function reset():Void {
    if (activeDrag == null && hoveredJointKey == null && !hasInferredPreviews()) return;
    activeDrag = null;
    hoveredJointKey = null;
    inferredPreviewValues = Map();
    touch();
  }

  function hasInferredPreviews():Bool {
    for (_ in inferredPreviewValues.keys()) return true;
    return false;
  }

  function buildHandle(assembly:EvaluatedAssembly, joint:KinematicJointState,
      mate:AssemblyMate):Null<JointGizmoHandle> {
    final fromParsed = splitPortRef(mate.from);
    final toParsed = splitPortRef(mate.to);
    if (fromParsed == null || toParsed == null) return null;
    final parentOcc = assembly.occurrence(fromParsed.occId);
    final childOcc = assembly.occurrence(toParsed.occId);
    if (parentOcc == null || childOcc == null) return null;

    final frame = resolveWorldJointFrame(parentOcc, fromParsed.portName, childOcc, toParsed.portName);
    final w = frame.transformVector(mate.axisX, mate.axisY, mate.axisZ);
    final axis = normalize3(w.x, w.y, w.z);
    if (axis == null) return null;

    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final pivot = [frame.ox * scale, frame.oy * scale, frame.oz * scale];
    final basis = orthonormalPlaneBasis(axis);
    final isPrismatic = joint.kind == "prismatic";

    final handlePos = if (isPrismatic) {
      final offsetM = joint.previewValue * scale;
      [pivot[0] + axis[0] * offsetM, pivot[1] + axis[1] * offsetM, pivot[2] + axis[2] * offsetM];
    } else {
      pivot.copy();
    };

    final trackStart = if (isPrismatic) {
      final loM = joint.sliderMin * scale;
      [pivot[0] + axis[0] * loM, pivot[1] + axis[1] * loM, pivot[2] + axis[2] * loM];
    } else {
      pivot.copy();
    };
    final trackEnd = if (isPrismatic) {
      final hiM = joint.sliderMax * scale;
      [pivot[0] + axis[0] * hiM, pivot[1] + axis[1] * hiM, pivot[2] + axis[2] * hiM];
    } else {
      pivot.copy();
    };

    return {
      jointKey: joint.key,
      id: joint.id,
      label: joint.label,
      kind: joint.kind,
      unit: joint.unit,
      fromOccurrence: fromParsed.occId,
      toOccurrence: toParsed.occId,
      pivot: pivot,
      handlePosition: handlePos,
      axis: axis,
      tangentU: basis.u,
      tangentV: basis.v,
      trackStart: trackStart,
      trackEnd: trackEnd,
      ringRadiusM: DEFAULT_RING_RADIUS_M,
      min: joint.min,
      max: joint.max,
      sliderMin: joint.sliderMin,
      sliderMax: joint.sliderMax,
      home: joint.home,
      value: joint.value,
      previewValue: joint.previewValue,
      isPreviewDirty: joint.isPreviewDirty,
      isActive: activeDrag != null && activeDrag.jointKey == joint.key,
      isInferred: false,
      inferredMateIds: []
    };
  }

  function buildInferredHandle(assembly:EvaluatedAssembly, inferred:InferredMateJoint):Null<JointGizmoHandle> {
    final axis = normalize3(inferred.axis.x, inferred.axis.y, inferred.axis.z);
    if (axis == null) return null;

    final metresPerUnit = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final pivot = [
      inferred.pivot.x * metresPerUnit,
      inferred.pivot.y * metresPerUnit,
      inferred.pivot.z * metresPerUnit
    ];
    final basis = orthonormalPlaneBasis(axis);
    final isPrismatic = inferred.kind == InferredJointKind.Prismatic;
    final kindStr = (inferred.kind:String);
    final unit = isPrismatic ? "mm" : "deg";
    final previewVal = inferredPreviewValues.get(inferred.id) ?? 0.0;
    final sliderMin = isPrismatic ? -INFERRED_PRISMATIC_HALF_RANGE : -180.0;
    final sliderMax = isPrismatic ? INFERRED_PRISMATIC_HALF_RANGE : 180.0;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;

    final handlePos = if (isPrismatic) {
      final offsetM = previewVal * scale;
      [pivot[0] + axis[0] * offsetM, pivot[1] + axis[1] * offsetM, pivot[2] + axis[2] * offsetM];
    } else {
      pivot.copy();
    };
    final trackStart = if (isPrismatic) {
      final loM = sliderMin * scale;
      [pivot[0] + axis[0] * loM, pivot[1] + axis[1] * loM, pivot[2] + axis[2] * loM];
    } else {
      pivot.copy();
    };
    final trackEnd = if (isPrismatic) {
      final hiM = sliderMax * scale;
      [pivot[0] + axis[0] * hiM, pivot[1] + axis[1] * hiM, pivot[2] + axis[2] * hiM];
    } else {
      pivot.copy();
    };

    return {
      jointKey: inferred.id,
      id: inferred.id,
      label: '${inferred.childBody} ($kindStr)',
      kind: kindStr,
      unit: unit,
      fromOccurrence: inferred.parentBody,
      toOccurrence: inferred.childBody,
      pivot: pivot,
      handlePosition: handlePos,
      axis: axis,
      tangentU: basis.u,
      tangentV: basis.v,
      trackStart: trackStart,
      trackEnd: trackEnd,
      ringRadiusM: DEFAULT_RING_RADIUS_M,
      min: null,
      max: null,
      sliderMin: sliderMin,
      sliderMax: sliderMax,
      home: 0.0,
      value: 0.0,
      previewValue: previewVal,
      isPreviewDirty: Math.abs(previewVal) > 1e-6,
      isActive: activeDrag != null && activeDrag.jointKey == inferred.id,
      isInferred: true,
      inferredMateIds: [for (m in inferred.mateIds) m]
    };
  }

  function resolveWorldJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String,
      childOcc:ResolvedOccurrence, toPortName:String):BlueprintPose {
    final fromWorld = session.resolvePortWorldPose(parentOcc, fromPortName);
    if (fromWorld != null) return fromWorld;
    final toWorld = session.resolvePortWorldPose(childOcc, toPortName);
    if (toWorld != null) return toWorld;
    return BlueprintPose(childOcc.pose.ox, childOcc.pose.oy, childOcc.pose.oz,
      parentOcc.pose.xx, parentOcc.pose.xy, parentOcc.pose.xz,
      parentOcc.pose.yx, parentOcc.pose.yy, parentOcc.pose.yz,
      parentOcc.pose.zx, parentOcc.pose.zy, parentOcc.pose.zz);
  }

  function currentPreviewValue(jointKey:String):Null<Float> {
    final inferred = inferredPreviewValues.get(jointKey);
    if (inferred != null) return inferred;
    for (joint in session.kinematicJoints()) {
      if (joint.key == jointKey) return joint.previewValue;
    }
    return null;
  }

  static function findMateForJoint(assembly:EvaluatedAssembly, joint:KinematicJointState):Null<AssemblyMate> {
    for (mate in assembly.mates) {
      if (!mate.isKinematic()) continue;
      if (joint.id != null && mate.id == joint.id) return mate;
      if (mate.from == joint.from && mate.to == joint.to) return mate;
    }
    return null;
  }

  /**
   * Project a pointer ray onto a prismatic axis (millimetres along axis from pivot)
   * or onto a revolute plane perpendicular to axis through pivot (signed degrees around axis).
   */
  static function projectRayToCoordinate(kind:String, pivot:Array<Float>, axis:Array<Float>,
      tangentU:Array<Float>, tangentV:Array<Float>, rayOrigin:Array<Float>, rayDir:Array<Float>):Null<Float> {
    final ox = rayOrigin[0] - pivot[0];
    final oy = rayOrigin[1] - pivot[1];
    final oz = rayOrigin[2] - pivot[2];
    final slope = rayDir[0] * axis[0] + rayDir[1] * axis[1] + rayDir[2] * axis[2];

    if (kind == "prismatic") {
      final denom = 1.0 - slope * slope;
      if (denom < 1e-6) return null;
      final oa = ox * axis[0] + oy * axis[1] + oz * axis[2];
      final od = ox * rayDir[0] + oy * rayDir[1] + oz * rayDir[2];
      final alongM = (oa - slope * od) / denom;
      final rayT = alongM * slope - od;
      if (rayT < 0.0) return null;
      return alongM * 1000.0;
    }

    if (Math.abs(slope) < 1e-6) return null;
    final oa = ox * axis[0] + oy * axis[1] + oz * axis[2];
    final rayT = -oa / slope;
    if (rayT < 0.0) return null;

    final hx = ox + rayDir[0] * rayT;
    final hy = oy + rayDir[1] * rayT;
    final hz = oz + rayDir[2] * rayT;
    final radiusSq = hx * hx + hy * hy + hz * hz;
    if (radiusSq <= 1e-12) return null;

    final uComp = hx * tangentU[0] + hy * tangentU[1] + hz * tangentU[2];
    final vComp = hx * tangentV[0] + hy * tangentV[1] + hz * tangentV[2];
    return Math.atan2(vComp, uComp) * 180.0 / Math.PI;
  }

  static function handleRayDistance(handle:JointGizmoHandle, rayOrigin:Array<Float>,
      rayDir:Array<Float>):Null<Float> {
    if (handle.kind == "prismatic") {
      final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
      final halfSpan = MIN_PRISMATIC_SPAN_M * 0.5;
      final loM = Math.min(handle.sliderMin * scale, handle.previewValue * scale - halfSpan);
      final hiM = Math.max(handle.sliderMax * scale, handle.previewValue * scale + halfSpan);
      final segA = [
        handle.pivot[0] + handle.axis[0] * loM,
        handle.pivot[1] + handle.axis[1] * loM,
        handle.pivot[2] + handle.axis[2] * loM
      ];
      final segB = [
        handle.pivot[0] + handle.axis[0] * hiM,
        handle.pivot[1] + handle.axis[1] * hiM,
        handle.pivot[2] + handle.axis[2] * hiM
      ];
      return raySegmentDistance(rayOrigin, rayDir, segA, segB);
    }

    final pivotDist = rayPointDistance(rayOrigin, rayDir, handle.pivot);
    final ox = rayOrigin[0] - handle.pivot[0];
    final oy = rayOrigin[1] - handle.pivot[1];
    final oz = rayOrigin[2] - handle.pivot[2];
    final slope = rayDir[0] * handle.axis[0] + rayDir[1] * handle.axis[1] + rayDir[2] * handle.axis[2];
    if (Math.abs(slope) < 1e-6) return pivotDist;

    final t = -(ox * handle.axis[0] + oy * handle.axis[1] + oz * handle.axis[2]) / slope;
    if (t < 0.0) return pivotDist;

    final hx = ox + rayDir[0] * t;
    final hy = oy + rayDir[1] * t;
    final hz = oz + rayDir[2] * t;
    final radial = Math.sqrt(hx * hx + hy * hy + hz * hz);
    final ringErr = Math.abs(radial - handle.ringRadiusM);
    return pivotDist == null ? ringErr : Math.min(pivotDist, ringErr);
  }

  static function rayPointDistance(rayOrigin:Array<Float>, rayDir:Array<Float>,
      point:Array<Float>):Null<Float> {
    final rx = point[0] - rayOrigin[0];
    final ry = point[1] - rayOrigin[1];
    final rz = point[2] - rayOrigin[2];
    final t = rx * rayDir[0] + ry * rayDir[1] + rz * rayDir[2];
    if (t < 0.0) return null;
    final px = rx - rayDir[0] * t;
    final py = ry - rayDir[1] * t;
    final pz = rz - rayDir[2] * t;
    return Math.sqrt(px * px + py * py + pz * pz);
  }

  static function raySegmentDistance(rayOrigin:Array<Float>, rayDir:Array<Float>, segA:Array<Float>,
      segB:Array<Float>):Null<Float> {
    final sx = segB[0] - segA[0];
    final sy = segB[1] - segA[1];
    final sz = segB[2] - segA[2];
    final segLenSq = sx * sx + sy * sy + sz * sz;
    if (segLenSq <= 1e-12) return rayPointDistance(rayOrigin, rayDir, segA);

    final wx = rayOrigin[0] - segA[0];
    final wy = rayOrigin[1] - segA[1];
    final wz = rayOrigin[2] - segA[2];

    final b = rayDir[0] * sx + rayDir[1] * sy + rayDir[2] * sz;
    final d = rayDir[0] * wx + rayDir[1] * wy + rayDir[2] * wz;
    final e = sx * wx + sy * wy + sz * wz;
    final denom = segLenSq - b * b;

    var rayT:Float;
    var segU:Float;
    if (denom <= 1e-12) {
      segU = Math.max(0.0, Math.min(1.0, e / segLenSq));
      rayT = Math.max(0.0, segU * b - d);
    } else {
      segU = (e - b * d) / denom;
      segU = Math.max(0.0, Math.min(1.0, segU));
      rayT = segU * b - d;
      if (rayT < 0.0) {
        rayT = 0.0;
        segU = Math.max(0.0, Math.min(1.0, e / segLenSq));
      }
    }

    final cx = (rayOrigin[0] + rayDir[0] * rayT) - (segA[0] + sx * segU);
    final cy = (rayOrigin[1] + rayDir[1] * rayT) - (segA[1] + sy * segU);
    final cz = (rayOrigin[2] + rayDir[2] * rayT) - (segA[2] + sz * segU);
    return Math.sqrt(cx * cx + cy * cy + cz * cz);
  }

  /** Right-handed orthonormal basis `(u, v)` perpendicular to unit `axis` with `cross(u, v) == axis`. */
  static function orthonormalPlaneBasis(axis:Array<Float>):{u:Array<Float>, v:Array<Float>} {
    final ref = Math.abs(axis[2]) < 0.9 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0];
    final cx = ref[1] * axis[2] - ref[2] * axis[1];
    final cy = ref[2] * axis[0] - ref[0] * axis[2];
    final cz = ref[0] * axis[1] - ref[1] * axis[0];
    final u = normalize3(cx, cy, cz) ?? [1.0, 0.0, 0.0];
    final v = [
      axis[1] * u[2] - axis[2] * u[1],
      axis[2] * u[0] - axis[0] * u[2],
      axis[0] * u[1] - axis[1] * u[0]
    ];
    return {u: u, v: v};
  }

  static function wrapSigned180(deg:Float):Float {
    var d = deg % 360.0;
    if (d > 180.0) d -= 360.0;
    if (d <= -180.0) d += 360.0;
    return d;
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
  }

  static function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final len = Math.sqrt(x * x + y * y + z * z);
    if (len <= 1e-12) return null;
    return [x / len, y / len, z / len];
  }

  function touch():Void {
    revision++;
    session.notifyAuthoringToolChanged();
  }
}
