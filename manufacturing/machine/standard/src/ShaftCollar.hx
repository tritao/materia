package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;

import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Set-screw shaft collar, sized by bore diameter, for an axial stop clamped onto a shaft.
 * CAD frame: axis along +Z, spanning z=0..width, matching `HexNut`/`FlatWasher`. Connectors:
 * `front`, `back` (faces) and `axis` (mid-width), all with +Y along +Z.
 */
class ShaftCollar extends MachineComponent {
  static final table = Once<Catalog<ShaftCollarSpec>>();

  public var boreDiameter:Float {
    get return spec.boreDiameter;
  }
  public var width:Float {
    get return spec.width;
  }

  static function rows():Array<ShaftCollarSpec> return [
    {boreDiameter: 5, outerDiameter: 12, width: 8, setScrew: "M3"},
    {boreDiameter: 6, outerDiameter: 14, width: 9, setScrew: "M4"},
    {boreDiameter: 8, outerDiameter: 16, width: 11, setScrew: "M4"},
    {boreDiameter: 10, outerDiameter: 22, width: 13, setScrew: "M5"},
    {boreDiameter: 12, outerDiameter: 25, width: 15, setScrew: "M5"},
    {boreDiameter: 15, outerDiameter: 28, width: 17, setScrew: "M6"},
    {boreDiameter: 17, outerDiameter: 32, width: 19, setScrew: "M6"},
    {boreDiameter: 20, outerDiameter: 35, width: 21, setScrew: "M6"},
    {boreDiameter: 25, outerDiameter: 40, width: 23, setScrew: "M8"},
  ];

  public static function catalog():Catalog<ShaftCollarSpec> {
    return table.get(() -> Catalog("shaft collar bore diameter",
      spec -> Dimension.format(spec.boreDiameter),
      rows(),
      _ -> ({
        source: "MachineKit generic preview dimensions",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation
      })));
  }

  /** Collar for exactly `boreDiameter`; throws when the catalog has no such size. */
  public static function forShaft(boreDiameter:Float):ShaftCollar return ShaftCollar(catalog()
    .get(Dimension.format(boreDiameter)));

  public static function custom(spec:ShaftCollarSpec):ShaftCollar return ShaftCollar(spec, true);

  private function new(public final spec:ShaftCollarSpec, codeOnly:Bool = false) {
    if (!(spec.boreDiameter > 0) || !(spec.outerDiameter > spec.boreDiameter) || !(spec.width
      > 0)) {
      throw 'Shaft collar for ${Dimension.format(spec.boreDiameter)} mm shaft has inconsistent dimensions';
    }
    final bore = Dimension.format(spec.boreDiameter);
    final designation = 'COLLAR-$bore';
    super(codeOnly ? MachineComponent.customDesignation("SHAFT-COLLAR", spec) : designation,
      'Shaft collar for $bore mm shaft, ${spec.setScrew} set screw',
      "steel",
      codeOnly);
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, spec.width / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, spec.width));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cutAll(b.label(b.cylinderZ(spec.outerDiameter / 2, 0, spec.width), "Body"),
      [b.cylinderZ(spec.boreDiameter / 2, -0.1, spec.width + 0.1)], ["Bore"]), "Collar");

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.shaft-collar",
      [ComponentRecipeSupport.catalog("bore", ShaftCollar.catalog(), "8")],
      v -> ShaftCollar.forShaft(Float.parse(v.token("bore").trim()).unwrapOr(Float.NaN)),
      true).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("bore", Token(Dimension.format(this.spec.boreDiameter))).setToken("material",
      materialSpec());
  }

}
