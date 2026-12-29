package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.cad.parametric.BlueprintCompiler.ResolvedPort;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintPose;
import materia.component.BlueprintHash;
import materia.component.ComponentRegistry;
import std.collections.ReadonlyArray;

/**
 * Read-only borrowed view of a cached `CompiledBlueprint` owned by `CompiledBlueprintCache`.
 *
 * Intentionally does not implement `std.Disposable` and exposes no `close()`/`dispose()` so
 * callers cannot prematurely free a cache-owned native OCCT handle. Call `cloneShape()`,
 * `clonePart()`, or `cloneCompiled()` when an independently owned OCCT handle is required.
 */
class CachedBlueprint {
  public final componentId:String;
  public final version:String;
  public final blueprintHash:String;
  public final ports:Map<String, ResolvedPort>;
  public final facets:ReadonlyArray<BlueprintFacet>;

  internal function new(final compiled:CompiledBlueprint) {
    this.componentId = compiled.componentId;
    this.version = compiled.version;
    this.blueprintHash = compiled.blueprintHash;
    this.ports = compiled.ports;
    this.facets = compiled.facets;
  }

  public function port(name:String):Null<ResolvedPort> return compiled.port(name);

  public function pose(name:String):Null<BlueprintPose> return compiled.pose(name);

  public function volume():Float return compiled.part.volume();

  public function bounds():CadKit.Bounds return compiled.part.shape.bounds();

  /** Whether the underlying cached native OCCT shape handle has been closed (e.g. after eviction/dispose). */
  public function isClosed():Bool return compiled.part.shape.isClosed();

  /** Return an independently owned OCCT `Shape` clone (`Shape.cloneShape`). Caller owns and must close it. */
  public function cloneShape():Shape return compiled.part.shape.cloneShape();

  /** Return an independently owned `Part` clone. Caller owns and must close it. */
  public function clonePart():Part return Part(compiled.part.shape.cloneShape());

  /** Return an independently owned `CompiledBlueprint` clone. Caller owns and must close it. */
  public function cloneCompiled():CompiledBlueprint return CompiledBlueprintCache.cloneCompiled(compiled);

  /** Borrow the cache-owned `CompiledBlueprint` without cloning. Caller must NOT close it. */
  @:borrowed
  public function borrowCompiled():CompiledBlueprint return compiled;
}

private class CacheEntry {
  public final view:CachedBlueprint;
  public var accessSeq:Int = 0;
  public var pinCount:Int = 0;

  public function new(public final hash:String, public final compiled:CompiledBlueprint,
      public var openingVerified:Bool = false, accessSeq:Int = 0) {
    this.view = CachedBlueprint(compiled);
    this.accessSeq = accessSeq;
  }
}

/**
 * Content-hash cache of compiled ADR-006 `CompiledBlueprint` OCCT solids, keyed by
 * `BlueprintHash.digest(blueprint)`.
 *
 * Ownership contract:
 * - Entries returned by `get`, `getOrCompile`, and `getOrCompileOpening` are read-only
 *   `CachedBlueprint` views borrowed from this cache (non-`Disposable`, cannot be closed by callers).
 * - Callers that need an independent, caller-owned OCCT handle must call `cloneShape`, `clonePart`,
 *   `compileOwned`, or `CachedBlueprint.cloneCompiled`.
 * - This cache owns every cached `CompiledBlueprint` and closes its native handles on `evict`,
 *   `retainHashes` / `retainHashList`, `clear`, and `close` / `dispose`.
 */
class CompiledBlueprintCache implements std.Disposable {
  var entries:Map<String, CacheEntry> = Map();
  var accessCounter:Int = 0;

  /** Maximum number of cached entries retained (`0` means unbounded). Pinned entries are never evicted. */
  public final maxEntries:Int;
  public private(set) var hits:Int = 0;
  public private(set) var misses:Int = 0;
  public private(set) var evictions:Int = 0;
  public private(set) var closed:Bool = false;

  public function new(maxEntries:Int = 0) {
    this.maxEntries = maxEntries < 0 ? 0 : maxEntries;
  }

  /** Number of live compiled blueprints currently retained in this cache. */
  public function size():Int {
    var count = 0;
    for (_ in entries.keys()) count++;
    return count;
  }

  /** Whether an entry for `hash` is currently cached. */
  public function contains(hash:String):Bool return !closed && entries.exists(hash);

  /** All content hashes currently retained in this cache. */
  public function hashes():Array<String> return [for (hash in entries.keys()) hash];

  /** Reset hit/miss/eviction counters without evicting cached solids. */
  public function resetStats():Void {
    hits = 0;
    misses = 0;
    evictions = 0;
  }

  /** Peek a borrowed `CachedBlueprint` by content hash without affecting hit/miss counters. */
  public function get(hash:String):Null<CachedBlueprint> {
    if (closed) return null;
    final entry = entries.get(hash);
    if (entry == null) return null;
    touch(entry);
    return entry.view;
  }

