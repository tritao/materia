package machinekit.power;

import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;

/** Optional outlet count, envelope dimensions and regenerative rating for a three-phase DC supply. */
typedef ThreePhaseDcSupplyOptions = {
  ?outlets:Int,
  ?width:Float,
  ?height:Float,
  ?depth:Float,
  ?regenerativePower:Float
}

/**
 * Assumed rail-mounted supply from three-phase mains to a regulated low-voltage DC bus (24 or 48 V) that has to take back what its
 * loads regenerate: a supply of this class alone cannot, so it carries a brake chopper and resistor, and `regenerativePower` is the
 * power that resistor takes continuously (`DriveSystem.checkElectricalSources` compares the servos' regeneration with it). Line voltage
 * is phase-to-phase RMS. The ratings are assumed; there is no product behind them yet.
 */
class ThreePhaseDcSupply extends PowerSupply {
  public function new(public final mains:AcMains,
      volts:Float,
      amps:Float,
      ?options:ThreePhaseDcSupplyOptions) {
    final outlets = options?.outlets ?? 1;
    final width = options?.width ?? 125.0;
    final height = options?.height ?? 125.0;
    final depth = options?.depth ?? 120.0;
    final regenerativePower = options?.regenerativePower ?? 0.0;
    if (mains == null || mains.system != ThreePhase) throw "This supply needs three-phase mains";
    super(DcVoltage(volts), DcCurrent(amps), outlets, width, height, depth, regenerativePower);
    addPort({name: "mains",
      kind: ElectricalPower, role: Consumer, iface: Plug("three-phase-mains", 4), required: true});
    for (index in 1...outlets + 1) addConversion("mains", 'power$index');
  }

  @:processWide("lazy thread-safe process-wide cache via Once")
  static final dcRecipe = machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return dcRecipe.get(() -> ComponentType("machinekit.power.three-phase-dc-supply",
      [
        ComponentRecipeSupport.scalar("lineVoltage", 400, 0.001),
        ComponentRecipeSupport.scalar("frequency", 50, 0.001),
        ComponentRecipeSupport.scalar("voltage", 48, 0.001),
        ComponentRecipeSupport.scalar("current", 20, 0.001),
        ComponentRecipeSupport.count("outlets", 1),
        ComponentRecipeSupport.length("width", 125),
        ComponentRecipeSupport.length("height", 125),
        ComponentRecipeSupport.length("depth", 120),
        ComponentRecipeSupport.scalar("regenerativePower", 300, 0)
      ],
      v -> ThreePhaseDcSupply(AcMains(ThreePhase, AcRmsVoltage(v.number("lineVoltage")),
      v.number("frequency")),
      v.number("voltage"),
      v.number("current"),
      {
        outlets: v.integer("outlets"),
        width: v.number("width"),
        height: v.number("height"),
        depth: v.number("depth"),
        regenerativePower: v.number("regenerativePower")
      }))
      .numbered(v -> 'DCSUP-ASSUMED-${Dimension.format(v.number("lineVoltage"))}VAC-${Dimension.format(v.number("voltage"))}VDC-'
      + '${Dimension.format(v.number("current"))}A-${v.integer("outlets")}O-${Dimension.format(v.number("regenerativePower"))}W')
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final req = machinekit.component.Procurement.ProcurementCodec.requirement;
        return [
          req("lineVoltage", "V", null, null, v.number("lineVoltage")),
          req("frequency", "Hz", null, null, v.number("frequency")),
          req("voltage", "V", null, null, v.number("voltage")),
          req("current", "A", v.number("current")),
          req("outlets", "count", v.integer("outlets")),
          req("regenerativePower", "W", v.number("regenerativePower"))
        ];
      }));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setNumber("lineVoltage",
    mains.rmsVoltage.volts()).setNumber("frequency", mains.frequencyHz).setNumber("voltage",
    voltage.volts()).setNumber("current", current.amps())
    .setInteger("outlets", outlets).setNumber("width", width).setNumber("height", height).setNumber("depth", depth)
    .setNumber("regenerativePower", regenerativePower).setToken("material", materialSpec());
}
