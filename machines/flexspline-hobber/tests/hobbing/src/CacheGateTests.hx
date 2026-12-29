import materia.cad.Shape;
import materia.cad.cache.DiskStore;
import materia.cad.cache.OpCache;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.machine.hobbing.Hob;
import materia.machine.hobbing.HobSolid;
import std.bytes.Bytes;
import std.text.StringBuilder;

/**
 * The standing gate for the kernel cache on a real machine component: a small hob (gashes cut and fused into a bored cylinder)
 * is built cold into a fresh store, then warm, then warm with verify on (every hit recomputed and compared).
 *
 * - Every boolean of the model is keyed: a result that loses its key (a new operation without one, a key that stops covering an
 *   input) shows as an unkeyed boolean and fails here.
 * - The warm run finds every operation in the store and does no work; the hit count may not fall below `BASELINE_HITS`, which
 *   catches a key that got worse without making anything impure.
 * - The verified run recomputes every hit and finds the same bytes: a result that depends on something its key does not cover
 *   throws there. Two controls prove the gate can fail: an operation made impure on purpose is caught by verify, and a boolean
 *   on an unkeyed shape is counted.
 *
 * When the model's operations change on purpose, run it and set `BASELINE_HITS` to the warm hit count it reports.
 */
class CacheGateTests {
  /** Keyed booleans a warm run of `model()` finds in the store. */
  static inline final BASELINE_HITS = 7;

  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function hex(bytes:Bytes):String {
    final digest = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...digest.length) out.append(std.text.Format.hex(digest.get(i), 2).toUpperCase());
    return out.toString();
  }

  static function model():Shape {
    final spec = GearSpec(1, 20, 8, Involute(20 * Math.PI / 180));
    final design = HobDesign(ConjugateRack.of(spec.profile()), 1, 32, 4, 0.12);
    final tool = Hob.fromDesign(design, spec, 4, 16, false, true);
    final hob = Hob(tool.values().copy().setNumber("keywayWidth", 5).setNumber("surfaceTolerance",
      0.2).setNumber("edgeTolerance", 0.02));
    final part = HobSolid.build(hob);
    final shape = part.shape;
    check(part.solidCount() == 1, "the model is one solid");
    return shape;
  }

  static function freshStore():DiskStore {
    var root = std.process.Environment.variable("TMPDIR");
    if (root == null || root == "") root = "/tmp";
    final store =
      DiskStore(root + "/materia-cache-gate-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000), 1e9);
    store.clear();
    return store;
  }

  static function impureOperationIsCaught():Void {
    var calls = 0;
    final input = Shape.box(2, 2, 2);
    function impure():Shape return OpCache.construct("gate-impure", "", [input], () -> {
      calls++;
      return Shape.box(1 + calls, 1, 1);
    });
    impure();
    var caught = false;
    DiskStore.forceVerify(true);
    try impure() catch (_:Exception) caught = true;
    DiskStore.forceVerify(null);
    check(caught, "verify throws for a keyed operation whose result depends on something its key does not cover");
  }

  static function unkeyedBooleanIsCounted():Void {
    OpCache.resetStats();
    final loose = Shape.box(2, 2, 2).unkeyed("gate-control");
    defer loose.close();
    loose.fuse(Shape.box(1, 1, 5));
    check(OpCache.snapshot().unkeyedCount == 1, "a boolean on an unkeyed shape is counted as unkeyed");
  }

  public static function main():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    try {
      OpCache.resetStats();
      var began = std.time.Clock.unixTime();
      final cold = model();
      final reference = hex(cold.toBytes());
      defer cold.close();
      final c = OpCache.snapshot();
      println('cache gate cold: ${c.misses} misses, ${c.hits} hits, ${c.unkeyedCount} unkeyed, ${c.historyKeyed}+${c.historyUnkeyed} history (${Math.round((std.time.Clock.unixTime() - began) * 1000)} ms)');
      check(c.misses > 0, "the cold run computes keyed booleans");
      check(c.historyUnkeyed == 0, 'every history-keeping boolean of the model is keyed (unkeyed: ${c.historyUnkeyed}; '
        + OpCache.report().join("; ") + ")");
      check(c.unkeyedCount == 0,
        'every boolean of the model is keyed (unkeyed: ${c.unkeyedCount}; ' + OpCache.report().join("; ") + ")");

      OpCache.resetStats();
      began = std.time.Clock.unixTime();
      final warm = model();
      defer warm.close();
      final w = OpCache.snapshot();
      println('cache gate warm: ${w.misses} misses, ${w.hits} hits (${Math.round((std.time.Clock.unixTime() - began) * 1000)} ms)');
      check(w.misses == 0, 'a warm run finds every operation in the store (${w.misses} misses)');
      check(w.hits >= c.misses, 'the warm run hits what the cold run stored (${w.hits} vs ${c.misses})');
      check(w.hits >= BASELINE_HITS, 'warm hits ${w.hits} are not below the baseline $BASELINE_HITS');
      check(hex(warm.toBytes()) == reference, "the warm result is the cold result");

      DiskStore.forceVerify(true);
      OpCache.resetStats();
      began = std.time.Clock.unixTime();
      final verified = model();
      defer verified.close();
      final v = OpCache.snapshot();
      DiskStore.forceVerify(null);
      println('cache gate verify: ${v.verified} verified (${Math.round((std.time.Clock.unixTime() - began) * 1000)} ms)');
      check(v.verified >= w.hits, 'verify recomputed every hit (${v.verified} of ${w.hits})');
      check(hex(verified.toBytes()) == reference, "the verified result is the cold result");

      impureOperationIsCaught();
      unkeyedBooleanIsCounted();
    } catch (error:Exception) {
      DiskStore.forceVerify(null);
      DiskStore.useProcess(null);
      store.clear();
      throw error;
    }
    DiskStore.useProcess(null);
    store.clear();
    println('Cache gate: $checks checks passed');
  }
}
