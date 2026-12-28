package machinekit.foam;

import cadkit.modeling.Part;
import machinekit.catalog.Catalog;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import machinekit.component.Procurement.ProcurementCodec;
import materia.assembly.AssemblyFrames;

typedef WireSupplySpec = {
  var designation:String;
  /** Highest output voltage, V, and the current it is rated for, A. */
  var maxVolts:Float;
  var ratedCurrent:Float;
  /** Mains it runs from, V. */
  var mainsVolts:Float;
  var width:Float;
  var depth:Float;
  var height:Float;
}

/**
 * The hot wires' supply on a cheap EPS cutter: a mains transformer with an adjustable output, set open loop by the
 * controller (or a knob). Nothing measures the wires' current or temperature; a thermal cutout in the transformer is
 * its only protection. All wires hang on it in parallel through the comb bars.
 */
class WireSupply extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<WireSupplySpec>>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final spec:WireSupplySpec;

  public static function catalog():Catalog<WireSupplySpec> {
    return table.get(() -> Catalog("hot wire supply", s -> s.designation, [
      {
        designation: "WIRE-TRANSFORMER-70V-15A",
        maxVolts: 70.0,
        ratedCurrent: 15.0,
        mainsVolts: 230.0,
        width: 220.0,
        depth: 180.0,
        height: 200.0
      }
    ], _ -> ({
      source: "Assumed from EPS cutter listings (0-70 V adjustable transformer, R-E1330 about 800 W); not a vendor part",
      standard: null,
      standardEdition: null,
      dimensionKind: Unverified,
      conformance: GenericApproximation,
      verifiedFields: []
    })));
  }

  public function new(designation:String = "WIRE-TRANSFORMER-70V-15A") {
    final row = catalog().get(designation);
    super(designation,
      'Hot wire transformer, 0 to ${Math.round(row.maxVolts)} V, ${Math.round(row.ratedCurrent)} A', "painted steel");
    spec = row;
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({
      name: "mains",
      kind: ElectricalPower,
      role: Consumer,
      iface: Plug("single-phase-mains", 3),
      required: true
    });
    // The secondary's two terminals, one to each comb: the wires close the circuit between them.
    for (terminal in ["wireA", "wireB"]) {
      addPort({name: terminal, kind: ElectricalPower, role: Supply, iface: Unspecified, required: false});
      addConversion("mains", terminal);
    }
  }

  /**
   * The output voltage that drives `watts` into each of `wires` wires of `ohms` each, and the current that draws; the
   * supply refuses a setting beyond its voltage or its rated current.
   */
  public function setting(watts:Float, ohms:Float, wires:Int):{volts:Float, amps:Float} {
    if (!Math.isFinite(watts) || watts < 0 || !Math.isFinite(ohms) || ohms <= 0 || wires < 1)
      throw "A wire supply setting needs a non-negative power, a positive resistance and at least one wire";
    final volts = Math.sqrt(watts * ohms), amps = wires * volts / ohms;
    if (volts > spec.maxVolts) throw '${spec.designation} cannot reach $volts V';
    if (amps > spec.ratedCurrent) throw '${spec.designation} is rated for ${spec.ratedCurrent} A, not $amps A';
    return {volts: volts, amps: amps};
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.foam.wire-supply", [
      ComponentRecipeSupport.catalog("designation", catalog(), "WIRE-TRANSFORMER-70V-15A")
    ], v -> WireSupply(v.token("designation")))
      .numbered(v -> v.token("designation"))
      .procured(_ -> Buy(null, null, null))
      .requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          ProcurementCodec.requirement("maxVolts", "V", row.maxVolts),
          ProcurementCodec.requirement("ratedCurrent", "A", row.ratedCurrent),
          ProcurementCodec.requirement("mainsVolts", "V", null, null, row.mainsVolts)
        ];
      }));
  }

  override public function componentType():Null<ComponentType>
    return isExactly(WireSupply) ? recipeType() : null;

  override public function values():ComponentValues
    return ComponentValues().setToken("designation", designation).setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part
    return PartRecordings.evaluate(b -> b.label(b.block(spec.width, spec.depth, spec.height), "case"));
}