  /**
   * Return a borrowed `CachedBlueprint` for `blueprint`, compiling via `BlueprintCompiler`
   * on cache miss. Works for all ADR-006 blueprints (`WindowBlueprint`, `DoorBlueprint`,
   * `KitchenCabinetBlueprint`, MEP/sanitary fixtures, mechanical assemblies, and `SubAssembly`
   * blueprints when `registry` is supplied). `externalFeature` supplies the solids of feature kinds the compiler does
   * not know, and is not part of the key: use one provider per cache.
   */
  public function getOrCompile(blueprint:Blueprint, ?assetStore:AssetStore,
      ?registry:ComponentRegistry, maxDepth:Int = 16,
      ?externalFeature:ExternalFeatureProvider):Result<CachedBlueprint, String> {
    if (closed) return Err("CompiledBlueprintCache is closed");
    final hash = BlueprintHash.digest(blueprint);
    final existing = entries.get(hash);
    if (existing != null) {
      touch(existing);
      hits++;
      return Ok(existing.view);
    }
    misses++;
    final compiled = if (registry != null) {
      try BlueprintCompiler.compileWithRegistry(blueprint, registry, assetStore, maxDepth, this, externalFeature);
    } else {
      try BlueprintCompiler.compile(blueprint, assetStore, this, externalFeature);
    };
    final entry = CacheEntry(hash, compiled, false, ++accessCounter);
    entries.set(hash, entry);
    _ = evictOverflow();
    return Ok(entry.view);
  }

  /**
   * Return a borrowed `CachedBlueprint` for an architectural opening blueprint
   * (`archkit.window` or `archkit.door`), validating its `archkit.wall-opening` `"opening"` port
   * and positive solid volume once per unique blueprint hash.
   */
  public function getOrCompileOpening(blueprint:Blueprint):Result<CachedBlueprint, String> {
    if (closed) return Err("CompiledBlueprintCache is closed");
    final openingPort = blueprint.port("opening");
    if (openingPort == null || openingPort.kind != "archkit.wall-opening")
      return Err('Blueprint "${blueprint.componentId}" missing archkit.wall-opening port "opening"');
    final hash = BlueprintHash.digest(blueprint);
    final existing = entries.get(hash);
    if (existing != null) {
      if (!existing.openingVerified) {
        final vol = existing.compiled.part.volume();
        if (!Math.isFinite(vol) || vol <= 0.0)
          return Err('Compiled opening blueprint "${blueprint.componentId}" has non-positive solid volume');
        if (existing.compiled.port("opening") == null)
          return Err('Compiled opening blueprint "${blueprint.componentId}" did not resolve "opening" port');
        existing.openingVerified = true;
      }
      touch(existing);
      hits++;
      return Ok(existing.view);
    }
    misses++;
    final compiled = try BlueprintCompiler.compile(blueprint);
    final vol = compiled.part.volume();
    if (!Math.isFinite(vol) || vol <= 0.0) {
      compiled.close();
      return Err('Compiled opening blueprint "${blueprint.componentId}" has non-positive solid volume');
    }
    if (compiled.port("opening") == null) {
      compiled.close();
      return Err('Compiled opening blueprint "${blueprint.componentId}" did not resolve "opening" port');
    }
    final entry = CacheEntry(hash, compiled, true, ++accessCounter);
    entries.set(hash, entry);
    _ = evictOverflow();
    return Ok(entry.view);
  }

  /** Compile (or hit cache) and return an independently owned `Shape` clone (`Shape.cloneShape`). */
  public function cloneShape(blueprint:Blueprint, ?assetStore:AssetStore,
      ?registry:ComponentRegistry, maxDepth:Int = 16):Result<Shape, String> {
    final cached = try getOrCompile(blueprint, assetStore, registry, maxDepth);
    return Ok(cached.cloneShape());
  }

  /** Compile (or hit cache) and return an independently owned `Part` clone. */
  public function clonePart(blueprint:Blueprint, ?assetStore:AssetStore,
      ?registry:ComponentRegistry, maxDepth:Int = 16):Result<Part, String> {
    final cached = try getOrCompile(blueprint, assetStore, registry, maxDepth);
    return Ok(cached.clonePart());
  }

  /** Compile (or hit cache) and return an independently owned `CompiledBlueprint` clone. */
  public function compileOwned(blueprint:Blueprint, ?assetStore:AssetStore,
      ?registry:ComponentRegistry, maxDepth:Int = 16):Result<CompiledBlueprint, String> {
    final cached = try getOrCompile(blueprint, assetStore, registry, maxDepth);
    return Ok(cached.cloneCompiled());
  }

