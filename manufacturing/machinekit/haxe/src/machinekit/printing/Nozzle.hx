package machinekit.printing;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Polygon;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import materia.assembly.AssemblyFrames;

typedef NozzleSpec = {
  var designation:String;
  /** Diameter of the orifice, mm. */
  var orifice:Float;
  /** Across the hex flats, and the heights of the hex and the cone below it, mm. */
  var hexSize:Float;
  var hexHeight:Float;
  var coneHeight:Float;
  var tipDiameter:Float;
}

/** A brass M6 nozzle. Origin: the orifice, with the nozzle standing up along +Z; `tip` is there. */
class Nozzle extends MachineComponent {
  static final table = new machinekit.cache.Once<Catalog<NozzleSpec>>();
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final spec:NozzleSpec;

  public static function catalog():Catalog<NozzleSpec> {
    return table.get(() -> new Catalog("nozzle",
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
    var row = catalog().get(designation);
    super(designation, 'Nozzle, ${row.orifice} mm', "brass");
    spec = row;
    if (isExactly(Nozzle))
      addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, row.coneHeight + row.hexHeight));
  }

  /** Cross-section of the orifice, mm^2. */
  public function orificeArea():Float return Math.PI * spec.orifice * spec.orifice / 4.0;

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.printing.nozzle",
      [ComponentRecipeSupport.catalog("designation", catalog(), "BRASS-M6-0.4")],
      v -> new Nozzle(v.token("designation"))).numbered(v -> v.token("designation")).procured(_ -> Buy(null, null,
      null)).requiring(v -> {
        var row = catalog().get(v.token("designation"));
        return [
          machinekit.component.Procurement.ProcurementCodec.requirement("orifice", "mm", null, null, row.orifice),
          machinekit.component.Procurement.ProcurementCodec.choice("thread", "M6"),
          machinekit.component.Procurement.ProcurementCodec.choice("material", "brass")
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(Nozzle)
    ? recipeType() : null;
  override public function values():ComponentValues return new ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /** The tip cone and its wrench hex. Envelope detail turns the hex's corners; the mass is the turned body across its flats. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return body(b, spec.hexSize / Math.sqrt(3));
    var top = spec.hexSize / 2, hexBase = spec.coneHeight - 0.01;
    var cone = new Outline(0, 0).line(spec.tipDiameter / 2, 0).line(top * 0.9, spec.coneHeight)
      .line(0, spec.coneHeight).close().turned(b);
    var hex = b.extrude(b.polygon(Polygon.regular(6, spec.hexSize), Plane.XY().offset(hexBase)),
      spec.coneHeight + spec.hexHeight - hexBase);
    return b.label(b.unionAll([b.label(cone, "Cone"), b.label(hex, "Hex")]), "Nozzle");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(b -> body(b, spec.hexSize / 2));

  function body(b:DocumentBuilder, top:Float):Feature {
    var height = spec.coneHeight + spec.hexHeight;
    return b.label(new Outline(0, 0).line(spec.tipDiameter / 2, 0).line(top, spec.coneHeight).line(top, height)
      .line(0, height).close().turned(b), "Body");
  }
}
