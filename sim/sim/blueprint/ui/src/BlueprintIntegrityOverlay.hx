package materia.sim.blueprint.ui;

import app.core.ui.SceneCollisionPair;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import materia.cad.parametric.BlueprintIntegrity.BlueprintMateContact;
import materia.cad.scene.CadSceneGeometry;
import materia.component.MassBudget.AssemblyMassSummary;
import materia.project.authoring.ComponentAssembly.AssemblyCoupling;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferenceKind;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferencePair;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

/** Category of a 3D physical integrity issue highlighted on an occurrence. */
enum IntegrityIssueKind {
  Clash;
  FloatingMate;
}

/** Severity level of detected physical overlap interference. */
enum ClashSeverity {
  None;
  Warning;
  Severe;
}

/** Category of constraint-health visual emitted for an active or previewed assembly mate. */
enum MateHealthKind {
  Implied;
  Conflicting;
}

/** Structured 3D descriptor for one overlapping occurrence pair. */
typedef ClashPairHighlight = {
  final a:String;
  final b:String;
  final sceneIdA:String;
  final sceneIdB:String;
  final volumeMm3:Float;
  final allowedVolumeMm3:Float;
  final severity:ClashSeverity;
  final pointA:Array<Float>;
  final pointB:Array<Float>;
}

/** Structured 3D descriptor for one floating (non-touching) mate endpoint pair. */
typedef FloatingMateLink = {
  final mateId:String;
  final kind:String;
  final fromOccurrence:String;
  final toOccurrence:String;
  final sceneIdFrom:String;
  final sceneIdTo:String;
  final fromPoint:Array<Float>;
  final toPoint:Array<Float>;
  final gapMm:Float;
}

/** Visual tint and outline state applied to one `BlueprintScene` occurrence. */
typedef OccurrenceHighlightState = {
  final occurrenceId:String;
  final sceneId:String;
  final kind:IntegrityIssueKind;
  final severity:ClashSeverity;
  final tintRgb:Array<Float>;
  final outlined:Bool;
}

/** 3D teal overlay descriptor for an inferred 1-DOF joint (`planar+coaxial -> Revolute`, `2x planar -> Prismatic`). */
typedef InferredDofVisual = {
  final id:String;
  final kind:String;
  final parentOccurrence:String;
  final childOccurrence:String;
  final pivotM:Array<Float>;
  final axis:Array<Float>;
  final mateIds:Array<String>;
  final colorRgb:Array<Float>;
}

/** 3D purple link arc descriptor connecting a driver and driven joint from a `block "couple"` coupling. */
typedef CouplingArcVisual = {
  final id:String;
  final label:String;
  final driverJointKey:String;
  final drivenJointKey:String;
  final ratio:Float;
  final offset:Float;
  final driverPointM:Array<Float>;
  final drivenPointM:Array<Float>;
  final arcApexM:Array<Float>;
  final colorRgb:Array<Float>;
}

/** 3D amber/red badge & link descriptor for an implied (redundant) or conflicting assembly mate. */
typedef MateHealthVisual = {
  final mateId:String;
  final health:MateHealthKind;
  final fromOccurrence:String;
  final toOccurrence:String;
  final fromPointM:Array<Float>;
  final toPointM:Array<Float>;
  final midpointM:Array<Float>;
  final label:String;
  final isPreCommitPreview:Bool;
  final colorRgb:Array<Float>;
}

/**
 * Live 3D physical integrity, constraint-health, inferred-DOF, and kinematic-coupling overlay state
 * for `BlueprintAssemblySession`.
 *
 * - Red clash pairs & amber floating-mate links from `runIntegrityCheck()` / live joint scrubbing
 * - Teal inferred DOF axis/slide arrows from `EvaluatedAssembly.inferredJoints`
 * - Purple link arcs connecting coupled joints from `EvaluatedAssembly.couples` (`block "couple"`)
 * - Amber badges/links for `implied` / redundant mates
 * - Red badges/links for `conflicting` mates (both active diagnostics and live pre-commit preview)
 */
