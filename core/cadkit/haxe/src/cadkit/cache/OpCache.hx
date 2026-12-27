package cadkit.cache;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.Shape.ShapeBytesError;
import cadkit.ShapeKey;
import std.bytes.Bytes;
/**
 * The persistent cache of boolean operations (`Shape.fuse`, `cut`, `common`) under construction keys (`ShapeKey`): the result of
 * a boolean is a function of the keys of its two inputs, the operation, the native build and this module's code, so it is kept
 * on disk and read back instead of computed. Nothing about the Haxe code that built the inputs matters: the same sequence of
 * operations gives the same keys, whatever source produced it.
 *
 * A keyed boolean always returns the CANONICAL form of its result (`Shape.canonical`, the form `toBytes` writes), on a miss as
 * on a hit and with the persistent tier off: a restored shape differs from a freshly built one in last-bit details, so a result
 * must never depend on whether the cache was consulted. An unkeyed boolean (an input with no key) is computed and returned as
 * built, as it always was.
 *
 * Environment (see `DiskStore`): `MATERIA_CACHE=off` (no persistent tier), `MATERIA_CACHE_DIR`, `MATERIA_CACHE_MAX_MB`,
 * `MATERIA_CACHE_VERIFY=1` (a hit is recomputed and compared; a difference throws).
 */
class OpCache {
  /** No initialisers: this class is reached from other classes' static initialisation. */
  @:processWide("counts for diagnostics, locked inside; racing first calls may lose a few")
  static var counters:Null<Counters>;
  @:processWide("set once identity is, which every thread computes alike")
  static var identityResolved = false;
  @:processWide("the identity of the loaded code and native libraries, which cannot change")
  static var identity:Null<String>;

  static function stats():Counters {
    var known = counters;
    if (known == null) {
      known = new Counters();
      counters = known;
    }
    return known;
  }

  /** The text every stored operation is keyed under besides its construction key; null while no trustworthy identity exists. */
  static function tierIdentity():Null<String> {
    if (!identityResolved) {
      var native = NativeIdentity.get(), code = std.build.CodeIdentity.ofModule("cadkit.Shape");
      // The flag goes last: another thread that sees it set must also see the identity.
      identity = native == null || code == null ? null : "code:" + code + "|" + native;
      identityResolved = true;
    }
    return identity;
  }

  /** `compute()` for the boolean `op` of `a` and `b`; see the class comment. Takes no ownership of the inputs. */
  public static function boolean(op:String, a:Shape, b:Shape, compute:() -> Shape):Shape return construct(op,
    "",
    [a, b],
    compute);

  /*
   * `compute()` for the construction `op` (with parameter text `params`) of `inputs`: a boolean, or another pure native
   * constructor whose result is a function of its inputs' keys (a loft). The result is the canonical form, kept on disk under
   * the construction key; see the class comment. Takes no ownership of the inputs. The op name must be one that names only this
   * result form (a history-keeping variant of the same operation uses another name).
   */
  /** The failure `Shape.toBytes` reports for a shape that does not settle, and the coverage gap named after it. */
  static final noCanonicalForm = "did not reach a canonical form";
  static final markerText = "cadkit-op: no canonical form";

  /** For tests: makes every canonicalization fail as a shape that never settles does. */
  @:processWide("a test hook, one flag")
  public static var simulateNoCanonicalForm = false;

  static function isMarker(bytes:Bytes):Bool {
    final marker = markerText.utf8Bytes();
    if (bytes.length != marker.length) return false;
    for (index in 0...bytes.length) {
      if (bytes.get(index) != marker.get(index)) return false;
    }
    return true;
  }

