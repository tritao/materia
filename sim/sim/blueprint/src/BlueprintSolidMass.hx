package materia.sim.blueprint;

import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.spatial.Vec3;

/**
 * Exact volume, centre of gravity and inertia of compiled solids, measured once per blueprint content hash. Holds
 * plain numbers only, so moving a joint or re-posing a part never asks OCCT again.
 */
class BlueprintSolidMass {
  var byHash:Map<String, Null<BodyMassProps>> = Map();
  /** How many solids have been measured, for tests of the cache. */
  public private(set) var measurements:Int = 0;

  public function new() {}

  @:borrowed static function lookup(compiledOf:(String) -> Null<CompiledBlueprint>,
      id:String):Null<CompiledBlueprint> return compiledOf(id);

  /**
   * Solids of `assembly` by body path, as `AssemblyMassEvaluator` and `AssemblyArticulationCompiler` expect them.
   * Parts `compiledOf` has no solid for, or whose shape encloses no volume, are left out.
   */
  public function collect(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>):Map<String, BodyMassProps> {
    final out = Map<String, BodyMassProps>();
    final used = Map<String, Null<BodyMassProps>>();
    for (occ in assembly.resolved) {
      final compiled = lookup(compiledOf, occ.id);
      if (compiled != null) add(occ.id, compiled, out, used);
    }
    byHash = used;
    return out;
  }

  function add(path:String, compiled:CompiledBlueprint, out:Map<String, BodyMassProps>,
      used:Map<String, Null<BodyMassProps>>):Void {
    var hasChildren = false;
    for (id => child in compiled.children) {
      hasChildren = true;
      add('$path/$id', child, out, used);
    }
    if (hasChildren) return;
    final key = compiled.blueprintHash;
    if (!used.exists(key)) used.set(key, byHash.exists(key) ? byHash.get(key) : measure(compiled));
    final solid = used.get(key);
    if (solid != null) out.set(path, solid);
  }

  function measure(compiled:CompiledBlueprint):Null<BodyMassProps> {
    measurements++;
    try {
      final props = compiled.part.shape.massProperties();
      final c = props.centerOfMass;
      final t = props.inertia;
      for (v in [props.volume, c.x, c.y, c.z, t.xx, t.yy, t.zz, t.xy, t.xz, t.yz]) {
        if (!Math.isFinite(v)) return null;
      }
      if (props.volume <= 1e-6 || t.xx <= 0.0 || t.yy <= 0.0 || t.zz <= 0.0) return null;
      return BodyMassProps.solid(props.volume, Vec3(c.x, c.y, c.z),
        InertiaTensor6(t.xx, t.yy, t.zz, t.xy, t.xz, t.yz));
    } catch (_:Exception) {
      // An open shell has no volume to weigh; the caller estimates it instead.
      return null;
    }
  }
}
