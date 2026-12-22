package machinekit.structural;

import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;

/** One block of a `BlockBracket`: its corners in the bracket's own frame, millimetres. */
typedef BracketBlock = {min:Array<Float>, max:Array<Float>};

/**
 * A small bracket made of rectangular blocks square to its own frame, welded or machined into one part: what holds a
 * switch or a sensor off the member it is bolted to. Its blocks are given in its own frame.
 */
class BlockBracket extends MachineComponent {
  final label:String;
  static final recipe = new machinekit.cache.Once<machinekit.component.ComponentType>();
  public final blocks:Array<BracketBlock>;

  public function new(name:String, blocks:Array<BracketBlock>, material:String = "aluminium 6061") {
    if (blocks == null || blocks.length == 0) throw 'Bracket "$name" needs a block';
    for (block in blocks) {
      if (block.min == null || block.max == null
        || block.min.length != 3 || block.max.length != 3) throw "Bracket needs three dimensional corners";
      for (i in 0...3) if (!Math.isFinite(block.min[i] + block.max[i])
        || !(block.max[i] - block.min[i] > 0)) throw 'Bracket "$name" has an empty or nonfinite block';
    }
    super(numberFor(name, blocks), name, material, true);
    this.label = name;
    this.blocks = [for (block in blocks) {
      min: block.min.copy(), max: block.max.copy()
    }];
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    this.blocks.sort((a, b) -> std.Comparison.compare(blockKey(a), blockKey(b)));
    // Preserve the space inside an L-shaped support in simulation and planning.
    addFacet(CollisionHullFacet.fromBoxes([for (block in this.blocks)[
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
    machinekit.component.ComponentNumberKey.encode(block.min[axis]) + ":"
    + machinekit.component.ComponentNumberKey.encode(block.max[axis])].join(",");

  static function numberFor(name:String, blocks:Array<BracketBlock>):String {
    var keys = [for (block in blocks) blockKey(block)];
    std.Comparison.sort(keys);
    return machinekit.component.PartNumbers.geometry("BRACKET", name, keys.join(";"));
  }

  static function readBlocks(text:String):Array<BracketBlock> {
    var parsed:Dynamic = cadkit.parametric.DocumentCodec.parseJson(text);
    if (!(parsed is Array)) throw "Expected bracket blocks array";
    var raw:Array<Dynamic> = cast parsed;
    return [for (item in raw) {
      if (!(item.min is Array) || !(item.max is Array)) throw "Bracket block requires min and max arrays";
      var low:Array<Dynamic> = cast item.min, high:Array<Dynamic> = cast item.max;
      {
        min:[for (v in low) Float.parse('$v'.trim()).unwrapOr(Float.NaN)],
          max:[for (v in high) Float.parse('$v'.trim()).unwrapOr(Float.NaN)]
      };
    }];
  }

  public static function recipeType():machinekit.component.ComponentType {
    return recipe.get(() -> new machinekit.component.ComponentType("machinekit.structural.block-bracket",
      [
        machinekit.component.ComponentRecipeSupport.text("label", "bracket"),
        machinekit.component.ComponentRecipeSupport.text("blocks", '[{"min":[0,0,0],"max":[10,10,10]}]')
      ],
      v -> new BlockBracket(v.token("label"), readBlocks(v.token("blocks"))),
      true).numbered(v -> numberFor(v.token("label"), readBlocks(v.token("blocks"))))
      .procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<machinekit.component.ComponentType> return recipeType();
  override public function values():machinekit.component.ComponentValues return new machinekit.component
    .ComponentValues().setToken("label",
    label).setToken("blocks",
    materia.project.CanonicalJson.write(blocks)).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var parts:Array<cadkit.parametric.Feature> = [for (k => block in blocks) b.label(b.boxBetween(block.min[0],
      block.max[0], block.min[1], block.max[1], block.min[2], block.max[2]),
      'Block ${k + 1}')];
    return parts.length == 1 ? parts[0] : b.label(b.unionAll(parts), "Bracket");
  }
}