  public static function construct(op:String, params:String, inputs:Array<Shape>, compute:() -> Shape):Shape {
    var key = ShapeKey.op(op, params, inputs);
    var counts = stats();
    var size = 0;
    for (input in inputs) size += faces(input);
    if (key == null) {
      var gap = ShapeKey.gapOf(op, inputs);
      var began = std.time.Clock.unixTime();
      var result = compute();
      counts.unkeyed(gap, std.time.Clock.unixTime() - began, size);
      result.key = null;
      result.gap = gap;
      return result;
    }
    var store = DiskStore.process(), tier = tierIdentity(), diskKey:Null<String> = null, stored:Null<Bytes> = null;
    if (store != null && tier != null) {
      diskKey = "cadkit-op/1\n" + tier + "\n" + key;
      stored = store.read(diskKey);
      if (stored != null && isMarker(stored)) {
        // This result has no canonical form (see below): it is built every time, as the history-keeping operation would.
        var began = std.time.Clock.unixTime();
        var result = compute();
        counts.unkeyed(noCanonicalForm, std.time.Clock.unixTime() - began, size);
        result.key = null;
        result.gap = noCanonicalForm;
        return result;
      }
      if (stored != null && !DiskStore.verifying()) {
        switch Shape.tryFromBytes(stored) {
          case Ok(restored):
            counts.hit(size);
            restored.key = key;
            restored.gap = null;
            return restored;
          case Err(_):
            stored = null;
        }
      }
    }
    var began = std.time.Clock.unixTime();
    var built = compute();
    var bytesOutcome = simulateNoCanonicalForm
      ? std.Result.Err(ShapeBytesError.NoCanonicalForm(noCanonicalForm))
      : built.tryToBytes();
    var bytes:Bytes;
    switch bytesOutcome {
      case Ok(value):
        bytes = value;
      case Err(NoCanonicalForm(_)):
        // Some results (an imported supplier solid cut by a slab, say) never settle into a byte-stable form. They cannot be
        // kept or restored exactly, so they are not cached: the built shape is returned unkeyed, which is what the
        // history-keeping boolean gave. A marker spares later runs the 32 write-and-read passes that found it out.
        counts.unkeyed(noCanonicalForm, std.time.Clock.unixTime() - began, size);
        if (diskKey != null && store != null && stored == null) store.write(diskKey, Bytes.ofString(markerText));
        built.key = null;
        built.gap = noCanonicalForm;
        return built;
      case Err(other):
        built.close();
        throw new Exception(Shape.formatBytesError(other));
    }
    var canonical = switch Shape.tryFromBytes(bytes) {
      case Ok(value):
        value;
      case Err(other):
        built.close();
        throw new Exception(Shape.formatBytesError(other));
    };
    built.close();
    counts.miss(std.time.Clock.unixTime() - began, size);
    if (diskKey != null && store != null) {
      if (stored != null) {
        if (!same(stored, bytes)) {
          canonical.close();
          throw 'persistent shape operation "$op" is stale: the stored result differs from a recomputation (a dependency is missing from its key)';
        }
        counts.verified();
      } else {
        store.write(diskKey, bytes);
      }
    }
    canonical.key = key;
    canonical.gap = null;
    return canonical;
  }

  @:processWide("the identities of loaded modules, which cannot change, under queryIdentitiesLock")
  static final queryIdentities:Map<String, Null<String>> = [];
  @:processWide("guards queryIdentities")
  static final queryIdentitiesLock = new std.thread.Mutex();

  /** The text a stored query is keyed under besides its shape key: the code of the module that computes it and the native build. */
  static function queryIdentity(module:String):Null<String> {
    queryIdentitiesLock.acquire();
    defer queryIdentitiesLock.release();
    if (queryIdentities.exists(module)) return queryIdentities.get(module);
    var native = NativeIdentity.get(), code = std.build.CodeIdentity.ofModule(module);
    var result = native == null || code == null ? null : "code:" + code + "|" + native;
    queryIdentities.set(module, result);
    return result;
  }

  /** The store key of query `name` (implemented by `module`) of `shape` with `params`; null for an unkeyed shape or no trustworthy identity. For tests. */
  public static function queryKey(name:String, module:String, shape:Shape, params:String):Null<String> {
    var key = shape.key, tier = queryIdentity(module);
    return key == null || tier == null ? null : "cadkit-query/1\n" + name + "\n" + tier + "\n" + params + "\n" + key;
  }

