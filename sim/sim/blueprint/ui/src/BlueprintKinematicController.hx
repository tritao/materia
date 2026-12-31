package materia.sim.blueprint.ui;

import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintDynamicClash;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintSweepMotionRequest;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintSweepMotionResult;
import materia.cad.blueprint.commands.BlueprintMotionSweep;
import materia.sim.blueprint.ui.BlueprintDragInterference.DragInterferencePair;
import materia.sim.blueprint.ui.BlueprintDragInterference.LocalBoundsMm;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ConstrainedAssemblyDrag;
import materia.project.authoring.ConstrainedAssemblyDrag.ConstrainedAssemblyDragUpdate;
import std.Observable;

/** Live inspector descriptor for one kinematic mate (`prismatic`, `revolute`, or `continuous`). */
typedef KinematicJointState = {
  final key:String;
  final id:Null<String>;
  final label:String;
  final kind:String;
  final axis:String;
  final from:String;
  final to:String;
  final unit:String;
  final min:Null<Float>;
  final max:Null<Float>;
  final sliderMin:Float;
  final sliderMax:Float;
  final home:Float;
  final value:Float;
  final previewValue:Float;
  final isPreviewDirty:Bool;
}

/** Live inspector descriptor for one kinematic joint inside a flexible sub-assembly instance. */
typedef FlexibleSubAssemblyJointState = {
  final key:String;
  final occurrenceId:String;
  final jointId:String;
  final label:String;
  final kind:String;
  final axis:String;
  final axisVec:Array<Float>;
  final toOccurrence:String;
  final unit:String;
  final min:Null<Float>;
  final max:Null<Float>;
  final sliderMin:Float;
  final sliderMax:Float;
  final home:Float;
  final value:Float;
  final previewValue:Float;
  final isPreviewDirty:Bool;
}

/** Poses `BlueprintAssemblySession` without recompiling it: joint previews, flexible sub-assembly joints and constrained
 * drags with their interference checks, each committed as one edit. */
class BlueprintKinematicController implements Observable {
  public private(set) var jointPreviewRevision:Int = 0;
  public private(set) var constrainedDragActive:Bool = false;
  public private(set) var constrainedDragRevision:Int = 0;
  public private(set) var dragInterferencePairs:Array<DragInterferencePair> = [];
  @:unobservable var activeConstrainedDrag:Null<ConstrainedAssemblyDrag> = null;
  @:unobservable var preConstrainedDragAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var dragBoundsCache:Map<String, LocalBoundsMm> = Map();
  @:unobservable var flexJointPreviews:Map<String, Map<String, Float>> = Map();

  public function new(final session:BlueprintAssemblySession) {}

  /** Drop the drag for another assembly. */
  public function reset():Void {
    clearConstrainedDragState();
    jointPreviewRevision++;
    constrainedDragRevision++;
  }

  public function close():Void {
    reset();
    flexJointPreviews = Map();
  }

  /** All kinematic joints exposed by `flexible = true` sub-assembly instances in this assembly. */
  public function flexibleSubAssemblyJoints():Array<FlexibleSubAssemblyJointState> {
    _ = session.revision;
    _ = jointPreviewRevision;
    final current = session.assembly;
    if (session.closed || current == null) return [];
    final out:Array<FlexibleSubAssemblyJointState> = [];
    for (occ in current.resolved) {
      if (!occ.flexible || occ.isPatternInstance) continue;
      final bp = occ.blueprint;
      if (bp == null) continue;
      final previews = flexJointPreviews.get(occ.id);
      for (facet in bp.facets) {
        if (facet.kind != "assembly.joint") continue;
        final jId = facetStringValue(facet, "id");
        if (jId == null || jId == "") continue;
        final kind = facetStringValue(facet, "kind") ?? "revolute";
        final unit = kind == "prismatic" ? "mm" : "deg";
        final labelRaw = facetStringValue(facet, "label") ?? "";
        final label = labelRaw != "" ? '${occ.label}: $labelRaw' : '${occ.label}: $jId';
        final minVal = facetFloatValue(facet, "min");
        final maxVal = facetFloatValue(facet, "max");
        final homeVal = facetFloatValue(facet, "home") ?? 0.0;
        final authoredVal = occ.jointOverrides.get(jId) ?? (facetFloatValue(facet, "value") ?? homeVal);
        final previewVal = previews?.get(jId) ?? authoredVal;
        final defaultMin = kind == "prismatic" ? -100.0 : -180.0;
        final defaultMax = kind == "prismatic" ? 100.0 : 180.0;
        final sliderMin = minVal ?? defaultMin;
        final sliderMax = maxVal ?? defaultMax;
        out.push({
          key: '${occ.id}::$jId',
          occurrenceId: occ.id,
          jointId: jId,
          label: label,
          kind: kind,
          axis: facetStringValue(facet, "axis") ?? "z",
          axisVec: [
            facetFloatValue(facet, "axisX") ?? 0.0,
            facetFloatValue(facet, "axisY") ?? 0.0,
            facetFloatValue(facet, "axisZ") ?? 1.0
          ],
          toOccurrence: facetStringValue(facet, "toOccurrence") ?? "",
          unit: unit,
          min: minVal,
          max: maxVal,
          sliderMin: sliderMin,
          sliderMax: sliderMax,
          home: homeVal,
          value: authoredVal,
          previewValue: previewVal,
          isPreviewDirty: Math.abs(previewVal - authoredVal) > 1e-6
        });
      }
    }
    return out;
  }

