package machinekit.motion;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * The guide trough a cable chain's runs lie in: a steel channel `length` long along local +X from its origin, its floor
 * on local z = 0, its walls high enough for the upper run, open on top. Its `base` connector is under its start.
 */
class CableChainTrough extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final chain:CableChain;
  public static inline final SHEET:Float = 2;
  /** Room either side of the links, millimetres. */
  public static inline final CLEARANCE:Float = 3;

  public function new(public final length:Float, ?chain:CableChain) {
    if (!(length > 0) || !Math.isFinite(length)) throw "A cable chain trough needs a positive length";
    this.chain = chain ?? CableChain.sized();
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
    return recipe.get(() -> ComponentType("machinekit.motion.cable-chain-trough", [
      ComponentRecipeSupport.length("length", 1000),
      ComponentRecipeSupport.length("innerWidth", 25),
      ComponentRecipeSupport.length("innerHeight", 15),
      ComponentRecipeSupport.length("bendRadius", 75)
    ], v -> CableChainTrough(v.number("length"),
      CableChain.sized(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius"))))
      .numbered(v -> numberFor(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius"),
      v.number("length")))
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["length", "innerWidth", "innerHeight", "bendRadius"], [], []));
  }

  override public function componentType():Null<ComponentType>
    return isExactly(CableChainTrough) ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues()
    .setNumber("length", length)
    .setNumber("innerWidth", chain.innerWidth())
    .setNumber("innerHeight", chain.innerHeight())
    .setNumber("bendRadius", chain.bendRadius())
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final inside = insideWidth() / 2;
    final outside = inside + SHEET;
    final height = wallHeight();
    final channel = b.label(b.boxBetween(0, length, -outside, outside, 0, height), "Channel");
    if (detail == Envelope) return channel;
    return b.label(b.cutAll(channel, [b.boxBetween(-1, length + 1, -inside, inside, SHEET, height + SHEET)],
      ["Inside"]),
      "Trough");
  }
}