class BlueprintIntegrityOverlay {
  public static inline final SEVERE_OVERLAP_MM3:Float = 100.0;
  public static final CLASH_TINT_RGB:ReadonlyArray<Float> = [0.92, 0.22, 0.20];
  public static final FLOATING_TINT_RGB:ReadonlyArray<Float> = [0.95, 0.65, 0.16];
  public static final TEAL_INFERRED_DOF_RGB:ReadonlyArray<Float> = [0.08, 0.80, 0.78];
  public static final PURPLE_COUPLING_RGB:ReadonlyArray<Float> = [0.64, 0.36, 0.94];
  public static final AMBER_IMPLIED_RGB:ReadonlyArray<Float> = [0.95, 0.65, 0.16];
  public static final RED_CONFLICT_RGB:ReadonlyArray<Float> = [0.92, 0.22, 0.20];

  public private(set) var enabled:Bool = true;
  public private(set) var active:Bool = false;
  public private(set) var clashingOccurrenceIds:Array<String> = [];
  public private(set) var floatingOccurrenceIds:Array<String> = [];
  public private(set) var clashPairs:Array<ClashPairHighlight> = [];
  public private(set) var floatingMateLinks:Array<FloatingMateLink> = [];
  public private(set) var clashSeverity:ClashSeverity = None;
  public private(set) var occurrenceSeverity:Map<String, ClashSeverity> = Map();
  public private(set) var occurrenceHighlights:Map<String, OccurrenceHighlightState> = Map();

  public private(set) var inferredDofVisuals:Array<InferredDofVisual> = [];
  public private(set) var couplingArcs:Array<CouplingArcVisual> = [];
  /** Labelled segments painted under the mate conflicts: implied mates, then the centre-of-gravity reticle. */
  public private(set) var impliedMateVisuals:Array<MateHealthVisual> = [];
  public private(set) var massVisuals:Array<MateHealthVisual> = [];
  public private(set) var conflictingMateVisuals:Array<MateHealthVisual> = [];
  public private(set) var previewMateVisuals:Array<MateHealthVisual> = [];
  public private(set) var dragInterferencePairs:Array<DragInterferencePair> = [];
  public private(set) var dragCollisionCount:Int = 0;
  public private(set) var dragClearanceCount:Int = 0;
  public private(set) var revision:Int = 0;
  var impliedMates:Array<MateHealthVisual> = [];

  public function new() {}

  /** Whether the latest integrity check reported at least one clash or floating mate. */
  public function hasIssues():Bool
    return clashingOccurrenceIds.length > 0 || floatingMateLinks.length > 0 || dragInterferencePairs.length > 0;

  /** Whether any inferred-DOF, coupling-arc, implied-mate, conflicting-mate, or pre-commit preview visual is present. */
  public function hasConstraintOverlays():Bool {
    return inferredDofVisuals.length > 0 || couplingArcs.length > 0 || impliedMateVisuals.length > 0
      || conflictingMateVisuals.length > 0 || previewMateVisuals.length > 0;
  }

  /** Rebuild 3D highlight descriptors from `report` against `session`'s evaluated assembly and compiled solids. */
  public function updateFromReport(session:BlueprintAssemblySession, report:BlueprintIntegrityReport,
      includeFloatingMates:Bool = true):Void {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) {
      clear();
      return;
    }

    final nextClashing = Map<String, Bool>();
    final nextFloating = Map<String, Bool>();
    final nextSeverity = Map<String, ClashSeverity>();
    final nextClashPairs:Array<ClashPairHighlight> = [];
    final nextFloatingLinks:Array<FloatingMateLink> = [];
    var overallSeverity:ClashSeverity = None;

    for (ov in report.overlaps) {
      final sev = severityForVolume(ov.volume);
      overallSeverity = maxSeverity(overallSeverity, sev);
      nextClashing.set(ov.a, true);
      nextClashing.set(ov.b, true);
      nextSeverity.set(ov.a, maxSeverity(nextSeverity.get(ov.a) ?? None, sev));
      nextSeverity.set(ov.b, maxSeverity(nextSeverity.get(ov.b) ?? None, sev));
      nextClashPairs.push({
        a: ov.a,
        b: ov.b,
        sceneIdA: BlueprintScene.objectId(ov.a),
        sceneIdB: BlueprintScene.objectId(ov.b),
        volumeMm3: ov.volume,
        allowedVolumeMm3: ov.allowedVolume,
        severity: sev,
        pointA: occurrenceCenterWorldM(session, assembly, ov.a),
        pointB: occurrenceCenterWorldM(session, assembly, ov.b)
      });
    }

