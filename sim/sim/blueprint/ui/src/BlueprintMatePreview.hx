package materia.sim.blueprint.ui;

import materia.component.Blueprint.BlueprintPose;
import materia.kinematics.AssemblyConstraintSolver;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthKind;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import materia.sim.blueprint.ui.BlueprintMatePicking;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintMateTool.MatePreviewStatus;
import materia.sim.blueprint.ui.BlueprintMateTool.PortSnapAlignMode;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePickTarget;
import materia.sim.blueprint.ui.BlueprintMateTypes.MatePreviewDiagnosis;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Kind, alignment and numeric options shared by the live preview and the commit. */
internal typedef MateOptions = {
  final kind:MateKindOption;
  final selectedKind:Null<MateKindOption>;
  final alignMode:PortSnapAlignMode;
  final rollDeg:Float;
  final distanceMm:Float;
  final angleDeg:Float;
}

/** Resolve the mate `align` value for two port `+Z` axes under `mode`. */
internal function alignFor(mode:PortSnapAlignMode, fromAxisZ:Array<Float>, toAxisZ:Array<Float>):String {
  return switch mode {
    case Coincident: "coincident";
    case FaceToFace: "face_to_face";
    case Auto:
      final zDot = BlueprintMatePicking.dot(fromAxisZ, toAxisZ);
      zDot < -0.5 ? "face_to_face" : "coincident";
  };
}

/** Dry-run solve of `(fromPick, toPick)` against the evaluated assembly. */
internal function previewPair(session:BlueprintAssemblySession, fromPick:MatePickTarget, toPick:MatePickTarget,
    options:MateOptions):Null<MatePreviewDiagnosis> {
  final assembly = session.evaluated();
  if (session.closed || assembly == null) return null;
  if (fromPick.occurrenceId == toPick.occurrenceId) return null;

  final effKind = options.kind;
  final effAlign = alignFor(options.alignMode, fromPick.axisZ, toPick.axisZ);
  final kindLabel = BlueprintMateTool.kindPillLabel(effKind);
  final constraintKind = BlueprintMateTool.toConstraintKind(effKind);

  final fromOccId = fromPick.occurrenceId;
  final toOccId = toPick.occurrenceId;

  var alreadyConstrainedTo = false;
  var hasOppositeMate = false;
  for (m in assembly.mates) {
    final f = BlueprintJointPreview.splitPortRef(m.from);
    final t = BlueprintJointPreview.splitPortRef(m.to);
    if (t != null && t.occId == toOccId) alreadyConstrainedTo = true;
    if (f != null && t != null && f.occId == toOccId && t.occId == fromOccId) hasOppositeMate = true;
  }

  final existingSystem = buildSolverBodiesAndMates(session, assembly, fromPick, toPick, alreadyConstrainedTo,
    hasOppositeMate);
  final existingSolved = AssemblyConstraintSolver.solve(existingSystem.bodies, existingSystem.existingMates, {
    lengthUnit: assembly.lengthUnit
  });

  final alignForSolver:Null<String> = effAlign;
  final previewMateId = "__preview_mate";
  final candidateMate:ConstraintMate = {
    id: previewMateId,
    fromBody: fromOccId,
    fromPort: existingSystem.fromPortName,
    toBody: toOccId,
    toPort: existingSystem.toPortName,
    kind: constraintKind,
    align: alignForSolver,
    rollDeg: options.rollDeg,
    offsetX: 0.0,
    offsetY: 0.0,
    offsetZ: 0.0,
    distance: effKind == Distance ? Math.abs(options.distanceMm) : null,
    angleDeg: effKind == Angle ? options.angleDeg : null,
    axis: Vec3(0.0, 0.0, 1.0),
    value: 0.0,
    driven: false
  };

  final allMates = existingSystem.existingMates.copy();
  allMates.push(candidateMate);
  final solved = AssemblyConstraintSolver.solve(existingSystem.bodies, allMates, {
    lengthUnit: assembly.lengthUnit
  });

  final previewPoses = Map<String, BlueprintPose>();
  for (occ in assembly.resolved) {
    final t = solved.poses.get(occ.id);
    previewPoses.set(occ.id, t != null ? BlueprintPose.fromTransform3(t) : occ.pose);
  }

  final conflicting = [for (id in solved.conflictingMates) id == previewMateId ? "new mate" : id];
  for (id in solved.unsatisfiedMates) {
    final mapped = id == previewMateId ? "new mate" : id;
    if (!conflicting.contains(mapped)) conflicting.push(mapped);
  }
  final implied = [for (id in solved.impliedMates) id == previewMateId ? "new mate" : id];

  final isConflicting = !solved.converged || conflicting.length > 0;
  final isImplied = !isConflicting
    && (solved.impliedMates.contains(previewMateId)
    || solved.impliedMates.length > existingSolved.impliedMates.length);

  final status:MatePreviewStatus = if (isConflicting) Conflicting else if (isImplied) Implied else Valid;
  final statusLabel = switch status {
    case Valid: "Valid";
    case Implied: "Implied / Redundant";
    case Conflicting: "Conflicting";
  };
  final summary = switch status {
    case Valid:
      'Valid ($kindLabel, ${solved.freeDofs} free DOF)';
    case Implied:
      'Implied / Redundant ($kindLabel): already enforced by existing mates';
    case Conflicting:
      final list = conflicting.length > 0 ? conflicting.join(", ") : solved.status;
      'Conflicting ($kindLabel): cannot satisfy with [$list]';
  };

  return {
    status: status,
    statusLabel: statusLabel,
    summary: summary,
    effectiveKind: effKind,
    effectiveAlign: effAlign,
    freeDofs: solved.freeDofs,
    impliedMates: implied,
    conflictingMates: conflicting,
    previewPoses: previewPoses
  };
}

