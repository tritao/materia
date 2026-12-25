package machinekit.authoring;

import componentkit.ComponentContract;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.hxon.AssemblyContract;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;

/** One linked part leaf. `id` is its slash-separated path under the authored block that placed it. */
typedef LinkedLeaf = {
  var id:String;
  var label:String;
  var key:String;
  var text:String;
  var pose:AssemblyFrame;
}

private typedef NestedMember = {
  var id:String;
  var label:String;
  var container:Bool;
  var suppressed:Bool;
  var target:String;
  var pose:AssemblyFrame;
}

/**
 * Expands `linkedAssembly` blocks into linked part leaves. A nested document may hold only `linkedPart`,
 * `linkedAssembly` and `placement` blocks, so composing placements is its whole evaluation. Any failure throws
 * before the caller publishes anything.
 */
class NestedAssembly {
  public static inline final KIND = "linkedAssembly";
  /** Occurrence path segments, including the authored block of the active document. */
  public static inline final MAX_DEPTH = 16;
  /** Nested containers and leaves of one assembly, so that branching links cannot run away. */
  public static inline final MAX_OCCURRENCES = 1000;

  final source:RecipeDocument;
  final documents = new Map<String, Array<NestedMember>>();
  var count = 0;

  public function new(source:RecipeDocument) this.source = source;

  /** Append the leaves of the authored block `id`, which links document `target` and is placed at `pose`. */
  public function expand(id:String, label:String, target:String, pose:AssemblyFrame, into:Array<LinkedLeaf>):Void
    visit(id, label, target, pose, [], into);

  static function fail(path:String, message:String):RecipeFailure
    return new RecipeFailure("assembly.nesting", path, 'Nested assembly #$path: $message');

  function visit(path:String, label:String, target:String, pose:AssemblyFrame, chain:Array<String>,
      into:Array<LinkedLeaf>):Void {
    if (chain.contains(target))
      throw fail(path, "cycle through documents #" + chain.concat([target]).join(" → #"));
    if (chain.length + 1 >= MAX_DEPTH) throw fail(path, 'nesting is deeper than $MAX_DEPTH levels');
    final next = chain.concat([target]);
    for (member in members(path, target)) {
      final child = path + "/" + member.id;
      if (++count > MAX_OCCURRENCES) throw fail(child, 'expansion exceeds $MAX_OCCURRENCES occurrences');
      final name = label + " / " + member.label;
      final world = AssemblyFrames.compose(pose, member.pose);
      if (member.container) visit(child, name, member.target, world, next, into);
      else {
        final text = source.binding.partSources.get(member.target)
          ?? throw fail(child, "unknown project part #" + member.target);
        // A suppressed link is still checked, so restoring the part cannot uncover a broken reference.
        if (!member.suppressed) into.push({
          id: child,
          label: name,
          key: member.target,
          text: text,
          pose: world
        });
      }
    }
  }

  function members(path:String, id:String):Array<NestedMember> {
    final known = documents.get(id);
    if (known != null) return known;
    final text = source.binding.partSources.get(id) ?? throw fail(path, "unknown project document #" + id);
    final doc = switch Document.parse(text) {
      case Ok(value): value;
      case Err(problem): throw fail(path, 'document #$id: ' + problem.describe(text));
    };
    switch AssemblyContract.resolve(doc) {
      case Ok(Recipe) if (doc.roots[0].kind == "assembly"):
      case Ok(_): throw fail(path, 'document #$id is not a linked recipe assembly');
      case Err(reason): throw fail(path, 'document #$id: $reason');
    }
    final blocks = doc.roots[0].children;
    for (block in blocks) if (block.kind != "linkedPart" && block.kind != KIND && block.kind != "placement")
      throw fail(path, 'document #$id has an unsupported "${block.kind}" block. '
      + "Nested assemblies support linked parts, linked assemblies and placements only");
    final schema = switch RecipeContract.compileAssembly([], null, []) {
      case Ok(value): value.schema;
      case Err(reason): throw fail(path, reason);
    };
    final model = switch schema.validate(doc, RecipeDocument.units(), ComponentContract.path) {
      case Ok(value): value;
      case Err(reason): throw fail(path, 'document #$id: $reason');
    };
    function text(block:Block, key:String):String
      return switch model.resolve(ComponentContract.path(block) + "." + key).unwrap() {
        case Text(value): value;
        default: throw fail(path, 'document #$id: expected text for $key');
      };
    final occurrences = blocks.filter(block -> block.kind != "placement");
    if (occurrences.length == 0) throw fail(path, 'document #$id has no linked parts or assemblies');
    final ids = [for (block in occurrences) block.id
      ?? throw fail(path, 'document #$id: missing persistent ID for ${block.kind}')];
    final poses = new Map<String, AssemblyFrame>();
    final links:Array<RigidPlacement> = [];
    for (block in blocks) if (block.kind == "placement") {
      final member = text(block, "member");
      if (!ids.contains(member)) throw fail(path, 'document #$id: placement of unknown member #$member');
      if (poses.exists(member)) throw fail(path, 'document #$id: duplicate placement for #$member');
      final pose = placement(model, block);
      poses.set(member, pose);
      if (block.field("parent") != null)
        links.push(new RigidPlacement(block.id ?? throw new Exception("Missing placement ID"), text(block, "parent"),
          member, pose));
    }
    for (link in RigidPlacement.ordered(doc, model, links))
      poses.set(link.child, AssemblyFrames.compose(poses.get(link.parent) ?? AssemblyFrames.identity(), link.local));
    final result:Array<NestedMember> = [for (i => block in occurrences) {
      id: ids[i],
      label: block.labels[0],
      container: block.kind == KIND,
      suppressed: LinkedPartSuppression.read(model, block),
      target: text(block, "document"),
      pose: poses.get(ids[i]) ?? AssemblyFrames.identity()
    }];
    documents.set(id, result);
    return result;
  }

  /** The frame of one `placement` block: translation, then yaw, pitch and roll. */
  internal static function placement(model:Evaluator, block:Block):AssemblyFrame {
    function number(key:String):Float return switch model.resolve(ComponentContract.path(block) + "." + key).unwrap() {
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
}
