package machinekit.authoring;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.document.Document;
import std.expression.Evaluator;

/** A constant child frame measured from a linked parent. Also used for seed-space pattern slots. */
internal class RigidPlacement {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final local:AssemblyFrame;

  public function new(id:String, parent:String, child:String, local:AssemblyFrame) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.local = local;
  }

  /** Resolve direct links in parent-first order, independent of source order. */
  public static function ordered(doc:Document, model:Evaluator, links:Array<RigidPlacement>):Array<RigidPlacement> {
    final pending = [for (link in links) link.child => link];
    final result:Array<RigidPlacement> = [];
    for (link in links) {
      final chain:Array<RigidPlacement> = [];
      final seen = new Map<String, Bool>();
      var next = pending.get(link.child);
      while (next != null) {
        if (seen.exists(next.child)) throw new RecipeFailure("directed.cycle", next.id,
          'Placement cycle through #${next.child}');
        for (id in [next.parent, next.child]) {
          final part = doc.byId(id);
          if (part == null || part.kind != "linkedPart" || LinkedPartSuppression.read(model, part))
            throw new RecipeFailure("assembly.placement", next.id, 'Placement requires active linked part #$id');
        }
        seen.set(next.child, true);
        chain.push(next);
        next = pending.get(next.parent);
      }
      chain.reverse();
      for (item in chain) {
        pending.remove(item.child);
        result.push(item);
      }
    }
    return result;
  }
}