/** Publish a non-valid preview to the integrity overlay, clearing it otherwise. */
internal function syncOverlay(session:BlueprintAssemblySession, from:MatePickTarget, to:MatePickTarget,
    preview:Null<MatePreviewDiagnosis>):Void {
  if (preview == null || preview.status == Valid) {
    session.integrityOverlay.clearPreCommitPreview();
    return;
  }
  final health:MateHealthKind = preview.status == Conflicting ? Conflicting : Implied;
  final rgb = health == Conflicting
    ? BlueprintIntegrityOverlay.RED_CONFLICT_RGB.copy()
    : BlueprintIntegrityOverlay.AMBER_IMPLIED_RGB.copy();
  final mid = [
    (from.origin[0] + to.origin[0]) * 0.5,
    (from.origin[1] + to.origin[1]) * 0.5,
    (from.origin[2] + to.origin[2]) * 0.5
  ];
  final visual:MateHealthVisual = {
    mateId: "preview_mate",
    health: health,
    fromOccurrence: from.occurrenceId,
    toOccurrence: to.occurrenceId,
    fromPointM: from.origin.copy(),
    toPointM: to.origin.copy(),
    midpointM: mid,
    label: 'Preview: ${preview.statusLabel}',
    isPreCommitPreview: true,
    colorRgb: rgb
  };
  session.integrityOverlay.setPreCommitPreview([visual]);
}

function buildSolverBodiesAndMates(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
    fromPick:MatePickTarget, toPick:MatePickTarget,
    alreadyConstrainedTo:Bool, hasOppositeMate:Bool):{
      bodies:Array<ConstraintBody>,
      existingMates:Array<ConstraintMate>,
      fromPortName:String,
      toPortName:String
    } {
  final fromPortName = switch fromPick.source {
    case Port(_, _, name, _, _): name;
    case BrepFace(_, _, _, _, _): "__preview_from";
  };
  final toPortName = switch toPick.source {
    case Port(_, _, name, _, _): name;
    case BrepFace(_, _, _, _, _): "__preview_to";
  };

  final willClearToPose = !alreadyConstrainedTo && !hasOppositeMate;
  final isGrounded = Map<String, Bool>();
  for (occ in assembly.resolved) {
    final g = if (occ.grounded == true) {
      true;
    } else if (occ.grounded == false) {
      false;
    } else if (occ.id == toPick.occurrenceId && willClearToPose) {
      false;
    } else {
      occ.hasExplicitPose;
    };
    isGrounded.set(occ.id, g);
  }

  // Ensure at least one grounded anchor exists if all occurrences are ungrounded.
  var anyGrounded = false;
  for (g in isGrounded) {
    if (g) {
      anyGrounded = true;
      break;
    }
  }
  if (!anyGrounded) {
    final fromOcc = assembly.occurrence(fromPick.occurrenceId);
    if (fromOcc != null && fromOcc.grounded == null) isGrounded.set(fromOcc.id, true);
  }

  final bodies:Array<ConstraintBody> = [];
  for (occ in assembly.resolved) {
    final ports = Map<String, Transform3>();
    final localPoses = session.resolvePortPosesForOccurrence(occ);
    for (name => pose in localPoses) {
      ports.set(name, pose.toTransform3());
    }
    if (occ.id == fromPick.occurrenceId && fromPortName == "__preview_from") {
      ports.set(fromPortName, fromPick.localPoseMm.toTransform3());
    }
    if (occ.id == toPick.occurrenceId && toPortName == "__preview_to") {
      ports.set(toPortName, toPick.localPoseMm.toTransform3());
    }
    bodies.push({
      id: occ.id,
      initialPose: occ.pose.toTransform3(),
      grounded: isGrounded.get(occ.id) == true,
      ports: ports
    });
  }

  final existingMates:Array<ConstraintMate> = [];
  final usedIds = Map<String, Bool>();
  for (i in 0...assembly.mates.length) {
    final m = assembly.mates[i];
    final kind = ConstraintMateKind.parse(m.kind);
    if (kind == null) continue;
    final f = BlueprintJointPreview.splitPortRef(m.from);
    final t = BlueprintJointPreview.splitPortRef(m.to);
    if (f == null || t == null || f.occId == t.occId) continue;
    final fallbackId = m.label.trim() != "" ? m.label.trim() : m.to;
    final baseId = m.id ?? fallbackId;
    final solverId = usedIds.exists(baseId) ? '$baseId#$i' : baseId;
    usedIds.set(solverId, true);
    final alignVal:Null<String> = if (kind == ConstraintMateKind.Planar || kind == ConstraintMateKind.Coaxial
      || kind == ConstraintMateKind.Parallel) {
        m.explicitAlign ? m.align : null;
      } else {
      m.align;
    };
    existingMates.push({
      id: solverId,
      fromBody: f.occId,
      fromPort: f.portName,
      toBody: t.occId,
      toPort: t.portName,
      kind: kind,
      align: alignVal,
      rollDeg: m.roll,
      offsetX: m.offsetX,
      offsetY: m.offsetY,
      offsetZ: m.offsetZ,
      distance: m.distance,
      angleDeg: m.angle,
      axis: Vec3(m.axisX, m.axisY, m.axisZ),
      min: m.min,
      max: m.max,
      value: m.value,
      driven: m.explicitValue
    });
  }

  return {
    bodies: bodies,
    existingMates: existingMates,
    fromPortName: fromPortName,
    toPortName: toPortName
  };
}
