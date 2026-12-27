package machinekit.authoring;

import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyDefinition.AssemblyVector;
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

  /** A tilted line also depends on the independent coordinate of both occurrences. */
  internal static function ordered(mates:Array<AxisDriver>, ?travel:Map<String, String>):Array<AxisDriver> {
    final drivers = new Map<String, AxisDriver>();
    final waiting = new Map<String, Array<String>>();
    final children = new Map<String, Array<String>>();
    for (mate in mates) {
      final key = mate.child + "." + mate.axis;
      final other = drivers.get(key);
      if (other != null) {
        throw new RecipeFailure("directed.driver", mate.id,
          '#$key is already driven by mate #${other.id}. Release it first.');
      }
      drivers.set(key, mate);
    }
    final queue:Array<String> = [];
    for (mate in mates) {
      final key = mate.child + "." + mate.axis;
      final inputs = [mate.parent + "." + mate.axis];
      final pivot = travel?.get(key);
      if (pivot != null) {
        inputs.push(mate.child + "." + pivot);
        inputs.push(mate.parent + "." + pivot);
      }
      final dependencies = inputs.filter(input -> drivers.exists(input));
      waiting.set(key, dependencies);
      if (dependencies.length == 0) queue.push(key);
      for (input in dependencies) {
        var list = children.get(input);
        if (list == null) {
          list = [];
          children.set(input, list);
        }
        list.push(key);
      }
    }
    function driver(key:String):AxisDriver return drivers.get(key) ?? throw new Exception("Missing driver " + key);
    function inputsFor(key:String):Array<String> return waiting.get(key)
      ?? throw new Exception("Missing inputs " + key);
    var index = 0;
    while (index < queue.length) {
      final next = queue[index++];
      final dependents = children.get(next);
      if (dependents != null) {
        for (key in dependents) {
          final remaining = inputsFor(key);
          remaining.remove(next);
          if (remaining.length == 0) queue.push(key);
        }
      }
    }
    if (queue.length != mates.length) {
      var cursor = [for (key => deps in waiting) if (deps.length > 0) key][0];
      final path:Array<String> = [];
      while (!path.contains(cursor)) {
        path.push(cursor);
        cursor = inputsFor(cursor)[0];
      }
      final mate = driver(cursor);
      final loop = [for (key in path.slice(path.indexOf(cursor))) driver(key).id];
      loop.push(mate.id);
      throw new RecipeFailure("directed.cycle", mate.id,
        "Cycle on " + mate.axis.toUpperCase() + " through #" + loop.join(" → #"));
    }
    return [for (key in queue) driver(key)];
  }

  internal static function solve(cad:Document, mates:Array<AxisDriver>, cylinders:Array<CoaxialMate>,
      joints:Array<PrismaticJoint>, turns:Array<RevoluteJoint>):Void {
    if (mates.length == 0) return;
    final instances = new Map<String, InstanceElement>();
    for (element in cad.allElements()) {
      if (element is InstanceElement) {
        final key = element.property(RecipeDocument.occurrenceProperty);
        if (key != null) instances.set(key.value.asString(), element);
      }
    }
    function instance(id:String):InstanceElement return instances.get(id)
      ?? throw new Exception("Missing mate occurrence #" + id);
    // Establish orientations upstream first, before measuring any face supports.
    final travel = new Map<String, String>();
    final pending = [for (mate in cylinders) mate.child => mate];
    for (mate in cylinders) {
      final chain:Array<CoaxialMate> = [];
      var next = pending.get(mate.child);
      while (next != null) {
        if (chain.contains(next)) throw new RecipeFailure("directed.cycle", next.id, "Cycle in cylinder orientations");
        chain.push(next);
        next = pending.get(next.parent);
      }
      chain.reverse();
      for (link in chain) {
        final target = link.orient(instance(link.parent), instance(link.child));
        pending.remove(link.child);
        for (i => value in [target.x, target.y, target.z]) {
          final axis = ["x", "y", "z"][i];
          if (axis != link.axis && Math.abs(value) > 1e-12) travel.set(link.child + "." + axis, link.axis);
        }
      }
    }
    // Slide before translating: the drivers then keep the part, and anything it measures, on its line.
    for (joint in joints) {
      final child = instance(joint.mate.child);
      final step = joint.mate.travelDirection(instance(joint.mate.parent).shape()).scale(joint.position);
      child.setPlacement(PlacementFrames.fromAssemblyFrame(AssemblyFrames.translation(step.x, step.y,
        step.z)).compose(child.localPlacement));
    }
    // Turn before translating too. A revolute mate drives all three coordinates, so the drivers put
    // the turned part back on the line and at its offset, wherever this rotation left it.
    for (joint in turns) {
      final child = instance(joint.mate.child);
      final direction = joint.mate.travelDirection(instance(joint.mate.parent).shape());
      final turn = AssemblyFrames.axisMotion("revolute", new AssemblyVector(direction.x, direction.y, direction.z),
        (joint.angle % 360) * Math.PI / 180);
      child.setPlacement(PlacementFrames.fromAssemblyFrame(turn).compose(child.localPlacement));
    }
    final translations = cylinders.length == 0 ? mates : ordered(mates, travel);
    for (mate in translations) {
      final parent = instance(mate.parent);
      final child = instance(mate.child);
      final axis = ["x", "y", "z"].indexOf(mate.axis);
      final delta = mate.translation(parent.shape(), child.shape(), axis);
      final move = AssemblyFrames.translation(axis == 0 ? delta : 0, axis == 1 ? delta : 0, axis == 2 ? delta : 0);
      child.setPlacement(PlacementFrames.fromAssemblyFrame(move).compose(child.localPlacement));
    }
  }
}
