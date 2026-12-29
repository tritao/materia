package materia.machine.component;

import materia.machine.component.ComponentDetail;
import materia.project.JsonText;
import std.thread.Once;

/** One block of a `BlockBracket`: its corners in the bracket's own frame, millimetres. */
typedef BracketBlock = {min:Array<Float>, max:Array<Float>};

/**
 * A small bracket made of rectangular blocks square to its own frame, welded or machined into one part: what holds a
 * switch or a sensor off the member it is bolted to. Its blocks are given in its own frame.
 */
class BlockBracket extends MachineComponent {
  final label:String;
  static final recipe = Once<materia.machine.component.ComponentType>();
  public final blocks:Array<BracketBlock>;

  public function new(name:String, blocks:Array<BracketBlock>, material:String = "aluminium 6061") {
    if (blocks == null || blocks.length == 0) throw 'Bracket "$name" needs a block';
    for (block in blocks) {
      if (block.min == null || block.max == null
        || block.min.length != 3 || block.max.length != 3) {
        throw "Bracket needs three dimensional corners";
      }
      for (i in 0...3) {
        if (!Math.isFinite(block.min[i] + block.max[i])
          || !(block.max[i] - block.min[i] > 0)) {
          throw 'Bracket "$name" has an empty or nonfinite block';
        }
      }
    }
    super(numberFor(name, blocks), name, material, true);
    this.label = name;
    this.blocks = [for (block in blocks) {
      min: block.min.copy(), max: block.max.copy()
    }];
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    this.blocks.sort((a, b) -> std.Comparison.compare(blockKey(a), blockKey(b)));
    // Preserve the space inside an L-shaped support in simulation and planning.
    addFacet(CollisionHullFacet.fromBoxes([for (block in this.blocks) [
      block.min[0],
      block.min[1],
      block.min[2],
      block.max[0],
      block.max[1],
      block.max[2]
    ]]));
  }

  /** Identity uses exact block inputs; block declaration order does not change the part. */
  static function blockKey(block:BracketBlock):String return [for (axis in 0...3)
    materia.machine.component.ComponentNumberKey.encode(block.min[axis]) + ":"
    + materia.machine.component.ComponentNumberKey.encode(block.max[axis])].join(",");

  static function numberFor(name:String, blocks:Array<BracketBlock>):String {
    final keys = [for (block in blocks) blockKey(block)];
    std.Comparison.sort(keys);
    return materia.machine.component.PartNumbers.geometry("BRACKET", name, keys.join(";"));
  }

  static function readBlocks(text:String):Array<BracketBlock> {
    final raw = JsonText.parse(text, "bracket blocks").asList();
    if (raw == null) throw "Expected bracket blocks array";
    return [for (entry in raw) {
      final item = entry.asObject();
      final low = item?.array("min");
      final high = item?.array("max");
      if (low == null || high == null) throw "Bracket block requires min and max arrays";
      {
        min: [for (v in low) v.asNumber() ?? Float.NaN],
        max: [for (v in high) v.asNumber() ?? Float.NaN]
      };
    }];
  }

  public static function recipeType():materia.machine.component.ComponentType {
    return recipe.get(() -> materia.machine.component.ComponentType("machinekit.structural.block-bracket",
      [
        materia.machine.component.ComponentRecipeSupport.text("label", "bracket"),
        materia.machine.component.ComponentRecipeSupport.text("blocks", '[{"min":[0,0,0],"max":[10,10,10]}]')
      ],
      v -> BlockBracket(v.token("label"), readBlocks(v.token("blocks"))),
      true).numbered(v -> numberFor(v.token("label"), readBlocks(v.token("blocks"))))
      .procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<materia.machine.component.ComponentType> return recipeType();
  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setToken("label",
    label).setToken("blocks",
    materia.project.CanonicalJson.write(blocks)).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final parts:Array<materia.cad.parametric.Feature> = [for (k => block in blocks) b.label(b.boxBetween(block.min[0],
      block.max[0], block.min[1], block.max[1], block.min[2], block.max[2]),
      'Block ${k + 1}')];
    return parts.length == 1 ? parts[0] : b.label(b.unionAll(parts), "Bracket");
  }
}