  /** Scrub a flexible sub-assembly instance's internal joint live without dirtying `.assembly.hxon`. */
  public function setFlexibleJointPreview(occId:String, jointId:String, value:Float):Result<Float, String> {
    final base = session.authoredAssembly ?? session.assembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    if (!Math.isFinite(value)) return Err('Joint value for "$occId::$jointId" must be finite');
    var occMap = flexJointPreviews.get(occId);
    if (occMap == null) {
      occMap = Map<String, Float>();
      flexJointPreviews.set(occId, occMap);
    }
    occMap.set(jointId, value);
    final currentTarget = session.assembly ?? base;
    final next = try session.note(currentTarget.withSubAssemblyJointValues(occId, occMap, session.registry));
    session.showAssembly(next);
    session.clearError();
    jointPreviewRevision++;
    session.notifyChanged();
    return Ok(value);
  }

  /** Commit live previewed flexible sub-assembly joint overrides into `.assembly.hxon` as one undo step. */
  public function commitFlexibleJointOverrides(occId:String):Result<Bool, String> {
    final base = session.authoredAssembly ?? session.assembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final occ = base.occurrence(occId);
    if (occ == null) return Err('Unknown component #$occId');
    final merged = Map<String, Float>();
    for (k => v in occ.jointOverrides) merged.set(k, v);
    final previewMap = flexJointPreviews.get(occId);
    if (previewMap == null) return Ok(false);
    for (k => v in previewMap) merged.set(k, v);
    flexJointPreviews.remove(occId);
    return switch session.setJointOverrides(occId, merged) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        flexJointPreviews.set(occId, previewMap);
        Err(reason);
    };
  }

  static function facetStringValue(facet:materia.component.Blueprint.BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s): s;
      default: null;
    };
  }

  static function facetFloatValue(facet:materia.component.Blueprint.BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  /** All kinematic mates (`prismatic`, `revolute`, `continuous`) with limits, home, authored, and live preview values. */
  public function kinematicJoints():Array<KinematicJointState> {
    _ = session.revision;
    _ = jointPreviewRevision;
    final base = session.authoredAssembly;
    return (session.closed || base == null)
      ? [] : BlueprintJointPreview.kinematicJoints(base, session.preview.jointOverrides);
  }

  /** Whether any live kinematic joint preview currently differs from its authored `.assembly.hxon` value. */
  public function hasDirtyJointPreview():Bool {
    _ = session.revision;
    _ = jointPreviewRevision;
    final base = session.authoredAssembly;
    return (session.closed || base == null)
      ? false : BlueprintJointPreview.hasDirtyPreview(base, session.preview.jointOverrides);
  }

  /** Scrub a kinematic joint live without modifying or dirtying `.assembly.hxon`. */
  public function setJointPreview(jointKey:String, value:Float):Result<Float, String> {
    final base = session.preview.previewAuthoredAssembly ?? session.authoredAssembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final next = try session.note(BlueprintJointPreview.withJointValue(base, session.preview.jointOverrides, jointKey,
      value));
    _ = try applyJointOverrides(base, next.nextOverrides);
    return Ok(next.clamped);
  }

  /** Reset a single kinematic joint's live preview coordinate to its authored `home` value. */
  public function resetJointToHome(jointKey:String):Result<Float, String> {
    final base = session.preview.previewAuthoredAssembly ?? session.authoredAssembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final mate = BlueprintJointPreview.findKinematicMate(base, jointKey);
    if (mate == null) {
      return session.reject('Unknown kinematic joint "$jointKey"');
    }
    return setJointPreview(BlueprintJointPreview.canonicalMateKey(mate), mate.home);
  }

  /** Reset all kinematic joints' live preview coordinates to their authored `home` values in one update. */
  public function resetJointsToHome():Result<Bool, String> {
    final base = session.preview.previewAuthoredAssembly ?? session.authoredAssembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final reset = BlueprintJointPreview.resetAllOverrides(base);
    if (!reset.hasKinematic) return Ok(false);
    _ = try applyJointOverrides(base, reset.nextOverrides);
    return Ok(true);
  }

  /** Persist all currently previewed kinematic joint values into `.assembly.hxon` as one undoable edit. */
  public function commitJointValues():Result<Bool, String> {
    final base = session.authoredAssembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final dirty = BlueprintJointPreview.dirtyValuesForCommit(base, session.preview.jointOverrides);
    if (dirty.count == 0) return Ok(false);
    final candidate = try session.note(ComponentAssembly.setMateValues(session.source, dirty.values));
    final savedOverrides = BlueprintJointPreview.copyFloatMap(session.preview.jointOverrides);
    session.preview.resetJointOverrides();
    return switch session.commitCandidate(candidate) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        session.preview.jointOverrides = savedOverrides;
        Err(reason);
    };
  }

  /**
   * Sweep every kinematic joint of the committed assembly through its travel, over the session's compiled solids,
   * then preview the worst colliding pose if there is one. The preview does not dirty the document.
   */
  public function sweepMotion():Result<BlueprintSweepMotionResult, String> {
    if (session.fastPreviewActive || session.preview.previewSourceText != null) session.cancelParameterPreview();
    cancelConstrainedDrag();
    final base = session.authoredAssembly;
    if (session.closed || base == null) return Err("No open blueprint assembly");
    final result = try session.note(BlueprintMotionSweep.run(base, session.registry, session.compilation.compiledById,
      BlueprintSweepMotionRequest(), session.path));
    final worst = worstClash(result.dynamicClashes);
    if (worst != null) {
      final overrides = Map<String, Float>();
      for (coordinate in worst.worstClashQ) {
        final mate = BlueprintJointPreview.findKinematicMate(base, coordinate.joint);
        if (mate == null || Math.abs(coordinate.value - mate.value) <= 1e-9) continue;
        overrides.set(coordinate.joint, coordinate.value);
      }
      _ = try applyJointOverrides(base, overrides);
    }
    return Ok(result);
  }

  /** The clash to show: one that appears only in motion before one already there at home, then the largest. */
  public static function worstClash(clashes:Array<BlueprintDynamicClash>):Null<BlueprintDynamicClash> {
    var worst:Null<BlueprintDynamicClash> = null;
    for (clash in clashes) {
      if (worst == null || (clash.midStrokeOnly && !worst.midStrokeOnly)
        || (clash.midStrokeOnly == worst.midStrokeOnly && clash.maxOverlapVolumeMm3 > worst.maxOverlapVolumeMm3)) {
        worst = clash;
      }
    }
    return worst;
  }

  /**
   * Begin a live 60fps constrained viewport drag on `#occurrenceId` grabbed at world-space
   * `(grabX, grabY, grabZ)` (assembly length units), updating occurrence poses without OCCT recompilation.
   */
  public function beginConstrainedDrag(occurrenceId:String, grabX:Float, grabY:Float,
      grabZ:Float):Result<Bool, String> {
    final current = session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    if (activeConstrainedDrag != null || constrainedDragActive) cancelConstrainedDrag();
    final started = try session.note(current.beginConstrainedDragAt(occurrenceId, grabX, grabY, grabZ));
    preConstrainedDragAssembly = current;
    activeConstrainedDrag = started;
    dragBoundsCache = BlueprintDragInterference.captureBoundsCache(session);
    dragInterferencePairs = [];
    constrainedDragActive = true;
    session.clearError();
    constrainedDragRevision++;
    return Ok(true);
  }

  /**
   * Update the active constrained drag toward world-space `(targetX, targetY, targetZ)` (assembly length units),
   * updating occurrence poses in place at 60fps with zero OCCT recompilation.
   */
  public function updateConstrainedDrag(targetX:Float, targetY:Float,
      targetZ:Float):Result<ConstrainedAssemblyDragUpdate, String> {
    final drag = activeConstrainedDrag;
    if (session.closed || drag == null) return Err("No active constrained drag");
    final update = drag.moveTo(targetX, targetY, targetZ);
    var nextAssembly = update.assembly;
    if (nextAssembly.couples.length > 0) {
      final drivenSet = Map<String, Bool>();
      for (c in nextAssembly.couples) drivenSet.set(c.driven, true);
      final driverOverrides = Map<String, Float>();
      var hasDrivers = false;
      for (k => v in update.jointValues) {
        if (!drivenSet.exists(k)) {
          driverOverrides.set(k, v);
          hasDrivers = true;
        }
      }
      if (hasDrivers) {
        if (nextAssembly.withJointValues(driverOverrides, session.registry) is Ok(coupledAsm)) {
          nextAssembly = coupledAsm;
        }
      }
    }
    session.showAssembly(nextAssembly);
    dragInterferencePairs = BlueprintDragInterference.evaluate(nextAssembly, dragBoundsCache,
      session.dragClearanceThresholdMm, drag.occurrenceId);
    session.integrityOverlay.updateFromDragInterference(dragInterferencePairs);
    session.clearError();
    constrainedDragRevision++;
    jointPreviewRevision++;
    session.parts.integrity.noteChanged();
    session.integrityOverlay.updateAssemblyOverlays(session, nextAssembly);
    session.notifyIntegrityOverlayChanged();
    session.notifyChanged();
    return Ok(update);
  }

  /** End an active constrained drag session while keeping live dragged poses as a non-dirty preview. */
  public function finishConstrainedDragPreview():Void {
    if (!constrainedDragActive && activeConstrainedDrag == null) return;
    clearConstrainedDragState();
    constrainedDragRevision++;
    jointPreviewRevision++;
    session.parts.integrity.noteChanged();
    session.integrityOverlay.updateAssemblyOverlays(session);
    session.notifyIntegrityOverlayChanged();
    session.notifyChanged();
  }

  /**
   * Commit the active constrained drag as ONE undoable AST edit into `.assembly.hxon`
   * (persisting updated kinematic joint values and/or ungrounded free occurrence poses).
   */
  public function commitConstrainedDrag():Result<Bool, String> {
    final drag = activeConstrainedDrag;
    if (session.closed || drag == null) return Err("No active constrained drag");
    final candidate = try session.note(drag.buildCommitSource(session.source));
    clearConstrainedDragState();
    if (candidate == session.source) {
      final base = session.authoredAssembly;
      if (base != null) session.applyActiveAssembly(base);
      constrainedDragRevision++;
      jointPreviewRevision++;
      session.notifyChanged();
      return Ok(false);
    }
    return switch session.commitCandidate(candidate, "Constrained drag") {
      case Ok(changed):
        constrainedDragRevision++;
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        final base = session.authoredAssembly;
        if (base != null) session.applyActiveAssembly(base);
        constrainedDragRevision++;
        jointPreviewRevision++;
        session.notifyChanged();
        Err(reason);
    };
  }

  /** Cancel the active constrained drag and restore pre-drag poses cleanly with zero OCCT leaks. */
  public function cancelConstrainedDrag():Void {
    if (!constrainedDragActive && activeConstrainedDrag == null) return;
    final restore = preConstrainedDragAssembly ?? session.authoredAssembly;
    clearConstrainedDragState();
    if (restore != null) session.showAssembly(restore);
    session.clearError();
    constrainedDragRevision++;
    jointPreviewRevision++;
    session.integrityOverlay.updateAssemblyOverlays(session);
    session.notifyChanged();
  }

  function applyJointOverrides(base:EvaluatedAssembly, nextOverrides:Map<String, Float>):Result<Void, String> {
    final applied = try session.note(session.preview.applyJointOverrides(base, nextOverrides, session.registry));
    session.showAssembly(applied.assembly);
    session.clearError();
    jointPreviewRevision++;
    session.integrityOverlay.updateAssemblyOverlays(session, applied.assembly);
    session.parts.integrity.checkPosedJoints(applied.assembly, applied.unchanged);
    session.notifyChanged();
    return Ok();
  }

  public function clearConstrainedDragState():Void {
    activeConstrainedDrag = null;
    preConstrainedDragAssembly = null;
    dragBoundsCache = Map();
    dragInterferencePairs = [];
    session.integrityOverlay.clearDragInterference();
    if (constrainedDragActive) constrainedDragActive = false;
  }
}
