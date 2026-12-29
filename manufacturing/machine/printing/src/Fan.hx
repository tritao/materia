package materia.machine.printing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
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
import materia.machine.component.PartRecordings;
import std.thread.Once;

typedef FanSpec = {
  final designation:String;
  /** True for a blower, whose air leaves sideways through the nozzle at the end of its housing. */
  final blower:Bool;
  final width:Float;
  final depth:Float;
  final height:Float;
  final volts:Float;
  final watts:Float;
}

/**
 * A DC fan or blower. Origin: the middle of the underside of the housing, with the fan's axis along +Z. A
 * blower's outlet is the face on +X; `outlet` is there. Rows are assumed 24 V parts.
 */
class Fan extends MachineComponent {
  static final table = Once<Catalog<FanSpec>>();
  static final recipe = Once<ComponentType>();
  public final spec:FanSpec;

  public static function catalog():Catalog<FanSpec> {
    return table.get(() -> Catalog("fan",
      s -> s.designation,
      [
        {designation: "FAN-4010-24V", blower: false, width: 40.0, depth: 40.0, height: 10.0, volts: 24.0, watts: 1.5},
        {designation: "BLOWER-5015-24V", blower: true, width: 50.0, depth: 50.0, height: 15.0, volts: 24.0, watts: 2.4}
      ],
      _ -> ({
        source: "Assumed common axial fan and blower sizes; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "FAN-4010-24V") {
    final row = catalog().get(designation);
    super(designation,
      '${row.blower ? "Blower" : "Fan"}, ${Math.round(row.width)} x ${Math.round(row.height)} mm, ${Math.round(row.volts)} V',
      "plastic");
    spec = row;
    if (isExactly(Fan)) addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    if (row.blower) addConnector("outlet", Face, AssemblyFrames.axial(row.width / 2, 0, row.height / 2));
    addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.fan",
      [ComponentRecipeSupport.catalog("designation", catalog(), "FAN-4010-24V")],
      v -> Fan(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.choice("kind", row.blower ? "blower" : "fan"),
          materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, row.width),
          materia.machine.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, null, row.depth),
          materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, row.height),
          materia.machine.component.Procurement.ProcurementCodec.requirement("voltage", "V", null, null, row.volts)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(Fan)
    ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return housing(b);
    if (!spec.blower) {
      // The square frame around the rotor, its hub, and the four corner screw holes.
      final pitch = 0.8 * spec.width;
      final through = spec.height + 0.1;
      final tools:Array<Feature> = [b.label(b.cylinderZ(0.47 * spec.width, -0.1, through), "Rotor bore")];
      for (i in 0...4) {
        tools.push(b.label(b.cylinderZ(1.6, -0.1, through, (i % 2 == 0 ? -1 : 1) * pitch / 2,
          (i < 2 ? -1 : 1) * pitch / 2), 'Screw hole ${i + 1}'));
      }
      final parts:Array<Feature> = [
        b.label(b.cutAll(housing(b), tools), "Frame"),
        b.label(b.cylinderZ(0.2 * spec.width, 0.1 * spec.height, 0.9 * spec.height), "Hub")
      ];
      for (i in 0...4) {
        parts.push(b.label(b.cylinderAlong(Vector(0, 0, 0.3 * spec.height),
          Vector(Math.cos(i * Math.PI / 2), Math.sin(i * Math.PI / 2), 0), 0.08 * spec.height, 0,
          0.49 * spec.width), 'Strut ${i + 1}'));
      }
      return b.label(b.unionAll(parts), "Fan");
    }
    // The volute is a cylinder with a duct leaving it towards +X.
    return b.label(b.unionAll([
      b.label(b.cylinderZ(spec.width / 2 - 1, 0, spec.height), "Volute"),
      b.label(b.boxBetween(0, spec.width / 2, -0.2 * spec.depth, 0.2 * spec.depth, 0, spec.height), "Duct")
    ]), "Blower");
  }

  override public function massGeometry():Null<Part> return spec.blower ? null : PartRecordings.evaluate(housing);

  function housing(b:DocumentBuilder):Feature return b.label(b.boxBetween(-spec.width / 2, spec.width / 2,
    -spec.depth / 2, spec.depth / 2, 0, spec.height), "Housing");
}
