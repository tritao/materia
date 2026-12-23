package machinekit.authoring;

import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyFrames;

/** An independent translation constraint. A parent's outward plane drives the opposite child plane. */
class FaceMate {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final axis:String;
  public final sign:Int;
  public final gap:Float;

  internal function new(id:String, parent:String, child:String, axis:String, sign:Int, gap:Float) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.axis = axis;
    this.sign = sign;
    this.gap = gap;
  }

  /** Only a dependency along the same axis changes a support coordinate. */
  internal static function ordered(mates:Array<FaceMate>):Array<FaceMate> {
    final drivers = new Map<String, FaceMate>();
    final children = new Map<String, Array<FaceMate>>();
    for (mate in mates) {
      final key = mate.child + "." + mate.axis;
      if (drivers.exists(key)) throw new RecipeFailure("assembly.driver", mate.id, "Multiple constraints on " + key);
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
    if (queue.length != mates.length) throw new RecipeFailure("assembly.cycle", "", "Cyclic face mates");
    return queue;
  }

  internal static function solve(cad:Document, mates:Array<FaceMate>):Void {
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
      final fixed = OuterFaces.support(parent.shape(), axis, mate.sign);
      final from = OuterFaces.support(child.shape(), axis, -mate.sign);
      if (fixed == null || from == null) throw new RecipeFailure("assembly.face", mate.id,
        "Missing opposing outer faces on " + mate.axis + " for #" + mate.parent + " and #" + mate.child);
      final delta = fixed - from + mate.sign * mate.gap;
      final move = AssemblyFrames.translation(axis == 0 ? delta : 0, axis == 1 ? delta : 0, axis == 2 ? delta : 0);
      child.setPlacement(PlacementFrames.fromAssemblyFrame(move).compose(child.localPlacement));
    }
  }
}
