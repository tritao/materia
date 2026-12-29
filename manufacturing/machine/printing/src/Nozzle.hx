package materia.machine.printing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Polygon;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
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

typedef NozzleSpec = {
  final designation:String;
  /** Diameter of the orifice, mm. */
  final orifice:Float;
  /** Across the hex flats, and the heights of the hex and the cone below it, mm. */
  final hexSize:Float;
  final hexHeight:Float;
  final coneHeight:Float;
  final tipDiameter:Float;
}

/** A brass M6 nozzle. Origin: the orifice, with the nozzle standing up along +Z; `tip` is there. */
class Nozzle extends MachineComponent {
  static final table = Once<Catalog<NozzleSpec>>();
  static final recipe = Once<ComponentType>();
  public final spec:NozzleSpec;

  public static function catalog():Catalog<NozzleSpec> {
    return table.get(() -> Catalog("nozzle",
      s -> s.designation,
      [{designation: "BRASS-M6-0.4", orifice: 0.4, hexSize: 6.0, hexHeight: 3.0, coneHeight: 4.0, tipDiameter: 2.0}],
      _ -> ({
        source: "Assumed brass M6 nozzle; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "BRASS-M6-0.4") {
    final row = catalog().get(designation);
    super(designation, 'Nozzle, ${row.orifice} mm', "brass");
    spec = row;
    if (isExactly(Nozzle))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, row.coneHeight + row.hexHeight));
  }

  /** Cross-section of the orifice, mm^2. */
  public function orificeArea():Float return Math.PI * spec.orifice * spec.orifice / 4.0;

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.printing.nozzle",
      [ComponentRecipeSupport.catalog("designation", catalog(), "BRASS-M6-0.4")],
      v -> Nozzle(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.requirement("orifice", "mm", null, null, row.orifice),
          materia.machine.component.Procurement.ProcurementCodec.choice("thread", "M6"),
          materia.machine.component.Procurement.ProcurementCodec.choice("material", "brass")
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(Nozzle)
    ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /** The tip cone and its wrench hex. Envelope detail turns the hex's corners; the mass is the turned body across its flats. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return body(b, spec.hexSize / Math.sqrt(3));
    final top = spec.hexSize / 2;
    final hexBase = spec.coneHeight - 0.01;
    final cone = Outline(0, 0).line(spec.tipDiameter / 2, 0).line(top * 0.9, spec.coneHeight)
      .line(0, spec.coneHeight).close().turned(b);
    final hex = b.extrude(b.polygon(Polygon.regular(6, spec.hexSize), Plane.XY().offset(hexBase)),
      spec.coneHeight + spec.hexHeight - hexBase);
    return b.label(b.unionAll([b.label(cone, "Cone"), b.label(hex, "Hex")]), "Nozzle");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(b -> body(b, spec.hexSize / 2));

  function body(b:DocumentBuilder, top:Float):Feature {
    final height = spec.coneHeight + spec.hexHeight;
    return b.label(Outline(0, 0).line(spec.tipDiameter / 2, 0).line(top, spec.coneHeight).line(top, height)
      .line(0, height).close().turned(b), "Body");
  }
}
