package machinekit.foam;

import machinekit.catalog.Catalog;
import machinekit.component.BomItem;
import machinekit.component.BomRevision;
import machinekit.component.ComponentNumberKey;
import machinekit.component.Dimension;
import machinekit.component.Procurement.ProcurementCodec;

typedef HotWireSpec = {
  var designation:String;
  var alloy:String;
  /** Diameter, millimetres. */
  var diameter:Float;
  /** Electrical resistivity at room temperature, ohm metres. */
  var resistivity:Float;
  /** Relative change of resistance per kelvin, between room and cutting temperature. */
  var resistanceCoefficient:Float;
  /** Density, kg/m³, and specific heat, J/(kg·K). */
  var density:Float;
  var specificHeat:Float;
  /** Linear thermal expansion, 1/K. */
  var expansion:Float;
  /** Tensile strength, MPa (annealed wire). */
  var tensileStrength:Float;
  /** Highest temperature the alloy is used at in air, °C. */
  var maxTemperature:Float;
}

/**
 * A resistance wire cut to the length between a foam cutter's wire guides. It is not a rigid member of the machine:
 * the wire runs straight between the two guides wherever the axes put them, and its tension spring takes up the change
 * in length, so the machine carries it as a BOM line (`bomItem`) with its mass on the comb that anchors it, and the
 * wire's line comes from the guides' poses.
 */
class HotWire {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<HotWireSpec>>();
  public final spec:HotWireSpec;
  /** Length between the guides with the axes at zero, millimetres. */
  public final length:Float;

  /** NiCr 80/20 resistance wire. The physical values are typical handbook figures for the alloy, not a vendor's sheet. */
  public static function catalog():Catalog<HotWireSpec> {
    return table.get(() -> Catalog("hot wire", s -> s.designation, [
      for (diameter in [0.3, 0.4, 0.5, 0.6, 0.8])({
        designation: "NICR80-" + Dimension.format(diameter),
        alloy: "NiCr 80/20",
        diameter: diameter,
        resistivity: 1.09e-6,
        resistanceCoefficient: 0.00008,
        density: 8400.0,
        specificHeat: 450.0,
        expansion: 14e-6,
        tensileStrength: 700.0,
        maxTemperature: 1150.0
      }:HotWireSpec)
    ], _ -> ({
      source: "Typical NiCr 80/20 handbook values; diameters as sold for foam cutting; not vendor verified",
      standard: null,
      standardEdition: null,
      dimensionKind: Unverified,
      conformance: GenericApproximation,
      verifiedFields: []
    })));
  }

  public function new(designation:String, length:Float) {
    if (!Math.isFinite(length) || length <= 0) throw "A hot wire needs a positive length";
    spec = catalog().get(designation);
    this.length = length;
  }

  /** Cross-section, mm². */
  public function area():Float return Math.PI * spec.diameter * spec.diameter / 4;

  /** Resistance per metre at room temperature, ohms. */
  public function resistancePerMetre():Float return spec.resistivity / (area() * 1e-6);

  /** Resistance of the wire between the guides at `celsius`, ohms. */
  public function resistance(celsius:Float = 20.0):Float
    return resistancePerMetre() * length / 1000 * (1 + spec.resistanceCoefficient * (celsius - 20));

  /** Mass per metre, kg. */
  public function massPerMetre():Float return spec.density * area() * 1e-6;

  public function mass():Float return massPerMetre() * length / 1000;

  /** Heat capacity per metre, J/K. */
  public function heatCapacityPerMetre():Float return massPerMetre() * spec.specificHeat;

  /** The pull that breaks the wire, newtons. */
  public function breakingLoad():Float return spec.tensileStrength * area();

  /** How much longer the wire is at `celsius` than at room temperature, millimetres. */
  public function thermalElongation(celsius:Float):Float return length * spec.expansion * (celsius - 20);

  public function bomItem():BomItem return {
    partNumber: spec.designation + "-L" + Dimension.format(length),
    description: '${spec.alloy} hot wire, Ø ${Dimension.format(spec.diameter)} mm, ${Dimension.format(length)} mm cut',
    quantity: 1,
    material: spec.alloy,
    fingerprint: BomRevision.fingerprint(spec.designation + "|" + ComponentNumberKey.encode(length), 1),
    procurement: Buy(null, null, null),
    maturity: "Assumed",
    requirements: [
      ProcurementCodec.requirement("diameter", "mm", null, null, spec.diameter),
      ProcurementCodec.requirement("length", "mm", null, null, length)
    ]
  };
}
