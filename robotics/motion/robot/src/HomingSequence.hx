package materia.motion.robot;

/** Machine-authored dependency graph. The shared endpoint executes one ready coordinate at a time. */
class HomingSequence {
  public static function order(axes:Array<HomingAxis>):Array<HomingAxis> {
    final coordinates = Map<String, HomingAxis>();
    for (axis in axes) {
      if (axis == null) throw "Homing cannot contain a null axis";
      final joint = axis.switches[0].joint;
      if (coordinates.exists(joint)) throw "A homing coordinate belongs to multiple axes";
      coordinates.set(joint, axis);
      final expected = axis.switches[0].homeAfter.copy();
      std.Comparison.sort(expected);
      for (contact in axis.switches) {
        final dependencies = contact.homeAfter.copy();
        std.Comparison.sort(dependencies);
        if (dependencies.join("\n")
          != expected.join("\n")) {
          throw "Home switches on one coordinate must agree on dependencies";
        }
      }
    }
    final visiting = Map<String, Bool>();
    final visited = Map<String, Bool>();
    final result:Array<HomingAxis> = [];
    function visit(id:String):Void {
      if (!coordinates.exists(id)) throw 'Home dependency "$id" has no homing axis';
      if (visiting.exists(id)) throw "Homing dependencies contain a cycle";
      if (visited.exists(id)) return;
      visiting.set(id, true);
      final axis = coordinates.get(id);
      final dependencies = axis.switches[0].homeAfter.copy();
      std.Comparison.sort(dependencies);
      for (dependency in dependencies) visit(dependency);
      visiting.remove(id);
      visited.set(id, true);
      result.push(axis);
    }
    final names = [for (id in coordinates.keys()) id];
    std.Comparison.sort(names);
    for (id in names) visit(id);
    return result;
  }
}
