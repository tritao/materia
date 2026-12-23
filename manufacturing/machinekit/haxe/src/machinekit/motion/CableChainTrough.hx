package machinekit.motion;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/**
 * The guide trough a cable chain's runs lie in: a steel channel `length` long along local +X from its origin, its floor
 * on local z = 0, its walls high enough for the upper run, open on top. Its `base` connector is under its start.
 */
class CableChainTrough extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final chain:CableChain;
  public final length:Float;
  public static inline var SHEET:Float = 2;
  /** Room either side of the links, millimetres. */
  public static inline var CLEARANCE:Float = 3;

  public function new(length:Float, ?chain:CableChain) {
    if (!(length > 0) || !Math.isFinite(length)) throw "A cable chain trough needs a positive length";
    this.chain = chain == null ? CableChain.sized() : chain;
    this.length = length;
    super(numberFor(this.chain.innerWidth(), this.chain.innerHeight(), this.chain.bendRadius(), length),
      'Cable chain trough, ${Dimension.format(length)} mm', "painted steel");
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  static function numberFor(innerWidth:Float, innerHeight:Float, bendRadius:Float, length:Float):String
    return 'CHAIN-${Dimension.format(innerWidth)}x${Dimension.format(innerHeight)}-R${Dimension.format(bendRadius)}-TROUGH-${Dimension.format(length)}';

  public function insideWidth():Float return chain.outerWidth() + 2 * CLEARANCE;
  public function wallHeight():Float return SHEET + chain.foldHeight() + CLEARANCE;

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.cable-chain-trough", [
      ComponentRecipeSupport.length("length", 1000),
      ComponentRecipeSupport.length("innerWidth", 25),
      ComponentRecipeSupport.length("innerHeight", 15),
      ComponentRecipeSupport.length("bendRadius", 75)
    ], v -> new CableChainTrough(v.number("length"),
      CableChain.sized(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius"))))
      .numbered(v -> numberFor(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius"),
      v.number("length")))
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["length", "innerWidth", "innerHeight", "bendRadius"], [], []));
  }

  override public function componentType():Null<ComponentType>
    return (cast CableChainTrough:Class<CableChainTrough>).isExactInstance(this) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues()
    .setNumber("length", length)
    .setNumber("innerWidth", chain.innerWidth())
    .setNumber("innerHeight", chain.innerHeight())
    .setNumber("bendRadius", chain.bendRadius())
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var inside = insideWidth(), outside = inside + 2 * SHEET, height = wallHeight();
    var channel = Solids.named(Part.box(length, outside, height, Min, Center, Min), "channel");
    if (detail == Envelope) return channel;
    return Solids.cut(channel, [
      Solids.named(Part.box(length + 2, inside, height, Min, Center, Min).translated(new Vector(-1, 0, SHEET)),
        "inside")
    ]);
  }
}
