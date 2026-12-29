package materia.machine.printing;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Beta-model NTC thermistor: R = R25 * exp(beta * (1/T - 1/T25)), T in kelvin. */
typedef ThermistorSpec = {
  final designation:String;
  /** Resistance at 25 degrees C, in ohms. */
  final ohmsAt25:Float;
  final beta:Float;
  final maxTemperature:Float;
  /** Diameter of the glass bead and the length of the lead-in, in mm. */
  final beadDiameter:Float;
  final length:Float;
}

/** An NTC temperature sensor. Rows are assumed values for the common 100k, beta 3950 part. */
class Thermistor extends MachineComponent {
  static final table = Once<Catalog<ThermistorSpec>>();
  static final recipe = Once<ComponentType>();
  public static inline final KELVIN:Float = 273.15;
  public final spec:ThermistorSpec;

  public static function catalog():Catalog<ThermistorSpec> {
    return table.get(() -> Catalog("thermistor",
      s -> s.designation,
      [{
        designation: "NTC-100K-B3950",
        ohmsAt25: 100000.0,
        beta: 3950.0,
        maxTemperature: 300.0,
        beadDiameter: 2.5,
        length: 20.0
      }],
      _ -> ({
        source: "Assumed common 100k NTC, beta 3950; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "NTC-100K-B3950") {
    final row = catalog().get(designation);
    super(designation,
      'NTC thermistor, ${Math.round(row.ohmsAt25 / 1000)}k beta ${Math.round(row.beta)}',
      "plastic");
    spec = row;
    if (isExactly(Thermistor))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("sense", Face, AssemblyFrames.axial(0, 0, row.length));
    addPort({name: "signal", kind: Signal, role: Supply, iface: Unspecified, required: false});
  }

  /** The sensor's resistance at a temperature, in ohms. */
  public function resistance(celsius:Float):Float {
    if (!(celsius > -KELVIN) || !Math.isFinite(celsius)) throw "Thermistor temperature must be above absolute zero";
    return spec.ohmsAt25 * Math.exp(spec.beta * (1.0 / (celsius + KELVIN) - 1.0 / (25.0 + KELVIN)));
  }

  /** The temperature a resistance reads, in degrees C. */
  public function temperature(ohms:Float):Float {
    if (!(ohms > 0) || !Math.isFinite(ohms)) throw "Thermistor resistance must be positive";
    return 1.0 / (1.0 / (25.0 + KELVIN) + Math.log(ohms / spec.ohmsAt25) / spec.beta) - KELVIN;
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.thermistor",
      [ComponentRecipeSupport.catalog("designation", catalog(), "NTC-100K-B3950")],
      v -> Thermistor(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.requirement("resistanceAt25C", "ohm", null, null,
            row.ohmsAt25),
          materia.machine.component.Procurement.ProcurementCodec.requirement("beta", "K", null, null, row.beta),
          materia.machine.component.Procurement.ProcurementCodec.requirement("maxTemperature", "C", row.maxTemperature)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(Thermistor) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(spec.beadDiameter / 2, 0, spec.length), "Bead");
}
