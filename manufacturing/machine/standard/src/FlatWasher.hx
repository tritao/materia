package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValues;

import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** ISO 7089 plain washer.
 * CAD frame: axis along +Z, bottom face at z=0, top face at z=thickness, matching `HexNut`.
 * Connectors: `front`, `back` (faces) and `axis` (mid-thickness), all with +Y along +Z.
 */
class FlatWasher extends MachineComponent {
  static final table = Once<Catalog<FlatWasherSpec>>();

  public var innerDiameter:Float {
    get return spec.innerDiameter;
  }
  public var outerDiameter:Float {
    get return spec.outerDiameter;
  }
  public var thickness:Float {
    get return spec.thickness;
  }

  public static function catalog():Catalog<FlatWasherSpec> {
    return table.get(() -> Catalog("flat washer size",
      spec -> spec.size,
      [for (row in FastenerCatalog.builtIn().flatWasher) FastenerCatalog.flatWasher(row)],
      _ -> ({
        source: "https://www.bossard.com/eshop/global-en/washers/washers-flat-without-chamfer/flat-washers-without-chamfer/p/713/",
        standard: "ISO 7089",
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        sources: ["https://5.imimg.com/data5/LQ/IQ/BZ/SELLER-10566774/bossard-3092280-washers-and-securing-element.pdf"],
        verifiedFields: ["innerDiameter", "outerDiameter", "thickness"]
      })));
  }

  public static function metric(size:String):FlatWasher return FlatWasher(catalog().get(size));

  public static function custom(spec:FlatWasherSpec):FlatWasher return FlatWasher(spec, true);

  private function new(public final spec:FlatWasherSpec, codeOnly:Bool = false) {
    if (!(spec.innerDiameter > 0) || !(spec.outerDiameter > spec.innerDiameter)
      || !(spec.thickness > 0)) {
      throw 'Flat washer ${spec.size} has inconsistent dimensions';
    }
    final designation = 'ISO7089-${spec.size}';
    super(codeOnly ? MachineComponent.customDesignation("WASHER-" + spec.size, spec) : designation,
      'Flat washer ${spec.size}', "steel", codeOnly);
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 7089")));
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, spec.thickness / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, spec.thickness));
  }

  override public function hasGeometry():Bool return true;

  /** Dimensioned from the standard and datasheets cited above. */
  override public function geometryFidelity():materia.machine.component.GeometryFidelity return materia.machine
    .component.GeometryFidelity.Datasheet;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cutAll(b.label(b.cylinderZ(outerDiameter / 2, 0, thickness), "Body"),
      [b.cylinderZ(innerDiameter / 2, -0.1, thickness + 0.1)], ["Bore"]), "Washer");

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.flat-washer",
      [ComponentRecipeSupport.catalog("size", FlatWasher.catalog(), "M5")],
      v -> FlatWasher.metric(v.token("size")),
      true).procured(_ -> Buy(null, null, "ISO 7089")));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("size", Token(this.spec.size)).setToken("material", materialSpec());
  }

}
