package machinekit.authoring;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.document.Block;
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

  /**
   * Read the `placement` blocks of the document root: local poses by child, and parented links in parent-first order.
   * The caller checks each member and words the duplicate failure. Parent and local poses are not composed here.
   */
  public static function collect(doc:Document, model:Evaluator, text:(Block, String) -> String,
      member:(Block) -> String, duplicate:(Block, String) -> RecipeFailure):{
        poses:Map<String, AssemblyFrame>,
        links:Array<RigidPlacement>
      } {
    final poses = new Map<String, AssemblyFrame>();
    final links:Array<RigidPlacement> = [];
    for (block in doc.roots[0].children) {
      if (block.kind == "placement") {
        final child = member(block);
        if (poses.exists(child)) throw duplicate(block, child);
        final pose = placement(model, block);
        poses.set(child, pose);
        if (block.field("parent") != null) {
          links.push(new RigidPlacement(block.id ?? throw new Exception("Missing placement ID"), text(block, "parent"),
            child, pose));
        }
      }
    }
    return {poses: poses, links: ordered(doc, model, links)};
  }

  /** The frame of one `placement` block: translation, then yaw, pitch and roll. */
  static function placement(model:Evaluator, block:Block):AssemblyFrame {
    function number(key:String):Float return switch RecipeDocument.resolveField(model, block, key) {
      case Number(value, _): value;
      default: throw new Exception("Expected quantity for " + key);
    };
    final translation = AssemblyFrames.translation(number("x"), number("y"), number("z"));
    final rotation = AssemblyFrames.axisMotion("revolute", new materia.assembly.AssemblyDefinition.AssemblyVector(0,
      0, 1), number("yaw") * Math.PI / 180);
    final tilt = AssemblyFrames.compose(AssemblyFrames.turnY(number("pitch") * Math.PI / 180),
      AssemblyFrames.turnX(number("roll") * Math.PI / 180));
    return AssemblyFrames.compose(translation, AssemblyFrames.compose(rotation, tilt));
  }

  /** Resolve direct links in parent-first order, independent of source order. */
  static function ordered(doc:Document, model:Evaluator, links:Array<RigidPlacement>):Array<RigidPlacement> {
    final pending = [for (link in links) link.child => link];
    final result:Array<RigidPlacement> = [];
    for (link in links) {
      final chain:Array<RigidPlacement> = [];
      final seen = new Map<String, Bool>();
      var next = pending.get(link.child);
      while (next != null) {
        if (seen.exists(next.child)) {
          throw new RecipeFailure("directed.cycle", next.id,
            'Placement cycle through #${next.child}');
        }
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
