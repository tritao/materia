package materia.sim.blueprint.ui;

import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentProjectDiscovery;

/** Outcome of staging a live Manifold fast-preview source candidate. */
typedef PreviewStageOutcome = {
  final assembly:EvaluatedAssembly;
  final newlyCompiledOcctCount:Int;
  final oldPreviewOwned:Map<String, CompiledBlueprint>;
  final retainedPreviewOwned:Map<String, CompiledBlueprint>;
}

/**
 * Manages transient live-preview state for `BlueprintAssemblySession`:
 * - Manifold fast-preview mesh staging and OCCT fallback ownership during live parameter drags
 * - Kinematic joint override maps and pose-only re-evaluation
 * - Radial explode display poses and zero-recompile live joint clash checks
 */
class BlueprintPreviewController {
  static inline final MAX_SUBASSEMBLY_DEPTH = ComponentProjectDiscovery.MAX_SUBASSEMBLY_DEPTH;

  public private(set) var previewSourceText:Null<String> = null;
  public private(set) var previewAuthoredAssembly:Null<EvaluatedAssembly> = null;
  public private(set) var previewOwnedCompiledByHash:Map<String, CompiledBlueprint> = Map();
  public private(set) var fastPreviewActive:Bool = false;
  public private(set) var fastPreviewCompileCount:Int = 0;
  public var jointOverrides:Map<String, Float> = Map();

  var previewMeshesById:Map<String, FastPreviewMesh> = Map();
  var previewMeshesByHash:Map<String, FastPreviewMesh> = Map();
  var previewResolvedCompiledById:Map<String, CompiledBlueprint> = Map();

  public function new() {}

  /**
   * Evaluate `candidateSource` and build Manifold fast-preview meshes for changed occurrences,
   * reusing committed OCCT handles for unchanged hashes and falling back to OCCT only when needed.
   */
  public function stageSourcePreview(candidateSource:String, registry:ComponentRegistry,
      assetStore:Null<AssetStore>, store:BlueprintCompilationStore,
      circularSegments:Int):Result<PreviewStageOutcome, String> {
    final evaluated = ComponentAssembly.open(candidateSource, registry)?;
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err(errors.join("; "));
    }

    final nextPreviewMeshesById = Map<String, FastPreviewMesh>();
    final nextPreviewMeshesByHash = Map<String, FastPreviewMesh>();
    final nextResolvedCompiledById = Map<String, CompiledBlueprint>();
    final nextOwnedCompiledByHash = Map<String, CompiledBlueprint>();
    final newlyCompiledOcct:Array<CompiledBlueprint> = [];
    var newlyPreviewedManifold = 0;

