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

typedef HeatedBedSpec = {
  final designation:String;
  /** The aluminium plate and the silicone heater pad stuck under it, mm. */
  final width:Float;
  final depth:Float;
  final plateThickness:Float;
  final padThickness:Float;
  final volts:Float;
  final watts:Float;
  /** Thermal model (assumed): heat capacity of plate and pad, J/K; heat lost to still air at the surface, W/K. */
  final heatCapacity:Float;
  final lossCoefficient:Float;
  final maxTemperature:Float;
}

/**
 * A heated bed: an aluminium plate with a silicone heater under it. Origin: the middle of the plate's top
 * face, whose normal is +Z; `surface` is there. The plate's underside carries `mount`.
 */
class HeatedBed extends MachineComponent {
  static final table = Once<Catalog<HeatedBedSpec>>();
  static final recipe = Once<ComponentType>();
  public final spec:HeatedBedSpec;

  public static function catalog():Catalog<HeatedBedSpec> {
    return table.get(() -> Catalog("heated bed",
      s -> s.designation,
      [{
        designation: "BED-ALU-235-24V-300W",
        width: 235.0,
        depth: 235.0,
        plateThickness: 4.0,
        padThickness: 1.5,
        volts: 24.0,
        watts: 300.0,
        heatCapacity: 640.0,
        lossCoefficient: 1.4,
        maxTemperature: 110.0
      }],
      _ -> ({
        source: "Assumed 235 mm aluminium bed with a 24 V silicone heater; thermal values are not measured",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "BED-ALU-235-24V-300W") {
    final row = catalog().get(designation);
    super(designation,
      'Heated bed, ${Math.round(row.width)} mm, ${Math.round(row.volts)} V, ${Math.round(row.watts)} W',
      "aluminium 6061");
    spec = row;
    if (isExactly(HeatedBed))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("surface", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, -row.plateThickness - row.padThickness));
    addPort({name: "heater", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
  }

  public function resistance():Float return spec.volts * spec.volts / spec.watts;

  public function thickness():Float return spec.plateThickness + spec.padThickness;

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.heated-bed",
      [ComponentRecipeSupport.catalog("designation", catalog(), "BED-ALU-235-24V-300W")],
      v -> HeatedBed(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, row.width),
          materia.machine.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, null, row.depth),
          materia.machine.component.Procurement.ProcurementCodec.requirement("voltage", "V", null, null, row.volts),
          materia.machine.component.Procurement.ProcurementCodec.requirement("power", "W", row.watts),
          materia.machine.component.Procurement.ProcurementCodec.requirement("maxTemperature", "C", row.maxTemperature)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(HeatedBed) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final plateBottom = -spec.plateThickness;
    final bottom = -thickness();
    function slab(z0:Float, z1:Float, label:String):Feature return b.label(b.boxBetween(-spec.width / 2,
      spec.width / 2, -spec.depth / 2, spec.depth / 2, z0, z1), label);
    // The envelope is the whole slab, heater pad included: the pad below the plate takes up real space.
    if (detail == Envelope) return slab(bottom, 0, "Bed envelope");
    return b.label(b.unionAll([slab(plateBottom, 0, "Plate"), slab(bottom, plateBottom, "Heater")]), "Bed");
  }
}
