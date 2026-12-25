package machinekit.authoring;

import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Value;

/**
 * A `linearPattern` or `circularPattern` of one linked part. `count` includes the unchanged seed, so copies
 * occupy slots 1 to count - 1 and are identified as `<block>/<slot>`. Suppressing a slot renumbers nothing.
 */
class OccurrencePattern {
  public static inline final LINEAR = "linearPattern";
  public static inline final CIRCULAR = "circularPattern";
  public static inline final MAX_COUNT = 100;

  public final id:String;
  public final seed:String;
  /** World steps pre-multiply the seed pose. Seed steps are constant local offsets. */
  public final space:String;
  /** Active copy slots in ascending order. */
  public final slots:Array<Int>;
  // The pattern transform for slot n in its declared space.
  final step:(Int) -> AssemblyFrame;

  function new(id:String, seed:String, space:String, slots:Array<Int>, step:(Int) -> AssemblyFrame) {
    this.id = id;
    this.seed = seed;
    this.space = space;
    this.slots = slots;
    this.step = step;
  }

  public static function isPattern(kind:String):Bool return kind == LINEAR || kind == CIRCULAR;

  /** The generated occurrence ID of one slot. */
  public function path(slot:Int):String return id + "/" + slot;

  /** Where slot `slot` stands for a seed standing at `from`. */
  public function pose(slot:Int, from:AssemblyFrame):AssemblyFrame return space == "seed"
    ? AssemblyFrames.compose(from, step(slot)) : AssemblyFrames.compose(step(slot), from);

  internal static function schemaRules():Array<String> return [
    'block "linearPattern" {
      labels = 1
      field "seed" { type = "String" }
      field "space" { type = "String" default = "world" }
      field "count" { type = "Int" }
      field "dx" { type = "quantity:length" default = 0mm }
      field "dy" { type = "quantity:length" default = 0mm }
      field "dz" { type = "quantity:length" default = 0mm }
      field "suppress" { type = "List<Int>" required = false }
    }',
    'block "circularPattern" {
      labels = 1
      field "seed" { type = "String" }
      field "space" { type = "String" default = "world" }
      field "count" { type = "Int" }
      field "angle" { type = "quantity:angle" }
      field "axis" { type = "String" default = "z" }
      field "centerX" { type = "quantity:length" default = 0mm }
      field "centerY" { type = "quantity:length" default = 0mm }
      field "centerZ" { type = "quantity:length" default = 0mm }
      field "suppress" { type = "List<Int>" required = false }
    }'
  ];

  /** `value` resolves a field of `block` after schema validation. */
  internal static function read(block:Block, value:(String) -> Value):OccurrencePattern {
    final id = block.id ?? throw new Exception("Missing pattern ID");
    function reject(message:String):RecipeFailure return new RecipeFailure("assembly.pattern", id,
      'Pattern #$id: $message');
    function number(key:String):Float return switch value(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: throw reject(key + " must be finite");
    };
    function text(key:String):String return switch value(key) {
      case Text(found): found;
      default: throw reject("expected text for " + key);
    };
    final space = text("space");
    if (space != "world" && space != "seed") throw reject('space must be "world" or "seed"');
    final count = number("count");
    if (count < 1 || count > MAX_COUNT) throw reject('count must be from 1 to $MAX_COUNT, including the seed');
    final suppressed = new Map<Int, Bool>();
    if (block.field("suppress") != null) switch value("suppress") {
      case List(items):
        for (item in items) switch item {
          case Number(n, _):
            final slot = n.toInt();
            if (slot < 1 || slot >= count) throw reject('no slot $slot to suppress; copies are 1 to ${count - 1}');
            if (suppressed.exists(slot)) throw reject('slot $slot is suppressed twice');
            suppressed.set(slot, true);
          default: throw reject("suppress takes slot numbers");
        }
      default: throw reject("suppress takes a list of slot numbers");
    }
    final slots = [for (slot in 1...count.toInt()) if (!suppressed.exists(slot)) slot];
    final step = if (block.kind == LINEAR) {
      final x = number("dx"), y = number("dy"), z = number("dz");
      if (count > 1 && Math.abs(x) + Math.abs(y) + Math.abs(z) < 1e-9)
        throw reject("set a nonzero step with dx, dy or dz");
      (slot:Int) -> AssemblyFrames.translation(x * slot, y * slot, z * slot);
    } else {
      final axis = switch text("axis") {
        case "x": new AssemblyVector(1, 0, 0);
        case "y": new AssemblyVector(0, 1, 0);
        case "z": new AssemblyVector(0, 0, 1);
        default: throw reject('axis must be "x", "y" or "z"');
      };
      final angle = number("angle");
      for (slot in 1...count.toInt()) if (Math.abs(angle * slot - 360 * Math.round(angle * slot / 360)) < 1e-6)
        throw reject('slot $slot would land on the seed. Use a smaller angle or count.');
      final x = number("centerX"), y = number("centerY"), z = number("centerZ");
      (slot:Int) -> AssemblyFrames.compose(AssemblyFrames.translation(x, y, z),
        AssemblyFrames.compose(AssemblyFrames.axisMotion("revolute", axis, angle * slot * Math.PI / 180),
        AssemblyFrames.translation(-x, -y, -z)));
    };
    return new OccurrencePattern(id, text("seed"), space, slots, step);
  }

  /** Move each copy from the seed's solved placement, so a mated seed carries its pattern. */
  internal static function place(cad:Document, patterns:Array<OccurrencePattern>):Void {
    if (patterns.length == 0) return;
    final instances = new Map<String, InstanceElement>();
    for (element in cad.allElements()) if (element.kind == "instance") {
      final key = element.property(RecipeDocument.occurrenceProperty);
      if (key != null) instances.set(cast(key.value, String), cast(element, InstanceElement));
    }
    function instance(id:String):InstanceElement return instances.get(id)
      ?? throw new Exception("Missing pattern occurrence #" + id);
    for (pattern in patterns) {
      final from = PlacementFrames.toAssemblyFrame(instance(pattern.seed).localPlacement);
      for (slot in pattern.slots) instance(pattern.path(slot))
        .setPlacement(PlacementFrames.fromAssemblyFrame(pattern.pose(slot, from)));
    }
  }
}
