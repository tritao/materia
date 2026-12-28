package machinekit.printing;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

typedef ExtruderSpec = {
  var designation:String;
  /** The housing, mm, with the hobbed drive gear's shaft along its depth. */
  var width:Float;
  var height:Float;
  var depth:Float;
  /** Effective diameter of the hobbed gear where it grips the filament, mm: filament travels `pi * hob` per turn. */
  var hobDiameter:Float;
  /** Nominal grip-path geometry, mm; feedstock volume/calibration belongs to PrintMaterialSpec. */
  var filamentDiameter:Float;
}

/**
 * The geared extruder body: housing, hobbed drive gear and spring idler. The reduction is not part of it: the
 * motor's pinion and the gear on the drive shaft are spur gears of the assembly, and the drive gear's angle is
 * what the extruder joint plans. Origin: the filament path at the grip, on the housing's front face (the side the
 * nozzle is on), filament along +Z downwards towards -Z; the drive shaft runs along +Y behind it.
 */
class Extruder extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<ExtruderSpec>>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final spec:ExtruderSpec;

  public static function catalog():Catalog<ExtruderSpec> {
    return table.get(() -> Catalog("extruder",
      s -> s.designation,
      [{designation: "GEARED-HOB-7.3",
      width: 42.0, height: 44.0, depth: 22.0, hobDiameter: 7.3, filamentDiameter: 1.75}],
      _ -> ({
        source: "Assumed geared extruder with a 7.3 mm hobbed gear; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "GEARED-HOB-7.3") {
    final row = catalog().get(designation);
    super(designation, 'Geared extruder, ${row.hobDiameter} mm hob', "aluminium 6061");
    spec = row;
    if (isExactly(Extruder))
      addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("filamentGrip", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("driveShaft", Axis, AssemblyFrames.axial(row.hobDiameter / 2, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, -row.height / 2));
  }

  /** Radians the hobbed gear turns for each millimetre of filament it feeds. */
  public function rotationPerMillimetre():Float return 2.0 / spec.hobDiameter;

  /** Millimetres of filament for each radian of the drive gear. */
  public function filamentPerRadian():Float return spec.hobDiameter / 2.0;

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.extruder",
      [ComponentRecipeSupport.catalog("designation", catalog(), "GEARED-HOB-7.3")],
      v -> Extruder(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          machinekit.component.Procurement.ProcurementCodec.requirement("hobDiameter", "mm", null, null,
            row.hobDiameter),
          machinekit.component.Procurement.ProcurementCodec.requirement("filamentDiameter", "mm", null, null,
            row.filamentDiameter)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(Extruder) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // The housing is centred on the filament axis; the drive shaft's bore runs through it along y beside the filament.
    final body = b.label(b.boxBetween(-spec.width / 2, spec.width / 2, -spec.depth / 2, spec.depth / 2, 0, spec.height),
      "Housing");
    if (detail == Envelope) return body;
    final shaftX = spec.hobDiameter / 2 + spec.filamentDiameter / 2;
    return b.label(b.cutAll(body, [
      b.place(b.cylinder(1.1, 2 * spec.depth), shaftX, -spec.depth, 0, Vector.X(), Vector.Y()),
      b.cylinderZ(spec.filamentDiameter / 2 + 0.1, -spec.height, spec.height)
    ], [
      "Bore",
      "Filament"
    ]), "Bored housing");
  }
}
