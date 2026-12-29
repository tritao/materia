package materia.sim.blueprint.ui;

import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import materia.cad.parametric.BlueprintIntegrity.BlueprintSweepReport;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentProjectDiscovery;

/** Result of evaluating and compiling one candidate ADR-006 assembly revision. */
typedef CompiledRevision = {
  final assembly:EvaluatedAssembly;
  final compiledById:Map<String, CompiledBlueprint>;
  final newlyCompiledByHash:Map<String, CompiledBlueprint>;
  final promotedFromPreview:Map<String, CompiledBlueprint>;
  final nonSelfContainedHashes:Map<String, Bool>;
  final newlyCompiledCount:Int;
  final cacheHits:Int;
}

/**
 * Owns OCCT `CompiledBlueprint` handle lifecycle, shared `CompiledBlueprintCache` pinning, and
 * hash-deduplicated revision compilation for `BlueprintAssemblySession`.
 *
 * Ownership contract for committed OCCT handles:
 * - `blueprintCache` owns all cached `CompiledBlueprint` solids (session-private when `ownsBlueprintCache`,
 *   caller-shared otherwise).
 * - `sessionOwnedByHash` holds ONLY non-self-contained (`SubAssembly` / `PinnedAsset`) handles compiled
 *   against a changed registry that collided with an existing hash in a shared (`!ownsBlueprintCache`)
 *   `blueprintCache`; always empty when `ownsBlueprintCache` is true.
 * - `compiledById` stores borrowed pointers to each occurrence's active `CompiledBlueprint`.
 */
class BlueprintCompilationStore {
  static inline final MAX_SUBASSEMBLY_DEPTH = ComponentProjectDiscovery.MAX_SUBASSEMBLY_DEPTH;

  public private(set) var compiledById:Map<String, CompiledBlueprint> = Map();
  public private(set) var blueprintCache:CompiledBlueprintCache;
  public final ownsBlueprintCache:Bool;
  public private(set) var compileCount:Int = 0;

  var sessionOwnedByHash:Map<String, CompiledBlueprint> = Map();
  var pinnedCacheHashes:Map<String, Bool> = Map();

  public function new(?blueprintCache:CompiledBlueprintCache,
      public final externalFeature:Null<ExternalFeatureProvider> = null) {
    this.ownsBlueprintCache = blueprintCache == null;
    this.blueprintCache = blueprintCache ?? CompiledBlueprintCache();
  }

  /** Reopen a session-owned cache if previously closed, or report an error for a closed shared cache. */
  public function ensureCacheOpen():Result<Void, String> {
    if (!blueprintCache.closed) return Ok();
    if (ownsBlueprintCache) {
      blueprintCache = CompiledBlueprintCache();
      return Ok();
    }
    return Err("CompiledBlueprintCache is closed");
  }

