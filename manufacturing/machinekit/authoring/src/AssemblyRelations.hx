package machinekit.authoring;

import machinekit.authoring.AssemblyView.AssemblyViewOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import std.collections.ReadonlyArray;

/** A motion qualifies its concentric mate. It does not create another dependency. */
struct RelationJoint {
  public final id:String;
  public final type:AssemblyJointType;
}

enum RelationKind {
  Fixed;
  Face(axis:String);
  Concentric(axes:ReadonlyArray<String>, joint:Null<RelationJoint>);
  Pattern;
}

/** One authored rule in an accepted recipe. Paths and rule IDs belong to this revision only. */
struct AssemblyRelation {
  public final id:String;
  public final kind:RelationKind;
  public final parent:String;
  /** Active pattern copies in slot order, or the one driven occurrence of a mate. */
  public final children:ReadonlyArray<String>;
}

/** Direct dependencies of an evaluated assembly. Sorted for display, independent of solver order. */
class AssemblyRelations {
  public final all:ReadonlyArray<AssemblyRelation>;
  final incoming:Map<String, Array<AssemblyRelation>> = [];
  final outgoing:Map<String, Array<AssemblyRelation>> = [];

  internal function new(assembly:RecipeAssembly, entries:Array<AssemblyViewOccurrence>) {
    final rules:Array<AssemblyRelation> = [];
    final joints = new Map<String, RelationJoint>();
    for (joint in assembly.prismatic) joints.set(joint.mate.id,
      new RelationJoint(joint.id, AssemblyJointType.Prismatic));
    for (joint in assembly.revolute) joints.set(joint.mate.id, new RelationJoint(joint.id, AssemblyJointType.Revolute));
    for (entry in entries) {
      incoming.set(entry.path, []);
      outgoing.set(entry.path, []);
      for (driver in entry.directed) {
        final kind = driver.orientation ? Concentric(driver.axes, joints.get(driver.relation)) : Face(driver.axes[0]);
        rules.push(new AssemblyRelation(driver.relation, kind, driver.parent, [entry.path]));
      }
    }
    for (mate in assembly.fixed) rules.push(new AssemblyRelation(mate.id, Fixed, mate.parent, [mate.child]));
    for (pattern in assembly.patterns) rules.push(new AssemblyRelation(pattern.id, Pattern, pattern.seed,
      [for (slot in pattern.slots) pattern.path(slot)]));
    rules.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    all = rules;
    for (rule in rules) {
      lookup(outgoing, rule.parent).push(rule);
      for (child in rule.children) lookup(incoming, child).push(rule);
    }
  }

  static function lookup(index:Map<String, Array<AssemblyRelation>>, path:String):Array<AssemblyRelation>
    return index.get(path) ?? throw new Exception("Unknown occurrence path " + path);

  public function dependsOn(path:String):ReadonlyArray<AssemblyRelation> return lookup(incoming, path);

  public function usedBy(path:String):ReadonlyArray<AssemblyRelation> return lookup(outgoing, path);

  /** Conservative reach across all axes. Opposing drivers on distinct axes may form a loop here. */
  public function downstream(path:String):Array<String> {
    final visited = [path => true];
    final pending = [path];
    final result:Array<String> = [];
    var i = 0;
    while (i < pending.length) {
      for (rule in usedBy(pending[i++])) for (child in rule.children) if (!visited.exists(child)) {
        visited.set(child, true);
        pending.push(child);
        result.push(child);
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a, b));
    return result;
  }
}