  /**
   * A pure query of a keyed shape (mass properties, face descriptors): its answer is a function of the shape's construction
   * key, `params`, the native build and the code of `module`, so it is kept on disk and read back instead of computed. Only
   * queries that do not depend on what was done to the shape's topology before (meshing it, for one) may use this: a query
   * whose answer changes with that history (a tessellation, a bounding box) is not a function of the key.
   *
   * An unkeyed shape, `MATERIA_CACHE=off` or an unknown identity compute as always. `encode` and `decode` must round-trip
   * exactly. With `MATERIA_CACHE_VERIFY=1` a stored answer is recomputed and compared; a difference throws.
   */
  public static function query<T>(name:String,
      module:String,
      shape:Shape,
      params:String,
      compute:() -> T,
      encode:(T) -> Bytes,
      decode:(Bytes) -> T):T {
    var store = DiskStore.process();
    var diskKey = store == null ? null : queryKey(name, module, shape, params);
    if (store == null || diskKey == null) return compute();
    var counts = stats();
    var stored = store.read(diskKey);
    if (stored != null && !DiskStore.verifying()) {
      var decoded:Null<{value:T}> = null;
      try decoded = {value: decode(stored)} catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('OpCache: discarding unreadable cached query "$name": ${error.message}\n');
      }
      if (decoded != null) {
        counts.queryHit(name);
        return decoded.value;
      }
      stored = null;
    }
    var began = std.time.Clock.unixTime();
    var value = compute();
    var seconds = std.time.Clock.unixTime() - began;
    var bytes = encode(value);
    if (stored != null) {
      if (!same(stored,
        bytes)) {
        throw 'persistent shape query "$name" is stale: the stored answer differs from a recomputation (a dependency is missing from its key)';
      }
      counts.queryVerified(name);
    } else {
      store.write(diskKey, bytes);
    }
    counts.queryMiss(name, seconds);
    return value;
  }

  /** Runs a history-keeping boolean (its result is built, uncached) and counts its time; `unkeyed` says whether an input had no key. */
  public static function historyOperation(op:String, gap:Null<String>, run:() -> Operation):Operation {
    var began = std.time.Clock.unixTime();
    var result = run();
    stats().history(op, gap, std.time.Clock.unixTime() - began);
    return result;
  }

  static function faces(shape:Shape):Int return shape.subshapeCount(CadKit.ShapeKind.Face);

  static function same(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) {
      if (a.get(index) != b.get(index)) return false;
    }
    return true;
  }

  /** For tests: zero the counters. */
  public static function resetStats():Void counters = null;

  /** A snapshot of the counters. */
  public static function snapshot():OpStats return stats().snapshot();

  /** One line per category: keyed hits and misses, unkeyed booleans by reason, history-keeping booleans. */
  public static function report():Array<String> {
    var s = stats().snapshot();
    var lines = [
      'keyed booleans: ${s.hits} hits, ${s.misses} misses (${Math.round(s.missSeconds * 1000)} ms computing and canonicalising), ${s.verified} verified',
      'unkeyed booleans: ${s.unkeyedCount} (${Math.round(s.unkeyedSeconds * 1000)} ms)',
      'history booleans: ${s.historyKeyed} keyed + ${s.historyUnkeyed} unkeyed (${Math.round(s.historySeconds * 1000)} ms, not cached: callers keep the operation history)'
    ];
    for (name => q in s.queries)
      lines.push('query $name: ${q.hits} hits, ${q.misses} misses (${Math.round(q.seconds * 1000)} ms computing), ${q.verified} verified');
    for (gap => entry in s.gaps)
      lines.push('  unkeyed because "$gap": ${entry.count} (${Math.round(entry.seconds * 1000)} ms)');
    for (gap => entry in s.historyGaps)
      lines.push('  history unkeyed because "$gap": ${entry.count} (${Math.round(entry.seconds * 1000)} ms)');
    for (bucket => entry in s.sizes)
      lines.push('  size ${bucket}: ${entry.count} keyed, ${Math.round(entry.seconds * 1000)} ms computing');
    return lines;
  }
}

struct OpGap {
  public final count:Int;
  public final seconds:Float;
}

