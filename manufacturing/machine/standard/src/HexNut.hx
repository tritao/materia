package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValues;
import materia.machine.component.ToolSpec;

import materia.cad.modeling.Part;
import materia.cad.modeling.Polygon;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** ISO 4032 hex nut. Threads are semantic (a plain through bore at the nominal diameter).
 * CAD frame: axis along +Z, bottom bearing face at z=0, top face at z=height, matching
 * `DeepGrooveBearing`. Connectors: `front`, `back` (faces) and `axis` (mid-height), all with
 * +Y along +Z.
 */
class HexNut extends MachineComponent {
  override public function fastensByForm():Bool return true;

  static final table = Once<Catalog<HexNutSpec>>();

  public final thread:ThreadSpec;
  public var acrossFlats:Float {
    get return spec.acrossFlats;
  }
  public var height:Float {
    get return spec.height;
  }

  public static function catalog():Catalog<HexNutSpec> {
    return table.get(() -> Catalog("hex nut size",
      spec -> spec.size,
      [for (row in FastenerCatalog.builtIn().hexNut) FastenerCatalog.hexNut(row)],
      _ -> ({
        source: "https://www.bossard.com/in-en/eshop/hex-nuts/hex-nuts-type-1/p/1984/",
        standard: "ISO 4032",
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: NominalEnvelope,
        sources: ["https://www.scribd.com/document/816804171/M-FHN-4032-8-Z-3U-03"],
        verifiedFields: ["acrossFlats", "height"]
      })));
  }

  public static function metric(size:String):HexNut return HexNut(catalog().get(size));

  public static function custom(spec:HexNutSpec, thread:ThreadSpec):HexNut return HexNut(spec, true, thread);

  private function new(public final spec:HexNutSpec, codeOnly:Bool = false, thread:Null<ThreadSpec> = null) {
    if (!(spec.diameter > 0) || !(spec.acrossFlats > spec.diameter)
      || !(spec.height > 0)) {
      throw 'Hex nut ${spec.size} has inconsistent dimensions';
    }
    final designation = 'ISO4032-${spec.size}';
    super(codeOnly ? MachineComponent.customDesignation("HEX-NUT-" + spec.size, {
      spec: spec,
      thread: thread == null ? null : {
        diameter: thread.majorDiameter,
        pitch: thread.pitch,
        starts: thread.starts,
        hand: '${thread.hand}',
        profile: '${thread.profile}',
        tolerance: thread.toleranceClass
      }
    }) : designation, 'Hex nut ${spec.size}', "steel 8", codeOnly);
    this.thread = thread ?? FastenerThreads.coarse(spec.diameter).mating();
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 4032")));
    if (!this.thread.internal || Math.abs(this.thread.majorDiameter - spec.diameter)
      > 1e-6) {
      throw "Nut thread must be internal and match its nominal bore";
    }
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, spec.height / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, spec.height));
  }

  override public function hasGeometry():Bool return true;

  /** Dimensioned from the standard and datasheets cited above. */
  override public function geometryFidelity():materia.machine.component.GeometryFidelity return materia.machine
    .component.GeometryFidelity.Datasheet;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(b.extrude(b.polygon(Polygon.regular(6, spec.acrossFlats)), spec.height), "Body");
    if (detail == Envelope) return body;
    final bore = b.label(b.cylinderZ(spec.diameter / 2, -0.1, spec.height + 0.1), "Bore");
    return b.label(b.cutAll(body, [b.thread(bore, "cyl.side", thread, AxisMinimum)]), "Tapped nut");
  }

  /** Cutting tool for a trapped-nut pocket, sized with a 0.5 mm diametral clearance around
   * the flats, from z=0 to z=depth.
   */
  public function pocket(depth:Float):Part {
    if (!(depth >= spec.height)) throw 'Nut pocket for ${spec.size} needs depth at least ${spec.height}';
    return materia.machine.component.PartRecordings.evaluate(b -> b.extrude(b.polygon(Polygon.regular(6,
      spec.acrossFlats + 0.5)), depth));
  }

  override public function toolSpecs():Array<ToolSpec> return [ToolSpec("pocket",
    [ComponentRecipeSupport.toolDepth(spec.height)])];

  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "pocket") return pocket(values.number("depth"));
    return super.buildTool(name, values);
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.hex-nut",
      [ComponentRecipeSupport.catalog("size", HexNut.catalog(), "M5")],
      v -> HexNut.metric(v.token("size")),
      true).procured(_ -> Buy(null, null, "ISO 4032")));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("size", Token(this.spec.size)).setToken("material", materialSpec());
  }

}
