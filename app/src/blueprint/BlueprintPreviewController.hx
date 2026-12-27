package app.blueprint;

import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.BlueprintIntegrity;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentProjectDiscovery;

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
  public private(set) var previewOwnedCompiledByHash:Map<String, CompiledBlueprint> = new Map();
  public private(set) var fastPreviewActive:Bool = false;
  public private(set) var fastPreviewCompileCount:Int = 0;
  public var jointOverrides:Map<String, Float> = new Map();

  var previewMeshesById:Map<String, FastPreviewMesh> = new Map();
  var previewMeshesByHash:Map<String, FastPreviewMesh> = new Map();
  var previewResolvedCompiledById:Map<String, CompiledBlueprint> = new Map();

  public function new() {}

  /**
   * Evaluate `candidateSource` and build Manifold fast-preview meshes for changed occurrences,
   * reusing committed OCCT handles for unchanged hashes and falling back to OCCT only when needed.
   */
  public function stageSourcePreview(candidateSource:String, registry:ComponentRegistry,
      assetResolver:Null<(String) -> Result<String, String>>, store:BlueprintCompilationStore,
      circularSegments:Int):Result<PreviewStageOutcome, String> {
    final evaluated = switch ComponentAssembly.open(candidateSource, registry) {
      case Ok(v): v;
      case Err(reason): return Err(reason);
    };
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err(errors.join("; "));
    }

    final nextPreviewMeshesById = new Map<String, FastPreviewMesh>();
    final nextPreviewMeshesByHash = new Map<String, FastPreviewMesh>();
    final nextResolvedCompiledById = new Map<String, CompiledBlueprint>();
    final nextOwnedCompiledByHash = new Map<String, CompiledBlueprint>();
    final newlyCompiledOcct:Array<CompiledBlueprint> = [];
    var newlyPreviewedManifold = 0;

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

      switch BlueprintCompiler.compileFastPreviewMeshWithRegistry(bp, registry, circularSegments, false,
        MAX_SUBASSEMBLY_DEPTH) {
        case Ok(fastMesh):
          nextPreviewMeshesByHash.set(key, fastMesh);
          nextPreviewMeshesById.set(occ.id, fastMesh);
          newlyPreviewedManifold++;
        case Err(_):
          switch BlueprintCompiler.compileWithRegistry(bp, registry, assetResolver, MAX_SUBASSEMBLY_DEPTH) {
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

    final oldPreviewOwned = previewOwnedCompiledByHash;
    previewSourceText = candidateSource;
    previewAuthoredAssembly = evaluated;
    previewMeshesById = nextPreviewMeshesById;
    previewMeshesByHash = nextPreviewMeshesByHash;
    previewResolvedCompiledById = nextResolvedCompiledById;
    previewOwnedCompiledByHash = nextOwnedCompiledByHash;
    fastPreviewActive = true;
    fastPreviewCompileCount += newlyPreviewedManifold;
    return Ok({
      assembly: evaluated,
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
    previewMeshesById = new Map();
    previewMeshesByHash = new Map();
    previewResolvedCompiledById = new Map();
    previewOwnedCompiledByHash = new Map();
    fastPreviewActive = false;
    return owned;
  }

  /** Reset preview compile counter (called when opening a new document). */
  public function resetCompileCount():Void {
    fastPreviewCompileCount = 0;
  }

  /** Clear live kinematic joint overrides. */
  public function resetJointOverrides():Void {
    jointOverrides = new Map();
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
        jointOverrides = new Map();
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
      switch base.withJointValues(nextOverrides, registry) {
        case Ok(previewed): previewed;
        case Err(reason): return Err(reason);
      }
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
    var cx = 0.0, cy = 0.0, cz = 0.0;
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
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
    var dx = p.ox - cx, dy = p.oy - cy, dz = p.oz - cz;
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
    return new BlueprintPose(p.ox + dx * explodeFactor, p.oy + dy * explodeFactor, p.oz + dz * explodeFactor,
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
