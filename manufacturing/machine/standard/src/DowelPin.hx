package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;

import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * ISO 8734 type A dowel pin: hardened steel, diameter tolerance m6, driven into holes reamed H7 (a light press fit) in both
 * parts. CAD frame: axis along +Z, from z=0 to z=length; the chamfers are not modelled. Connector: `axis` at mid-length.
 * The preferred length series is `standardLengths()`; `standardLengthAtLeast` picks from it like a screw's.
 */
class DowelPin extends MachineComponent {
  static final table = Once<Catalog<DowelPinSpec>>();

  static function rows():Array<DowelPinSpec> return [
    {size: "3", diameter: 3, chamfer: 0.4},
    {size: "4", diameter: 4, chamfer: 0.5},
    {size: "5", diameter: 5, chamfer: 0.6},
    {size: "6", diameter: 6, chamfer: 0.8},
    {size: "8", diameter: 8, chamfer: 1.0},
    {size: "10", diameter: 10, chamfer: 1.2},
    {size: "12", diameter: 12, chamfer: 1.5},
    {size: "16", diameter: 16, chamfer: 2.0},
  ];

  public static function catalog():Catalog<DowelPinSpec> {
    return table.get(() -> Catalog("dowel pin size",
      spec -> spec.size,
      rows(),
      _ -> ({
        source: "https://www.iso.org/standard/4408.html",
        standard: "ISO 8734",
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        sources: ["https://www.bossard.com/eshop/global-en/pins/dowel-pins-cylindrical-pins/"],
        verifiedFields: ["diameter"]
      })));
  }

  /** Preferred nominal lengths (mm) of ISO 8734: the series the pin is bought in. */
  public static function standardLengths():Array<Float> return [
    6.0,
    8,
    10,
    12,
    14,
    16,
    18,
    20,
    22,
    24,
    26,
    28,
    30,
    32,
    35,
    40,
    45,
    50,
    55,
    60,
    70,
    80,
    90,
    100
  ];

  /** The shortest standard length of at least `minimum` mm, or null where the series ends before it. */
  public static function standardLengthAtLeast(minimum:Float):Null<Float> {
    for (length in standardLengths()) {
      if (length >= minimum - 1e-9) return length;
    }
    return null;
  }

  public static function metric(size:String, length:Float):DowelPin return DowelPin(catalog().get(size), length);

  public static function custom(spec:DowelPinSpec, length:Float):DowelPin return DowelPin(spec, length, true);

  private function new(public final spec:DowelPinSpec, public final length:Float, codeOnly:Bool = false) {
    if (!(length > 0) || !Math.isFinite(length)) throw "Dowel pin needs a positive length";
    if (spec == null || !(spec.diameter > 0) || !(spec.chamfer >= 0) || !(length > 2 * spec.chamfer))
      throw "Dowel pin specification has inconsistent ISO 8734 dimensions";
    final designation = 'ISO8734-${spec.size}x${Dimension.format(length)}';
    super(codeOnly ? MachineComponent.customDesignation("DOWEL",
      {spec: spec, length: length}) : designation,
      'Dowel pin ${Dimension.format(spec.diameter)} m6 x ${Dimension.format(length)} mm',
      "steel",
      codeOnly);
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 8734")));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, length / 2));
  }

  override public function hasGeometry():Bool return true;

  override public function geometryFidelity():materia.machine.component.GeometryFidelity return materia.machine
    .component.GeometryFidelity.Datasheet;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(spec.diameter / 2, 0, length), "Pin");

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.dowel-pin",
      [ComponentRecipeSupport.catalog("size", DowelPin.catalog(), "5"), ComponentRecipeSupport.length("length", 16)],
      v -> DowelPin.metric(v.token("size"), v.number("length")),
      true).procured(_ -> Buy(null, null, "ISO 8734")));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("size", Token(spec.size)).set("length", Number(length)).setToken("material",
      materialSpec());
  }

}
