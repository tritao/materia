package machinekit.authoring;

import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyFrames;

/** One world-space coordinate in the assembly dependency graph. */
internal class AxisDriver {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final axis:String;
  final translation:(Shape, Shape, Int) -> Float;

  public function new(id:String, parent:String, child:String, axis:String, translation:(Shape, Shape, Int) -> Float) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.axis = axis;
    this.translation = translation;
  }

  /** Only a dependency along the same axis changes a support coordinate. */
  internal static function ordered(mates:Array<AxisDriver>):Array<AxisDriver> {
    final drivers = new Map<String, AxisDriver>();
    final children = new Map<String, Array<AxisDriver>>();
    for (mate in mates) {
      final key = mate.child + "." + mate.axis;
      final other = drivers.get(key);
      if (other != null) throw new RecipeFailure("assembly.driver", mate.id,
        '#$key is already driven by mate #${other.id}. Release it first.');
      drivers.set(key, mate);
      final parent = mate.parent + "." + mate.axis;
      if (!children.exists(parent)) children.set(parent, []);
      children.get(parent).push(mate);
    }
    final queue = [for (mate in mates) if (!drivers.exists(mate.parent + "." + mate.axis)) mate];
    var index = 0;
    while (index < queue.length) {
      final next = queue[index++];
      final dependents = children.get(next.child + "." + next.axis);
      if (dependents != null) for (mate in dependents) queue.push(mate);
    }
    if (queue.length != mates.length) {
      // Walk upstream past any blocked descendants to report the actual loop.
      final unresolved = mates.find(mate -> !queue.contains(mate)) ?? throw new Exception("Missing unresolved mate");
      var cursor = unresolved;
      final path:Array<String> = [];
      while (!path.contains(cursor.id)) {
        path.push(cursor.id);
        cursor = drivers.get(cursor.parent + "." + cursor.axis) ?? throw new Exception("Missing cycle driver");
      }
      final loop = path.slice(path.indexOf(cursor.id));
      loop.push(cursor.id);
      throw new RecipeFailure("assembly.cycle", cursor.id,
        "Cycle on " + cursor.axis.toUpperCase() + " through #" + loop.join(" → #"));
    }
    return queue;
  }

  internal static function solve(cad:Document, mates:Array<AxisDriver>):Void {
    if (mates.length == 0) return;
    final instances = new Map<String, InstanceElement>();
    for (element in cad.allElements()) if (element.kind == "instance") {
      final key = element.property(RecipeDocument.occurrenceProperty);
      if (key != null) instances.set(cast(key.value, String), cast(element, InstanceElement));
    }
    for (mate in mates) {
      final parent = instances.get(mate.parent) ?? throw new Exception("Missing mate parent #" + mate.parent);
      final child = instances.get(mate.child) ?? throw new Exception("Missing mate child #" + mate.child);
      final axis = ["x", "y", "z"].indexOf(mate.axis);
      final delta = mate.translation(parent.shape(), child.shape(), axis);
      final move = AssemblyFrames.translation(axis == 0 ? delta : 0, axis == 1 ? delta : 0, axis == 2 ? delta : 0);
      child.setPlacement(PlacementFrames.fromAssemblyFrame(move).compose(child.localPlacement));
    }
  }
}