    final topoNeededOccs = Map<String, Bool>();
    if (evaluated.pendingTopologyMates.length > 0) {
      for (mate in evaluated.mates) {
        final f = BlueprintJointPreview.splitPortRef(mate.from);
        final t = BlueprintJointPreview.splitPortRef(mate.to);
        if (f != null) {
          final fp = evaluated.occurrence(f.occId)?.blueprint?.port(f.portName);
          if (fp != null && fp.anchor.match(TopologyAnchor(_))) topoNeededOccs.set(f.occId, true);
        }
        if (t != null) {
          final tp = evaluated.occurrence(t.occId)?.blueprint?.port(t.portName);
          if (tp != null && tp.anchor.match(TopologyAnchor(_))) topoNeededOccs.set(t.occId, true);
        }
      }
    }

    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        BlueprintCompilationStore.disposeList(newlyCompiledOcct);
        return Err('Occurrence #${occ.id} ("${occ.componentId}") produced no blueprint');
      }
      final key = occ.hash ?? bp.hash();

      final committedHit = store.lookupCommittedByHash(key, BlueprintCompilationStore.isSelfContainedBlueprint(bp));
      if (committedHit != null) {
        nextResolvedCompiledById.set(occ.id, committedHit);
        continue;
      }

      final needsOcctPorts = topoNeededOccs.exists(occ.id);
      if (!needsOcctPorts) {
        final inPassPreview = nextPreviewMeshesByHash.get(key);
        if (inPassPreview != null) {
          nextPreviewMeshesById.set(occ.id, inPassPreview);
          continue;
        }
        final prevPreview = previewMeshesByHash.get(key);
        if (prevPreview != null) {
          nextPreviewMeshesByHash.set(key, prevPreview);
          nextPreviewMeshesById.set(occ.id, prevPreview);
          continue;
        }
      }

      final inPassOcct = nextOwnedCompiledByHash.get(key);
      if (inPassOcct != null) {
        nextResolvedCompiledById.set(occ.id, inPassOcct);
        continue;
      }
      final prevOcct = previewOwnedCompiledByHash.get(key);
      if (prevOcct != null) {
        nextOwnedCompiledByHash.set(key, prevOcct);
        nextResolvedCompiledById.set(occ.id, prevOcct);
        continue;
      }

      final compiledFast:Null<FastPreviewMesh> = if (needsOcctPorts) {
        null;
      } else {
        switch BlueprintCompiler.compileFastPreviewMeshWithRegistry(bp, registry, circularSegments, false,
          MAX_SUBASSEMBLY_DEPTH, assetStore) {
          case Ok(fastMesh): fastMesh;
          case Err(_): null;
        }
      };
      if (compiledFast != null) {
        nextPreviewMeshesByHash.set(key, compiledFast);
        nextPreviewMeshesById.set(occ.id, compiledFast);
        newlyPreviewedManifold++;
      } else {
        switch BlueprintCompiler.compileWithRegistry(bp, registry, assetStore, MAX_SUBASSEMBLY_DEPTH,
          externalFeature: store.externalFeature) {
          case Ok(compiledBp):
            nextOwnedCompiledByHash.set(key, compiledBp);
            nextResolvedCompiledById.set(occ.id, compiledBp);
            newlyCompiledOcct.push(compiledBp);
          case Err(reason):
            BlueprintCompilationStore.disposeList(newlyCompiledOcct);
            return Err('Occurrence #${occ.id} ("${occ.componentId}"): $reason');
        }
      }
    }

    final finalEvaluated = if (evaluated.pendingTopologyMates.length > 0) {
      final resolvedLocalPorts = Map<String, Map<String, BlueprintPose>>();
      for (occId => compiledBp in nextResolvedCompiledById) {
        final portMap = Map<String, BlueprintPose>();
        for (portName => rp in compiledBp.ports) portMap.set(portName, rp.pose);
        resolvedLocalPorts.set(occId, portMap);
      }
      _ = BlueprintCompiler.addMateFacePorts(evaluated, resolvedLocalPorts,
        id -> nextResolvedCompiledById.get(id)?.part?.shape);
      switch evaluated.resolveWithPortFrames(resolvedLocalPorts) {
        case Ok(solved): solved;
        case Err(_): evaluated;
      }
    } else {
      evaluated;
    };

    final oldPreviewOwned = previewOwnedCompiledByHash;
    previewSourceText = candidateSource;
    previewAuthoredAssembly = finalEvaluated;
    previewMeshesById = nextPreviewMeshesById;
    previewMeshesByHash = nextPreviewMeshesByHash;
    previewResolvedCompiledById = nextResolvedCompiledById;
    previewOwnedCompiledByHash = nextOwnedCompiledByHash;
    fastPreviewActive = true;
    fastPreviewCompileCount += newlyPreviewedManifold;
    return Ok({
      assembly: finalEvaluated,
      newlyCompiledOcctCount: newlyCompiledOcct.length,
      oldPreviewOwned: oldPreviewOwned,
      retainedPreviewOwned: nextOwnedCompiledByHash
    });
  }

  /** Clear transient Manifold preview tables and return any owned OCCT fallback handles for disposal. */
  public function clearPreviewStateOnly():Map<String, CompiledBlueprint> {
    final owned = previewOwnedCompiledByHash;
    previewSourceText = null;
    previewAuthoredAssembly = null;
    previewMeshesById = Map();
    previewMeshesByHash = Map();
    previewResolvedCompiledById = Map();
    previewOwnedCompiledByHash = Map();
    fastPreviewActive = false;
    return owned;
  }

  /** Reset preview compile counter (called when opening a new document). */
  public function resetCompileCount():Void {
    fastPreviewCompileCount = 0;
  }

  /** Clear live kinematic joint overrides. */
  public function resetJointOverrides():Void {
    jointOverrides = Map();
  }

  /** Active Manifold fast-preview mesh for `occurrenceId`, or null. */
  public function previewMesh(occurrenceId:String):Null<FastPreviewMesh> {
    return previewMeshesById.get(occurrenceId);
  }

  /** Borrow the preview-resolved OCCT handle for `occurrenceId` while fast preview is active, or null. */
  @:borrowed public function compiledInPreview(occurrenceId:String):Null<CompiledBlueprint> {
    return fastPreviewActive ? previewResolvedCompiledById.get(occurrenceId) : null;
  }

  /** Prune `jointOverrides` against `base` and return the active evaluated assembly with joint overrides applied. */
  public function applyActiveAssembly(base:EvaluatedAssembly, registry:ComponentRegistry):EvaluatedAssembly {
    final pruned = BlueprintJointPreview.pruneOverrides(base, jointOverrides);
    jointOverrides = pruned.pruned;
    if (pruned.count == 0) return base;
    return switch base.withJointValues(pruned.pruned, registry) {
      case Ok(previewed): previewed;
      case Err(_):
        jointOverrides = Map();
        base;
    };
  }

  /** Evaluate `base` with `nextOverrides` and update `jointOverrides` on success. */
  public function applyJointOverrides(base:EvaluatedAssembly, nextOverrides:Map<String, Float>,
      registry:ComponentRegistry):Result<{
        assembly:EvaluatedAssembly,
        unchanged:Bool
      }, String> {
    final unchanged = sameFloatMap(jointOverrides, nextOverrides);
    var hasAny = false;
    for (_ in nextOverrides.keys()) {
      hasAny = true;
      break;
    }
    final nextAssembly = if (!hasAny) {
      base;
    } else {
      base.withJointValues(nextOverrides, registry)?;
    };
    jointOverrides = nextOverrides;
    return Ok({assembly: nextAssembly, unchanged: unchanged});
  }

  /** Run zero-recompile overlap checking against already-compiled solids during a kinematic joint drag. */
  public static function checkLiveJointClash(targetAssembly:EvaluatedAssembly,
      compiledById:Map<String, CompiledBlueprint>, opts:BlueprintIntegrityOptions):{
        report:BlueprintIntegrityReport,
        clashCount:Int,
        maxOverlapMm3:Float
      } {
    final report = BlueprintIntegrity.checkCompiled(targetAssembly, compiledById, opts);
    var maxOverlap = 0.0;
    for (ov in report.overlaps) {
      if (Math.isFinite(ov.volume) && ov.volume > maxOverlap) maxOverlap = ov.volume;
    }
    return {
      report: report,
      clashCount: report.overlaps.length,
      maxOverlapMm3: maxOverlap
    };
  }

  /** Compute radial explode display pose for `occ` at `explodeFactor` in `[0..1]`. */
  public static function displayPoseFor(eval:Null<EvaluatedAssembly>, occ:ResolvedOccurrence,
      explodeFactor:Float):BlueprintPose {
    if (explodeFactor <= 1e-6) return occ.pose;
    if (eval == null || eval.resolved.length <= 1) return occ.pose;
    var cx = 0.0;
    var cy = 0.0;
    var cz = 0.0;
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    final n = eval.resolved.length;
    for (item in eval.resolved) {
      final p = item.pose;
      cx += p.ox;
      cy += p.oy;
      cz += p.oz;
      minX = Math.min(minX, p.ox);
      minY = Math.min(minY, p.oy);
      minZ = Math.min(minZ, p.oz);
      maxX = Math.max(maxX, p.ox);
      maxY = Math.max(maxY, p.oy);
      maxZ = Math.max(maxZ, p.oz);
    }
    cx /= n;
    cy /= n;
    cz /= n;
    final span = Math.max(40.0, Math.sqrt((maxX - minX) * (maxX - minX) + (maxY - minY) * (maxY - minY)
      + (maxZ - minZ) * (maxZ - minZ)));
    final p = occ.pose;
    var dx = p.ox - cx;
    var dy = p.oy - cy;
    var dz = p.oz - cz;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist < 1e-4) {
      // Deterministic vertical spread for occurrences sharing the centroid.
      final idx = eval.resolved.indexOf(occ);
      dx = 0.0;
      dy = 0.0;
      dz = (idx - (n - 1) * 0.5) * (span * 0.35);
    } else {
      final push = (dist * 0.65 + span * 0.15) / dist;
      dx *= push;
      dy *= push;
      dz *= push;
    }
    return BlueprintPose(p.ox + dx * explodeFactor, p.oy + dy * explodeFactor, p.oz + dz * explodeFactor,
      p.xx, p.xy, p.xz,
      p.yx, p.yy, p.yz,
      p.zx, p.zy, p.zz);
  }

  public static function sameFloatMap(a:Map<String, Float>, b:Map<String, Float>):Bool {
    var countA = 0;
    for (k => v in a) {
      countA++;
      final bv = b.get(k);
      if (bv == null || Math.abs(v - bv) > 1e-9) return false;
    }
    var countB = 0;
    for (_ in b.keys()) countB++;
    return countA == countB;
  }
}