  /** Evaluate `candidateSource` and compile any missing occurrences with cache/session/preview reuse. */
  public function evaluateAndCompile(candidateSource:String, reg:ComponentRegistry,
      assetStore:Null<AssetStore>,
      previewOwnedByHash:Null<Map<String, CompiledBlueprint>>,
      registryChanged:Bool):Result<CompiledRevision, String> {
    final evaluated = try ComponentAssembly.open(candidateSource, reg);
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err(errors.join("; "));
    }
    final nextById = Map<String, CompiledBlueprint>();
    final inRevisionByHash = Map<String, CompiledBlueprint>();
    final newlyCompiledByHash = Map<String, CompiledBlueprint>();
    final promotedFromPreview = Map<String, CompiledBlueprint>();
    final nonSelfContainedHashes = Map<String, Bool>();
    var newlyCompiledCount = 0;
    var cacheHits = 0;
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        disposeUnique(newlyCompiledByHash);
        return Err('Occurrence #${occ.id} ("${occ.componentId}") produced no blueprint');
      }
      final key = occ.hash ?? bp.hash();
      final inRevision = inRevisionByHash.get(key);
      if (inRevision != null) {
        nextById.set(occ.id, inRevision);
        continue;
      }
      final selfContained = isSelfContainedBlueprint(bp);
      if (!registryChanged || selfContained) {
        if (!registryChanged) {
          final owned = sessionOwnedByHash.get(key);
          if (owned != null) {
            inRevisionByHash.set(key, owned);
            nextById.set(occ.id, owned);
            continue;
          }
        }
        final cached = blueprintCache.get(key);
        if (cached != null) {
          final borrowed = cached.borrowCompiled();
          inRevisionByHash.set(key, borrowed);
          nextById.set(occ.id, borrowed);
          cacheHits++;
          continue;
        }
        if (previewOwnedByHash != null) {
          final promoted = previewOwnedByHash.get(key);
          if (promoted != null) {
            inRevisionByHash.set(key, promoted);
            nextById.set(occ.id, promoted);
            promotedFromPreview.set(key, promoted);
            if (!selfContained) nonSelfContainedHashes.set(key, true);
            continue;
          }
        }
      }
      switch BlueprintCompiler.compileWithRegistry(bp, reg, assetStore, MAX_SUBASSEMBLY_DEPTH, blueprintCache,
        externalFeature) {
        case Ok(compiledBp):
          inRevisionByHash.set(key, compiledBp);
          nextById.set(occ.id, compiledBp);
          newlyCompiledByHash.set(key, compiledBp);
          if (!selfContained) nonSelfContainedHashes.set(key, true);
          newlyCompiledCount++;
        case Err(reason):
          disposeUnique(newlyCompiledByHash);
          return Err('Occurrence #${occ.id} ("${occ.componentId}"): $reason');
      }
    }

    final finalAssembly = if (evaluated.pendingTopologyMates.length > 0) {
      final resolvedLocalPorts = Map<String, Map<String, BlueprintPose>>();
      for (occId => compiledBp in nextById) {
        final portMap = Map<String, BlueprintPose>();
        for (portName => rp in compiledBp.ports) portMap.set(portName, rp.pose);
        resolvedLocalPorts.set(occId, portMap);
      }
      _ = BlueprintCompiler.addMateFacePorts(evaluated, resolvedLocalPorts, id -> nextById.get(id)?.part?.shape);
      switch evaluated.resolveWithPortFrames(resolvedLocalPorts) {
        case Ok(solved):
          if (solved.hasErrors()) {
            disposeUnique(newlyCompiledByHash);
            final errors = [for (d in solved.diagnostics) if (d.severity == Error) d.describe()];
            return Err(errors.join("; "));
          }
          solved;
        case Err(reason):
          disposeUnique(newlyCompiledByHash);
          return Err(reason);
      }
    } else {
      evaluated;
    };

    return Ok({
      assembly: finalAssembly,
      compiledById: nextById,
      newlyCompiledByHash: newlyCompiledByHash,
      promotedFromPreview: promotedFromPreview,
      nonSelfContainedHashes: nonSelfContainedHashes,
      newlyCompiledCount: newlyCompiledCount,
      cacheHits: cacheHits
    });
  }

  /** Atomically swap compiled handles for a newly accepted revision and dispose obsolete ones. */
  public function installCompiled(built:CompiledRevision, registryChanged:Bool, resetCompileCount:Bool = false):Void {
    final oldSessionOwned = sessionOwnedByHash;
    final nextSessionOwned = Map<String, CompiledBlueprint>();
    final nextById = built.compiledById;
    final retainedHashes = Map<String, Bool>();

    // Track active hashes and retain any previously session-owned handles still referenced by this revision.
    for (compiled in nextById) {
      final hash = compiled.blueprintHash;
      retainedHashes.set(hash, true);
      if (oldSessionOwned.get(hash) == compiled) nextSessionOwned.set(hash, compiled);
    }

    function absorbEntry(hash:String, compiled:CompiledBlueprint):Void {
      final isNonSelfContained = built.nonSelfContainedHashes.exists(hash);
      if (!ownsBlueprintCache && registryChanged && isNonSelfContained && blueprintCache.contains(hash)) {
        nextSessionOwned.set(hash, compiled);
        return;
      }
      final canonical = blueprintCache.absorb(hash, compiled, ownsBlueprintCache).borrowCompiled();
      if (canonical != compiled) {
        for (occId => occCompiled in nextById) {
          if (occCompiled == compiled) nextById.set(occId, canonical);
        }
      }
    }

    for (hash => compiled in built.newlyCompiledByHash) absorbEntry(hash, compiled);
    for (hash => compiled in built.promotedFromPreview) absorbEntry(hash, compiled);
    blueprintCache.recordHits(built.cacheHits);

    compiledById = nextById;
    sessionOwnedByHash = nextSessionOwned;
    compileCount = resetCompileCount ? built.newlyCompiledCount : (compileCount + built.newlyCompiledCount);

    if (ownsBlueprintCache) _ = blueprintCache.retainHashes(retainedHashes);
    else syncCachePins(retainedHashes);
    disposeUnretained(oldSessionOwned, sessionOwnedByHash);
  }

  /** Add OCCT compile count incurred by preview fallback compilation. */
  public function addCompileCount(delta:Int):Void {
    compileCount += delta;
  }

  /** Borrow a committed OCCT handle matching `hash` from session ownership or cache, if available. */
  @:borrowed public function lookupCommittedByHash(hash:String, selfContained:Bool):Null<CompiledBlueprint> {
    final owned = sessionOwnedByHash.get(hash);
    if (owned != null) return owned;
    if (selfContained || ownsBlueprintCache) {
      final cached = blueprintCache.get(hash);
      if (cached != null) return cached.borrowCompiled();
    } else {
      for (compiled in compiledById) {
        if (compiled.blueprintHash == hash) return compiled;
      }
    }
    return null;
  }

  /** Borrow the committed `CompiledBlueprint` for `occurrenceId`, or null. */
  @:borrowed public function compiled(occurrenceId:String):Null<CompiledBlueprint> {
    return compiledById.get(occurrenceId);
  }

  /** Sorted occurrence IDs currently materialized in this store. */
  public function compiledIds():Array<String> {
    final ids = [for (id in compiledById.keys()) id];
    ids.sort((a, b) -> std.Comparison.compare(a, b));
    return ids;
  }

  /** Sorted unique `Blueprint.hash()` content hashes referenced by materialized occurrences. */
  public function activeBlueprintHashes():Array<String> {
    final seen = Map<String, Bool>();
    final out:Array<String> = [];
    for (compiled in compiledById) {
      final hash = compiled.blueprintHash;
      if (hash != "" && !seen.exists(hash)) {
        seen.set(hash, true);
        out.push(hash);
      }
    }
    out.sort((a, b) -> std.Comparison.compare(a, b));
    return out;
  }

  /** True when every resolved occurrence in `current` has a compiled OCCT solid in this store. */
  public function allOccurrencesCompiled(current:EvaluatedAssembly):Bool {
    for (occ in current.resolved) {
      if (!compiledById.exists(occ.id)) return false;
    }
    return true;
  }

  /** Run static integrity check reusing compiled solids when all occurrences are materialized. */
  public function runIntegrityCheck(current:EvaluatedAssembly, registry:ComponentRegistry,
      assetStore:Null<AssetStore>,
      options:Null<BlueprintIntegrityOptions>):BlueprintIntegrityReport {
    final opts = BlueprintSessionEdits.resolveIntegrityOptions(options, assetStore, blueprintCache,
      externalFeature);
    return allOccurrencesCompiled(current)
      ? BlueprintIntegrity.checkCompiled(current, compiledById, opts)
      : BlueprintIntegrity.check(current, registry, opts);
  }

  /** Run kinematic sweep integrity check reusing compiled solids when all occurrences are materialized. */
  public function runIntegritySweep(current:EvaluatedAssembly, registry:ComponentRegistry,
      assetStore:Null<AssetStore>, samplesPerJoint:Int,
      options:Null<BlueprintIntegrityOptions>):Result<BlueprintSweepReport, String> {
    final opts = BlueprintSessionEdits.resolveIntegrityOptions(options, assetStore, blueprintCache,
      externalFeature);
    return allOccurrencesCompiled(current)
      ? BlueprintIntegrity.checkSweepCompiled(current, registry, compiledById, samplesPerJoint, opts)
      : BlueprintIntegrity.checkSweep(current, registry, samplesPerJoint, opts);
  }

  /** Release all session-owned handles, unpin shared cache entries, and close a private cache. */
  public function close():Void {
    final oldSessionOwned = sessionOwnedByHash;
    compiledById = Map();
    sessionOwnedByHash = Map();
    releaseAllCachePins();
    disposeUnique(oldSessionOwned);
    if (ownsBlueprintCache) blueprintCache.close();
  }

  function syncCachePins(activeHashes:Map<String, Bool>):Void {
    final nextPinned = Map<String, Bool>();
    for (hash in activeHashes.keys()) {
      if (sessionOwnedByHash.exists(hash) || !blueprintCache.contains(hash)) continue;
      nextPinned.set(hash, true);
      if (!pinnedCacheHashes.exists(hash)) blueprintCache.pin(hash);
    }
    for (hash in pinnedCacheHashes.keys()) {
      if (!nextPinned.exists(hash)) blueprintCache.unpin(hash);
    }
    pinnedCacheHashes = nextPinned;
  }

  function releaseAllCachePins():Void {
    if (!ownsBlueprintCache && !blueprintCache.closed) {
      for (hash in pinnedCacheHashes.keys()) blueprintCache.unpin(hash);
    }
    pinnedCacheHashes = Map();
  }

  public static function isSelfContainedBlueprint(bp:Blueprint):Bool {
    if (bp.assets.length > 0) return false;
    return bp.isPart();
  }

  public static function disposeList(list:Array<CompiledBlueprint>):Void {
    for (compiled in list) compiled.close();
  }

  public static function disposeUnique(byHash:Map<String, CompiledBlueprint>):Void {
    for (compiled in byHash) compiled.close();
  }

  public static function disposeUnretained(oldByHash:Map<String, CompiledBlueprint>,
      retainedByHash:Map<String, CompiledBlueprint>):Void {
    for (hash => compiled in oldByHash) {
      if (retainedByHash.get(hash) != compiled) compiled.close();
    }
  }
}
