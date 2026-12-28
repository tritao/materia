package machinekit.assembly;

import cadkit.modeling.Part;
import cadkit.parametric.HoleSpec;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import std.collections.ReadonlyArray;

/**
 * Pure, immutable per-instance hole machining overlay (`instancePath -> ReadonlyArray<HoleSpec>`).
 *
 * Decouples derived fastener machining from mutating `MachineComponent` instances in place:
 * callers derive a `MachiningOverlay` via `JointFasteners.deriveOverlay` and realize machined
 * solids on demand via `component.geometryWithOverlay(overlay.cutsFor(id))` (or `overlay.realize(...)`).
 */
class MachiningOverlay {
  @:processWide("immutable empty sentinel array, never mutated")
  static final EMPTY_CUTS:ReadonlyArray<HoleSpec> = [];
  @:processWide("immutable empty overlay sentinel, never mutated")
  static final EMPTY_OVERLAY = MachiningOverlay();

  final byInstance:Map<String, ReadonlyArray<HoleSpec>>;

  /** Constructs an immutable overlay, defensively copying every input cut array. */
  public function new(?entries:Map<String, ReadonlyArray<HoleSpec>>) {
    byInstance = Map();
    if (entries != null) {
      for (instancePath => cuts in entries) {
        if (cuts.length == 0) continue;
        byInstance.set(instancePath, [for (cut in cuts) cut]);
      }
    }
  }

  /** Returns the shared empty overlay. */
  public static function empty():MachiningOverlay return EMPTY_OVERLAY;

  /** Builds an immutable overlay from a mutable map of per-instance cuts, copying all arrays. */
  public static function fromMap(cutsByInstance:Map<String, Array<HoleSpec>>):MachiningOverlay {
    final entries = Map<String, ReadonlyArray<HoleSpec>>();
    for (instancePath => cuts in cutsByInstance) {
      if (cuts.length == 0) continue;
      entries.set(instancePath, [for (cut in cuts) cut]);
    }
    return MachiningOverlay(entries);
  }

  /** Derived cuts for `instancePath`, or an empty array when none apply. */
  public function cutsFor(instancePath:String):ReadonlyArray<HoleSpec> {
    final cuts = byInstance.get(instancePath);
    return cuts ?? EMPTY_CUTS;
  }

  /** Whether `instancePath` has at least one derived hole cut in this overlay. */
  public function hasCuts(instancePath:String):Bool return byInstance.exists(instancePath);

  /** Deterministically sorted instance paths that have derived cuts in this overlay. */
  public function instancePaths():ReadonlyArray<String> {
    final paths = [for (path in byInstance.keys()) path];
    std.Comparison.sort(paths);
    return paths;
  }

  /** True when this overlay contains no cuts for any instance. */
  public function isEmpty():Bool {
    for (_ in byInstance.keys()) return false;
    return true;
  }

  /** Total number of `HoleSpec` cuts across all instances in this overlay. */
  public function totalCutCount():Int {
    var total = 0;
    for (cuts in byInstance) total += cuts.length;
    return total;
  }

  /** Returns a new overlay with `cuts` set for `instancePath`, leaving `this` unchanged. */
  public function withCuts(instancePath:String, cuts:ReadonlyArray<HoleSpec>):MachiningOverlay {
    final next = Map<String, ReadonlyArray<HoleSpec>>();
    for (path => existing in byInstance) next.set(path, existing);
    if (cuts.length == 0) next.remove(instancePath) else next.set(instancePath, [for (cut in cuts) cut]);
    return MachiningOverlay(next);
  }

  /** Returns a new overlay concatenating cuts from `this` followed by `other`, leaving both unchanged. */
  public function mergedWith(other:MachiningOverlay):MachiningOverlay {
    if (other.isEmpty()) return this;
    if (isEmpty()) return other;
    final next = Map<String, ReadonlyArray<HoleSpec>>();
    for (path => existing in byInstance) next.set(path, existing);
    for (path => extra in other.byInstance) {
      final prior = next.get(path);
      if (prior == null) next.set(path, extra) else {
        final combined:Array<HoleSpec> = [for (cut in prior) cut];
        for (cut in extra) combined.push(cut);
        next.set(path, combined);
      }
    }
    return MachiningOverlay(next);
  }

  /** Purely realizes `component`'s solid with this overlay's cuts for `instancePath`, without mutating `component`. */
  public function realize(instancePath:String, component:MachineComponent,
      detail:ComponentDetail = Preview):Part return component.geometryWithOverlay(cutsFor(instancePath), detail);
}
