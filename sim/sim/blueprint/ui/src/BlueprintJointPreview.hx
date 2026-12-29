package materia.sim.blueprint.ui;

import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.blueprint.ui.BlueprintKinematicController.KinematicJointState;

/**
 * Pure kinematic joint preview calculations and mate-override helpers for `BlueprintAssemblySession`.
 */
class BlueprintJointPreview {
  /** Build live inspector joint states from the authored assembly and current preview overrides. */
  public static function kinematicJoints(base:EvaluatedAssembly,
      overrides:Map<String, Float>):Array<KinematicJointState> {
    final out:Array<KinematicJointState> = [];
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final normKind = mate.kind.trim().toLowerCase();
      final unit = normKind == "prismatic" ? "mm" : "deg";
      final bounds = sliderBoundsFor(mate, normKind);
      final preview = overrides.get(key) ?? mate.value;
      final displayLabel = mate.label.trim() != "" ? mate.label.trim() : (mate.id ?? mate.to);
      out.push({
        key: key,
        id: mate.id,
        label: displayLabel,
        kind: normKind,
        axis: mate.axis,
        from: mate.from,
        to: mate.to,
        unit: unit,
        min: mate.min,
        max: mate.max,
        sliderMin: bounds.min,
        sliderMax: bounds.max,
        home: mate.home,
        value: mate.value,
        previewValue: preview,
        isPreviewDirty: Math.abs(preview - mate.value) > 1e-6
      });
    }
    return out;
  }

  /** True when any preview override differs from its authored `.assembly.hxon` mate coordinate. */
  public static function hasDirtyPreview(base:EvaluatedAssembly, overrides:Map<String, Float>):Bool {
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final preview = overrides.get(canonicalMateKey(mate));
      if (preview != null && Math.abs(preview - mate.value) > 1e-6) return true;
    }
    return false;
  }

  /** Compute updated override map and clamped coordinate for one kinematic joint scrub. */
  public static function withJointValue(base:EvaluatedAssembly, overrides:Map<String, Float>, jointKey:String,
      value:Float):Result<{
        clamped:Float,
        nextOverrides:Map<String, Float>
      }, String> {
    if (!Math.isFinite(value)) return Err('Joint value for "$jointKey" must be a finite number');
    final mate = findKinematicMate(base, jointKey);
    if (mate == null) return Err('Unknown kinematic joint "$jointKey"');
    final key = canonicalMateKey(mate);
    final clamped = clampJointValue(mate, value);
    final nextOverrides = copyFloatMap(overrides);
    if (Math.abs(clamped - mate.value) <= 1e-9) nextOverrides.remove(key)
    else nextOverrides.set(key, clamped);
    return Ok({clamped: clamped, nextOverrides: nextOverrides});
  }

  /** Compute the override map resetting all kinematic joints to their authored `home` coordinates. */
  public static function resetAllOverrides(base:EvaluatedAssembly):{
    hasKinematic:Bool,
    nextOverrides:Map<String, Float>
  } {
    final nextOverrides = Map<String, Float>();
    var hasKin = false;
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      hasKin = true;
      final key = canonicalMateKey(mate);
      final clampedHome = clampJointValue(mate, mate.home);
      if (Math.abs(clampedHome - mate.value) > 1e-9) nextOverrides.set(key, clampedHome);
    }
    return {hasKinematic: hasKin, nextOverrides: nextOverrides};
  }

  /** Collect overrides that differ from the authored assembly for persistence via `setMateValues`. */
  public static function dirtyValuesForCommit(base:EvaluatedAssembly, overrides:Map<String, Float>):{
    count:Int,
    values:Map<String, Float>
  } {
    final toPersist = Map<String, Float>();
    var count = 0;
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final preview = overrides.get(key);
      if (preview != null && Math.abs(preview - mate.value) > 1e-6) {
        toPersist.set(key, preview);
        count++;
      }
    }
    return {count: count, values: toPersist};
  }

  /** Retain and re-clamp overrides still present in `nextAuthored`. */
  public static function pruneOverrides(nextAuthored:EvaluatedAssembly, overrides:Map<String, Float>):{
    count:Int,
    pruned:Map<String, Float>
  } {
    final pruned = Map<String, Float>();
    var count = 0;
    for (mate in nextAuthored.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final held = overrides.get(key);
      if (held != null) {
        final clamped = clampJointValue(mate, held);
        if (Math.abs(clamped - mate.value) > 1e-9) {
          pruned.set(key, clamped);
          count++;
        }
      }
    }
    return {count: count, pruned: pruned};
  }

  public static function canonicalMateKey(mate:AssemblyMate):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    final toOcc = splitPortRef(mate.to)?.occId;
    if (toOcc != null && toOcc != "") return toOcc;
    return mate.label.trim();
  }

  public static function findKinematicMate(base:EvaluatedAssembly, jointKey:String):Null<AssemblyMate> {
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      if (mate.id != null && mate.id == jointKey) return mate;
      final toOcc = splitPortRef(mate.to)?.occId;
      if (toOcc != null && toOcc == jointKey) return mate;
      if (mate.label.trim() != "" && mate.label == jointKey) return mate;
    }
    return null;
  }

  public static function clampJointValue(mate:AssemblyMate, value:Float):Float {
    var out = value;
    if (mate.min != null && Math.isFinite(mate.min) && out < mate.min) out = mate.min;
    if (mate.max != null && Math.isFinite(mate.max) && out > mate.max) out = mate.max;
    return out;
  }

  public static function sliderBoundsFor(mate:AssemblyMate, normKind:String):{min:Float, max:Float} {
    final defaultLo = normKind == "prismatic" ? -250.0 : -180.0;
    final defaultHi = normKind == "prismatic" ? 250.0 : 180.0;
    var lo = (mate.min != null && Math.isFinite(mate.min)) ? mate.min : defaultLo;
    var hi = (mate.max != null && Math.isFinite(mate.max)) ? mate.max : defaultHi;
    if (hi <= lo) {
      lo = Math.min(lo, mate.value) - (normKind == "prismatic" ? 100.0 : 90.0);
      hi = Math.max(hi, mate.value) + (normKind == "prismatic" ? 100.0 : 90.0);
    }
    return {min: lo, max: hi};
  }

  public static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
  }

  public static function copyFloatMap(sourceMap:Map<String, Float>):Map<String, Float> {
    final out = Map<String, Float>();
    for (k => v in sourceMap) out.set(k, v);
    return out;
  }
}