    if (includeFloatingMates) {
      for (contact in report.mateContacts) {
        if (contact.touching) continue;
        final endpoints = resolveMateEndpointsWorldM(session, assembly, contact);
        nextFloating.set(contact.fromOccurrence, true);
        nextFloating.set(contact.toOccurrence, true);
        nextFloatingLinks.push({
          mateId: contact.mateId,
          kind: contact.kind,
          fromOccurrence: contact.fromOccurrence,
          toOccurrence: contact.toOccurrence,
          sceneIdFrom: BlueprintScene.objectId(contact.fromOccurrence),
          sceneIdTo: BlueprintScene.objectId(contact.toOccurrence),
          fromPoint: endpoints.fromPoint,
          toPoint: endpoints.toPoint,
          gapMm: contact.distance
        });
      }
    }

    final sortedClashing = sortedKeys(nextClashing);
    final sortedFloating = sortedKeys(nextFloating);
    final nextHighlights = Map<String, OccurrenceHighlightState>();

    for (id in sortedFloating) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: FloatingMate,
        severity: Warning,
        tintRgb: FLOATING_TINT_RGB.copy(),
        outlined: true
      });
    }
    // Clash severity (red) overrides floating-mate tint (amber) when an occurrence has both.
    for (id in sortedClashing) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: Clash,
        severity: nextSeverity.get(id) ?? Warning,
        tintRgb: CLASH_TINT_RGB.copy(),
        outlined: true
      });
    }

    clashingOccurrenceIds = sortedClashing;
    floatingOccurrenceIds = sortedFloating;
    clashPairs = nextClashPairs;
    floatingMateLinks = nextFloatingLinks;
    clashSeverity = overallSeverity;
    occurrenceSeverity = nextSeverity;
    occurrenceHighlights = nextHighlights;
    active = enabled && hasIssues();
    revision++;
  }

  /**
   * Synchronize inferred-DOF arrows (teal), coupling link arcs (purple), and active implied/conflicting
   * mate health badges (amber/red) from `session`'s current `EvaluatedAssembly`.
   */
  public function updateAssemblyOverlays(session:BlueprintAssemblySession,
      ?overrideAssembly:EvaluatedAssembly):Void {
    final assembly = overrideAssembly ?? session.evaluated();
    if (session.closed || assembly == null) {
      clearConstraintOverlays();
      return;
    }

    final metresPerUnit = LengthUnit.metresPerUnit(assembly.lengthUnit);

    final nextInferred:Array<InferredDofVisual> = [];
    for (joint in assembly.inferredJoints) {
      final axis = normalize3(joint.axis.x, joint.axis.y, joint.axis.z) ?? [0.0, 0.0, 1.0];
      nextInferred.push({
        id: joint.id,
        kind: (joint.kind: String),
        parentOccurrence: joint.parentBody,
        childOccurrence: joint.childBody,
        pivotM: [joint.pivot.x * metresPerUnit, joint.pivot.y * metresPerUnit, joint.pivot.z * metresPerUnit],
        axis: axis,
        mateIds: [for (m in joint.mateIds) m],
        colorRgb: TEAL_INFERRED_DOF_RGB.copy()
      });
    }

    final nextCouplings:Array<CouplingArcVisual> = [];
    for (couple in assembly.couples) {
      collectCouplingArcs(session, assembly, couple, nextCouplings);
    }

    final nextImplied:Array<MateHealthVisual> = [];
    final nextConflicting:Array<MateHealthVisual> = [];
    final seenImplied = Map<String, Bool>();
    final seenConflicting = Map<String, Bool>();

    for (diag in assembly.diagnostics) {
      if (diag.code == "assembly.impliedMate") {
        if (!seenImplied.exists(diag.id)) {
          seenImplied.set(diag.id, true);
          final vis = buildMateHealthVisual(session, assembly, diag.id, Implied, false);
          if (vis != null) nextImplied.push(vis);
        }
      } else if (diag.code == "assembly.conflictingMate" || diag.code == "assembly.unsatisfiedMate") {
        if (!seenConflicting.exists(diag.id)) {
          seenConflicting.set(diag.id, true);
          final vis = buildMateHealthVisual(session, assembly, diag.id, Conflicting, false);
          if (vis != null) nextConflicting.push(vis);
        }
      }
    }

    final diagnosis = assembly.constraintDiagnosis;
    if (diagnosis != null) {
      for (owner in diagnosis.conflictingOwners()) {
        if (!seenConflicting.exists(owner)) {
          seenConflicting.set(owner, true);
          final vis = buildMateHealthVisual(session, assembly, owner, Conflicting, false);
          if (vis != null) nextConflicting.push(vis);
        }
      }
    }

    inferredDofVisuals = nextInferred;
    couplingArcs = nextCouplings;
    impliedMates = nextImplied;
    impliedMateVisuals = impliedMates.concat(massVisuals);
    conflictingMateVisuals = nextConflicting;
    revision++;
  }

  /** Show the centre-of-gravity reticle for `summary`, or remove it when null. */
  public function setMassSummary(summary:Null<AssemblyMassSummary>):Void {
    if (summary == null && massVisuals.length == 0) return;
    massVisuals = BlueprintMassOverlay.visuals(summary);
    impliedMateVisuals = impliedMates.concat(massVisuals);
    revision++;
  }

  /** Set live pre-commit mate preview visuals (amber for implied, red for conflicting). */
  public function setPreCommitPreview(visuals:Array<MateHealthVisual>):Void {
    previewMateVisuals = visuals.copy();
    revision++;
  }

  /** Clear live pre-commit mate preview visuals. */
  public function clearPreCommitPreview():Void {
    if (previewMateVisuals.length == 0) return;
    previewMateVisuals = [];
    revision++;
  }

  /**
   * Apply live 60fps constrained-drag interference/clearance results (red for `Collision`,
   * amber for `Clearance`) without touching OCCT or overwriting cached integrity reports.
   */
  public function updateFromDragInterference(pairs:Array<DragInterferencePair>):Void {
    final nextClashing = Map<String, Bool>();
    final nextClearance = Map<String, Bool>();
    final nextSeverity = Map<String, ClashSeverity>();
    var colCount = 0;
    var clrCount = 0;
    var overallSeverity:ClashSeverity = None;

    for (pair in pairs) {
      if (pair.kind == DragInterferenceKind.Collision) {
        colCount++;
        overallSeverity = Severe;
        nextClashing.set(pair.a, true);
        nextClashing.set(pair.b, true);
        nextSeverity.set(pair.a, Severe);
        nextSeverity.set(pair.b, Severe);
      } else {
        clrCount++;
        overallSeverity = maxSeverity(overallSeverity, Warning);
        nextClearance.set(pair.a, true);
        nextClearance.set(pair.b, true);
        nextSeverity.set(pair.a, maxSeverity(nextSeverity.get(pair.a) ?? None, Warning));
        nextSeverity.set(pair.b, maxSeverity(nextSeverity.get(pair.b) ?? None, Warning));
      }
    }

    final sortedClashing = sortedKeys(nextClashing);
    final sortedClearance = sortedKeys(nextClearance);
    final nextHighlights = Map<String, OccurrenceHighlightState>();
    for (id in sortedClearance) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: FloatingMate,
        severity: Warning,
        tintRgb: FLOATING_TINT_RGB.copy(),
        outlined: true
      });
    }
    for (id in sortedClashing) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: Clash,
        severity: Severe,
        tintRgb: CLASH_TINT_RGB.copy(),
        outlined: true
      });
    }

    dragInterferencePairs = pairs.copy();
    dragCollisionCount = colCount;
    dragClearanceCount = clrCount;
    clashingOccurrenceIds = sortedClashing;
    floatingOccurrenceIds = sortedClearance;
    clashPairs = [];
    floatingMateLinks = [];
    clashSeverity = overallSeverity;
    occurrenceSeverity = nextSeverity;
    occurrenceHighlights = nextHighlights;
    active = enabled && hasIssues();
    revision++;
  }

  /** Clear live constrained-drag interference/clearance highlights cleanly. */
  public function clearDragInterference():Void {
    if (dragInterferencePairs.length == 0 && dragCollisionCount == 0 && dragClearanceCount == 0) return;
    dragInterferencePairs = [];
    dragCollisionCount = 0;
    dragClearanceCount = 0;
    clashingOccurrenceIds = [];
    floatingOccurrenceIds = [];
    clashSeverity = None;
    occurrenceSeverity = Map();
    occurrenceHighlights = Map();
    active = false;
    revision++;
  }

  /** Maximum overlap volume (mm³) across currently detected clash pairs, or `0.0` when clear. */
  public function maxOverlapVolumeMm3():Float {
    var maxVol = 0.0;
    for (clash in clashPairs) {
      if (Math.isFinite(clash.volumeMm3) && clash.volumeMm3 > maxVol) maxVol = clash.volumeMm3;
    }
    return maxVol;
  }

  /** Total overlap volume (mm³) summed across currently detected clash pairs, or `0.0` when clear. */
  public function totalOverlapVolumeMm3():Float {
    var total = 0.0;
    for (clash in clashPairs) {
      if (Math.isFinite(clash.volumeMm3) && clash.volumeMm3 > 0.0) total += clash.volumeMm3;
    }
    return total;
  }

  /** Clear all clash and floating-mate highlights cleanly (preserving live assembly constraint overlays). */
  public function clear():Void {
    final hadState = active || hasIssues() || clashSeverity != None;
    clashingOccurrenceIds = [];
    floatingOccurrenceIds = [];
    clashPairs = [];
    floatingMateLinks = [];
    dragInterferencePairs = [];
    dragCollisionCount = 0;
    dragClearanceCount = 0;
    clashSeverity = None;
    occurrenceSeverity = Map();
    occurrenceHighlights = Map();
    active = false;
    if (hadState) revision++;
  }

  /** Clear all inferred-DOF, coupling, mate-health, and pre-commit preview visuals. */
  public function clearConstraintOverlays():Void {
    final hadState = hasConstraintOverlays();
    inferredDofVisuals = [];
    couplingArcs = [];
    impliedMates = [];
    massVisuals = [];
    impliedMateVisuals = [];
    conflictingMateVisuals = [];
    previewMateVisuals = [];
    if (hadState) revision++;
  }

  /** Clear both physical-integrity highlights and constraint/DOF/coupling overlays (on session close). */
  public function clearAll():Void {
    clear();
    clearConstraintOverlays();
  }

  /** Toggle whether detected integrity issues and constraint overlays are highlighted in the 3D viewport. */
  public function setEnabled(nextEnabled:Bool):Void {
    final nextActive = nextEnabled && hasIssues();
    if (enabled == nextEnabled && active == nextActive) return;
    enabled = nextEnabled;
    active = nextActive;
    revision++;
  }

  /** Highlight state for `occurrenceId`, or null if unaffected or highlights are inactive. */
  public function stateForOccurrence(occurrenceId:String):Null<OccurrenceHighlightState> {
    return (enabled && active) ? occurrenceHighlights.get(occurrenceId) : null;
  }

  /** Sorted `BlueprintScene` object IDs currently emphasized (empty when inactive or clean). */
  public function highlightedSceneIds():Array<String> {
    if (!enabled || !active) return [];
    final ids:Array<String> = [];
    for (state in occurrenceHighlights) ids.push(state.sceneId);
    ids.sort((a, b) -> std.Comparison.compare(a, b));
    return ids;
  }

  /** Per-scene-object diagnostic tint map (`"clash"` red vs `"floating"` amber), or null when inactive. */
  public function diagnosticHighlightMap():Null<Map<String, String>> {
    if (!enabled || !active) return null;
    final out = Map<String, String>();
    var count = 0;
    for (state in occurrenceHighlights) {
      out.set(state.sceneId, switch state.kind {
        case Clash: "clash";
        case FloatingMate: "floating";
      });
      count++;
    }
    return count == 0 ? null : out;
  }

  /** Project active clash pairs (red) and floating-mate links (amber) for `ViewportOverlays.paintCollisions`. */
  public function toCollisionPairs():Array<SceneCollisionPair> {
    if (!enabled || !active) return [];
    final pairs:Array<SceneCollisionPair> = [];
    for (clash in clashPairs) {
      pairs.push(SceneCollisionPair(clash.sceneIdA, clash.sceneIdB, -0.001, clash.pointA, clash.pointB, true));
    }
    for (link in floatingMateLinks) {
      pairs.push(SceneCollisionPair(link.sceneIdFrom, link.sceneIdTo,
        link.gapMm * CadSceneGeometry.METRES_PER_MILLIMETRE, link.fromPoint, link.toPoint, false));
    }
    return pairs;
  }

  static function collectCouplingArcs(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      couple:AssemblyCoupling, out:Array<CouplingArcVisual>):Void {
    final drivenPt = jointWorldPointM(session, assembly, couple.driven);
    if (drivenPt == null) return;
    final fallbackId = couple.label.trim() != "" ? couple.label.trim() : couple.driven;
    final baseId = couple.id ?? fallbackId;
    final label = couple.label.trim() != "" ? couple.label.trim() : baseId;
    for (i in 0...couple.terms.length) {
      final term = couple.terms[i];
      final driverPt = jointWorldPointM(session, assembly, term.joint);
      if (driverPt == null) continue;
      final dx = drivenPt[0] - driverPt[0];
      final dy = drivenPt[1] - driverPt[1];
      final dz = drivenPt[2] - driverPt[2];
      final chord = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final lift = Math.max(0.035, Math.min(0.25, chord * 0.25));
      final apex = [
        (driverPt[0] + drivenPt[0]) * 0.5,
        (driverPt[1] + drivenPt[1]) * 0.5,
        (driverPt[2] + drivenPt[2]) * 0.5 + lift
      ];
      out.push({
        id: couple.terms.length == 1 ? baseId : '$baseId#$i',
        label: label,
        driverJointKey: term.joint,
        drivenJointKey: couple.driven,
        ratio: term.ratio,
        offset: couple.offset,
        driverPointM: driverPt,
        drivenPointM: drivenPt,
        arcApexM: apex,
        colorRgb: PURPLE_COUPLING_RGB.copy()
      });
    }
  }

  static function jointWorldPointM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      jointKey:String):Null<Array<Float>> {
    final mate = BlueprintJointPreview.findKinematicMate(assembly, jointKey);
    if (mate == null) return null;
    final fromPt = portRefWorldPointM(session, assembly, mate.from);
    if (fromPt != null) return fromPt;
    final toPt = portRefWorldPointM(session, assembly, mate.to);
    if (toPt != null) return toPt;
    final toOcc = BlueprintJointPreview.splitPortRef(mate.to)?.occId;
    return toOcc == null ? null : occurrenceCenterWorldM(session, assembly, toOcc);
  }

  static function buildMateHealthVisual(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      mateOwnerId:String, health:MateHealthKind, isPreCommitPreview:Bool):Null<MateHealthVisual> {
    final mate = findMateByOwnerId(assembly, mateOwnerId);
    if (mate == null) return null;
    final fromParsed = BlueprintJointPreview.splitPortRef(mate.from);
    final toParsed = BlueprintJointPreview.splitPortRef(mate.to);
    if (fromParsed == null || toParsed == null) return null;
    final fromPt = portRefWorldPointM(session, assembly, mate.from)
      ?? occurrenceCenterWorldM(session, assembly, fromParsed.occId);
    final toPt = portRefWorldPointM(session, assembly, mate.to)
      ?? occurrenceCenterWorldM(session, assembly, toParsed.occId);
    final mid = [
      (fromPt[0] + toPt[0]) * 0.5,
      (fromPt[1] + toPt[1]) * 0.5,
      (fromPt[2] + toPt[2]) * 0.5
    ];
    final tag = switch health {
      case Implied: 'Implied: $mateOwnerId';
      case Conflicting: 'Conflict: $mateOwnerId';
    };
    final rgb = switch health {
      case Implied: AMBER_IMPLIED_RGB.copy();
      case Conflicting: RED_CONFLICT_RGB.copy();
    };
    return {
      mateId: mateOwnerId,
      health: health,
      fromOccurrence: fromParsed.occId,
      toOccurrence: toParsed.occId,
      fromPointM: fromPt,
      toPointM: toPt,
      midpointM: mid,
      label: tag,
      isPreCommitPreview: isPreCommitPreview,
      colorRgb: rgb
    };
  }

  static function findMateByOwnerId(assembly:EvaluatedAssembly, ownerId:String):Null<AssemblyMate> {
    final needle = ownerId.trim();
    for (mate in assembly.mates) {
      if (mate.id != null && mate.id.trim() == needle) return mate;
    }
    for (mate in assembly.mates) {
      if (mate.label.trim() != "" && mate.label.trim() == needle) return mate;
    }
    for (mate in assembly.mates) {
      if (mate.to == needle) return mate;
    }
    return null;
  }

  static function occurrenceCenterWorldM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      occurrenceId:String):Array<Float> {
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final occ = assembly.occurrence(occurrenceId);
    if (occ == null) return [0.0, 0.0, 0.0];
    final compiled = session.compiled(occurrenceId);
    if (compiled != null) {
      final bounds = compiled.part.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      final cx = (lo.get_x() + hi.get_x()) * 0.5;
      final cy = (lo.get_y() + hi.get_y()) * 0.5;
      final cz = (lo.get_z() + hi.get_z()) * 0.5;
      final world = occ.pose.transformPoint(cx, cy, cz);
      return [world.x * scale, world.y * scale, world.z * scale];
    }
    return [occ.pose.ox * scale, occ.pose.oy * scale, occ.pose.oz * scale];
  }

  static function resolveMateEndpointsWorldM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      contact:BlueprintMateContact):{
        fromPoint:Array<Float>,
        toPoint:Array<Float>
      } {
    final mate = findMate(assembly, contact);
    if (mate != null) {
      final fromPt = portRefWorldPointM(session, assembly, mate.from);
      final toPt = portRefWorldPointM(session, assembly, mate.to);
      if (fromPt != null && toPt != null) return {fromPoint: fromPt, toPoint: toPt};
    }
    return {
      fromPoint: occurrenceCenterWorldM(session, assembly, contact.fromOccurrence),
      toPoint: occurrenceCenterWorldM(session, assembly, contact.toOccurrence)
    };
  }

  static function portRefWorldPointM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      portRef:String):Null<Array<Float>> {
    final pair = portRef.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    final occId = pair.before.trim();
    final portName = pair.after.trim();
    final occ = assembly.occurrence(occId);
    if (occ == null) return null;
    final worldPose = session.resolvePortWorldPose(occ, portName) ?? occ.pose;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    return [worldPose.ox * scale, worldPose.oy * scale, worldPose.oz * scale];
  }

  static function findMate(assembly:EvaluatedAssembly, contact:BlueprintMateContact):Null<AssemblyMate> {
    for (mate in assembly.mates) {
      if (mate.id != null && mate.id == contact.mateId) return mate;
      if (mate.label.trim() != "" && mate.label.trim() == contact.mateId) return mate;
    }
    for (mate in assembly.mates) {
      final fromOcc = mate.from.splitOnce(".")?.before?.trim();
      final toOcc = mate.to.splitOnce(".")?.before?.trim();
      if (fromOcc == contact.fromOccurrence && toOcc == contact.toOccurrence) return mate;
    }
    return null;
  }

  static function severityForVolume(volumeMm3:Float):ClashSeverity {
    if (!Math.isFinite(volumeMm3) || volumeMm3 <= 0.0) return None;
    return volumeMm3 >= SEVERE_OVERLAP_MM3 ? Severe : Warning;
  }

  static function maxSeverity(a:ClashSeverity, b:ClashSeverity):ClashSeverity {
    return severityRank(a) >= severityRank(b) ? a : b;
  }

  static function severityRank(s:ClashSeverity):Int {
    return switch s {
      case None: 0;
      case Warning: 1;
      case Severe: 2;
    };
  }

  static function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final len = Math.sqrt(x * x + y * y + z * z);
    if (len <= 1e-12) return null;
    return [x / len, y / len, z / len];
  }

  static function sortedKeys(map:Map<String, Bool>):Array<String> {
    final out = [for (k in map.keys()) k];
    out.sort((a, b) -> std.Comparison.compare(a, b));
    return out;
  }
}