  /**
   * Create an independently owned `CompiledBlueprint` whose OCCT shapes are cloned via
   * `Shape.cloneShape()`. Closing the returned clone never closes `source`.
   */
  public static function cloneCompiled(source:CompiledBlueprint):CompiledBlueprint {
    if (source.part.shape.isClosed()) throw Exception("Cannot clone a closed CompiledBlueprint");
    final clonedPart = Part(source.part.shape.cloneShape());
    final clonedChildren = Map<String, CompiledBlueprint>();
    try {
      for (id => child in source.children) {
        clonedChildren.set(id, cloneCompiled(child));
      }
      final copiedPorts = Map<String, ResolvedPort>();
      for (name => port in source.ports) {
        copiedPorts.set(name, port);
      }
      return CompiledBlueprint({
        componentId: source.componentId,
        version: source.version,
        blueprintHash: source.blueprintHash,
        part: clonedPart,
        document: null,
        ports: copiedPorts,
        facets: source.facets,
        children: clonedChildren
      });
    } catch (error:Exception) {
      clonedPart.close();
      for (child in clonedChildren) child.close();
      throw error;
    }
  }

  /**
   * Store an already-compiled `CompiledBlueprint` under `hash`, transferring ownership to this cache.
   * When `replaceExisting` is true and an entry already exists for `hash`, the old entry is closed and
   * replaced; when false and an entry already exists, `compiled` is closed and the existing view is returned.
   */
  public function absorb(hash:String, compiled:CompiledBlueprint, replaceExisting:Bool = false):CachedBlueprint {
    if (closed) {
      compiled.close();
      throw Exception("CompiledBlueprintCache is closed");
    }
    final existing = entries.get(hash);
    if (existing != null) {
      if (!replaceExisting) {
        if (existing.compiled != compiled) compiled.close();
        touch(existing);
        hits++;
        return existing.view;
      }
      if (existing.compiled == compiled) {
        touch(existing);
        return existing.view;
      }
      existing.compiled.close();
      evictions++;
    }
    misses++;
    final entry = CacheEntry(hash, compiled, false, ++accessCounter);
    entries.set(hash, entry);
    _ = evictOverflow();
    return entry.view;
  }

  /** Record cache hits for previously peeked entries once an atomic transaction commits. */
  public function recordHits(count:Int):Void {
    if (count > 0) hits += count;
  }

  /** Pin a cached hash so bounded LRU eviction will not dispose its borrowed native handles while active. */
  public function pin(hash:String):Void {
    if (closed) return;
    final entry = entries.get(hash);
    if (entry != null) {
      entry.pinCount++;
      touch(entry);
    }
  }

  /** Unpin a previously pinned hash, triggering LRU trimming if the cache exceeds `maxEntries`. */
  public function unpin(hash:String):Void {
    if (closed) return;
    final entry = entries.get(hash);
    if (entry != null && entry.pinCount > 0) {
      entry.pinCount--;
      if (entry.pinCount == 0 && maxEntries > 0) _ = evictOverflow();
    }
  }

  function touch(entry:CacheEntry):Void {
    accessCounter++;
    entry.accessSeq = accessCounter;
  }

  function evictOverflow():Int {
    if (maxEntries <= 0) return 0;
    var removed = 0;
    while (size() > maxEntries) {
      var oldestHash:Null<String> = null;
      var oldestSeq = 0;
      for (hash => entry in entries) {
        if (entry.pinCount > 0) continue;
        if (oldestHash == null || entry.accessSeq < oldestSeq) {
          oldestHash = hash;
          oldestSeq = entry.accessSeq;
        }
      }
      if (oldestHash == null) break;
      if (!evict(oldestHash)) break;
      removed++;
    }
    return removed;
  }

  /** Evict and dispose a single cached blueprint by content hash. Returns true if an entry was evicted. */
  public function evict(hash:String):Bool {
    final entry = entries.get(hash);
    if (entry == null) return false;
    entries.remove(hash);
    entry.compiled.close();
    evictions++;
    return true;
  }

  /**
   * Dispose and remove every cached entry whose hash is NOT present in `retained` (mirroring
   * `BlueprintAssemblySession.disposeUnretained`). Returns the number of evicted entries.
   */
  public function retainHashes(retained:Map<String, Bool>):Int {
    final stale:Array<String> = [];
    for (hash in entries.keys()) {
      if (!retained.exists(hash)) stale.push(hash);
    }
    for (hash in stale) _ = evict(hash);
    return stale.length;
  }

  /** Dispose and remove every cached entry whose hash is NOT in `retained`. Returns evicted count. */
  public function retainHashList(retained:ReadonlyArray<String>):Int {
    final keep = Map<String, Bool>();
    for (hash in retained) keep.set(hash, true);
    return retainHashes(keep);
  }

  /** Dispose all cached entries while keeping the cache open for reuse. Returns evicted count. */
  public function clear():Int {
    final snapshot = entries;
    entries = Map();
    var count = 0;
    for (entry in snapshot) {
      entry.compiled.close();
      count++;
    }
    evictions += count;
    return count;
  }

  /** Idempotently dispose all retained native OCCT handles and close this cache. */
  public function close():Void {
    if (closed) return;
    closed = true;
    final snapshot = entries;
    entries = Map();
    for (entry in snapshot) entry.compiled.close();
  }

  public function dispose():Void close();
}