typedef OpStats = {
  var hits:Int;
  var misses:Int;
  var verified:Int;
  var missSeconds:Float;
  var unkeyedCount:Int;
  var unkeyedSeconds:Float;
  var historyKeyed:Int;
  var historyUnkeyed:Int;
  var historySeconds:Float;
  var gaps:Map<String, OpGap>;
  var sizes:Map<String, OpGap>;
  var historyGaps:Map<String, OpGap>;
  var queries:Map<String, OpQuery>;
}

struct OpQuery {
  public final hits:Int;
  public final misses:Int;
  public final verified:Int;
  public final seconds:Float;
}

private class Counters {
  var hitCount = 0;
  var missCount = 0;
  var verifiedCount = 0;
  var missTime = 0.0;
  var unkeyedCount = 0;
  var unkeyedTime = 0.0;
  var historyKeyed = 0;
  var historyUnkeyed = 0;
  var historyTime = 0.0;
  final gaps:Map<String, OpGap> = [];
  final sizes:Map<String, OpGap> = [];
  final historyGaps:Map<String, OpGap> = [];
  final queries:Map<String, OpQuery> = [];
  final lock = new std.thread.Mutex();

  public function new() {}

  static function bucket(faces:Int):String return faces
    < 16 ? "<16 faces" : faces < 64 ? "16-63 faces" : faces < 256 ? "64-255 faces" : "256+ faces";

  public function hit(_faces:Int):Void {
    lock.acquire();
    hitCount++;
    lock.release();
  }

  public function miss(seconds:Float, faces:Int):Void {
    lock.acquire();
    missCount++;
    missTime += seconds;
    var entry = sizes.get(bucket(faces));
    sizes.set(bucket(faces), entry == null ? new OpGap(1, seconds)
      : entry with {count: entry.count + 1, seconds: entry.seconds + seconds});
    lock.release();
  }

  public function verified():Void {
    lock.acquire();
    verifiedCount++;
    lock.release();
  }

  public function unkeyed(gap:String, seconds:Float, _faces:Int):Void {
    lock.acquire();
    unkeyedCount++;
    unkeyedTime += seconds;
    var entry = gaps.get(gap);
    gaps.set(gap, entry == null ? new OpGap(1, seconds)
      : entry with {count: entry.count + 1, seconds: entry.seconds + seconds});
    lock.release();
  }

  public function history(_op:String, gap:Null<String>, seconds:Float):Void {
    lock.acquire();
    if (gap != null) {
      historyUnkeyed++;
      var entry = historyGaps.get(gap);
      historyGaps.set(gap, entry == null ? new OpGap(1, seconds)
        : entry with {count: entry.count + 1, seconds: entry.seconds + seconds});
    } else {
      historyKeyed++;
    }
    historyTime += seconds;
    lock.release();
  }

  function queryEntry(name:String):OpQuery {
    var entry = queries.get(name);
    return entry ?? new OpQuery(0, 0, 0, 0.0);
  }

  public function queryHit(name:String):Void {
    lock.acquire();
    var entry = queryEntry(name);
    queries.set(name, entry with {hits: entry.hits + 1});
    lock.release();
  }

  public function queryMiss(name:String, seconds:Float):Void {
    lock.acquire();
    var entry = queryEntry(name);
    queries.set(name, entry with {misses: entry.misses + 1, seconds: entry.seconds + seconds});
    lock.release();
  }

  public function queryVerified(name:String):Void {
    lock.acquire();
    var entry = queryEntry(name);
    queries.set(name, entry with {verified: entry.verified + 1});
    lock.release();
  }

  public function snapshot():OpStats {
    lock.acquire();
    var result:OpStats = {
      hits: hitCount,
      misses: missCount,
      verified: verifiedCount,
      missSeconds: missTime,
      unkeyedCount: unkeyedCount,
      unkeyedSeconds: unkeyedTime,
      historyKeyed: historyKeyed,
      historyUnkeyed: historyUnkeyed,
      historySeconds: historyTime,
      gaps: gaps.copy(),
      sizes: sizes.copy(),
      historyGaps: historyGaps.copy(),
      queries: queries.copy()
    };
    lock.release();
    return result;
  }
}
