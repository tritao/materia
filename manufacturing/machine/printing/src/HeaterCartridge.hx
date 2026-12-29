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

typedef HeaterCartridgeSpec = {
  final designation:String;
  final diameter:Float;
  final length:Float;
  /** Rated supply, volts, and the power it draws at that supply, watts. */
  final volts:Float;
  final watts:Float;
  final maxTemperature:Float;
}

/** A resistive cartridge heater. Its resistance follows from its rating: R = V^2 / P. */
class HeaterCartridge extends MachineComponent {
  static final table = Once<Catalog<HeaterCartridgeSpec>>();
  static final recipe = Once<ComponentType>();
  public final spec:HeaterCartridgeSpec;

  public static function catalog():Catalog<HeaterCartridgeSpec> {
    return table.get(() -> Catalog("heater cartridge",
      s -> s.designation,
      [{
        designation: "CARTRIDGE-6x20-24V-40W",
        diameter: 6.0,
        length: 20.0,
        volts: 24.0,
        watts: 40.0,
        maxTemperature: 300.0
      }],
      _ -> ({
        source: "Assumed common 6 x 20 mm cartridge; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "CARTRIDGE-6x20-24V-40W") {
    final row = catalog().get(designation);
    super(designation,
      'Heater cartridge, ${Math.round(row.volts)} V, ${Math.round(row.watts)} W',
      "steel");
    spec = row;
    if (isExactly(HeaterCartridge))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
  }

  public function resistance():Float return spec.volts * spec.volts / spec.watts;

  /** The power it draws on `supply` volts, in watts. */
  public function power(supply:Float):Float {
    if (!(supply >= 0) || !Math.isFinite(supply)) throw "Heater supply must be non-negative";
    return supply * supply / resistance();
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.heater-cartridge",
      [ComponentRecipeSupport.catalog("designation", catalog(), "CARTRIDGE-6x20-24V-40W")],
      v -> HeaterCartridge(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null,
      null, null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null,
            row.diameter),
          materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, row.length),
          materia.machine.component.Procurement.ProcurementCodec.requirement("voltage", "V", null, null, row.volts),
          materia.machine.component.Procurement.ProcurementCodec.requirement("power", "W", row.watts),
          materia.machine.component.Procurement.ProcurementCodec.requirement("maxTemperature", "C", row.maxTemperature)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(HeaterCartridge) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(spec.diameter / 2, 0, spec.length), "Body");
}
