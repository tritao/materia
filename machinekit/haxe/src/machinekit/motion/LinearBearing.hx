package machinekit.motion;

import materia.assembly.AssemblyFrames;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentValue.*;
import machinekit.component.ComponentRecipeSupport;

import cadkit.modeling.Part;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import machinekit.standard.BearingFit;
import machinekit.standard.BearingFit.BearingHousingFit;
import machinekit.standard.BearingFit.BearingShaftFit;

/** LM-series linear ball bearing, for a round rail. Unlike `Bushing`, sizes come from a fixed
 * catalog rather than a proportional formula.
 * CAD frame: axis along +Z, front face at z=0, back face at z=length, matching
 * `DeepGrooveBearing`. Connectors: `front`, `back` (faces) and `axis` (mid-length), all with +Y
 * along +Z.
 */
class LinearBearing extends MachineComponent {
  static final table = new machinekit.cache.Once<Catalog<LinearBearingSpec>>();

  public final spec:LinearBearingSpec;
  public var boreDiameter(get, never):Float;
  public var outerDiameter(get, never):Float;
  public var length(get, never):Float;

  static function rows():Array<LinearBearingSpec> return [
    {designation: "LM8UU", boreDiameter: 8, outerDiameter: 15, length: 24},
    {designation: "LM10UU", boreDiameter: 10, outerDiameter: 19, length: 29},
    {designation: "LM12UU", boreDiameter: 12, outerDiameter: 21, length: 30},
    {designation: "LM16UU", boreDiameter: 16, outerDiameter: 28, length: 37},
    {designation: "LM20UU", boreDiameter: 20, outerDiameter: 32, length: 42},
  ];

  public static function catalog():Catalog<LinearBearingSpec> {
    return table.get(() -> new Catalog(
      "linear bearing",
      spec -> spec.designation,
      rows(),
      _ -> ({
        source: "https://www.tuli.si/media/custom/upload/Linear_bushings_LM_LME.pdf",
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        verifiedFields: ["boreDiameter", "outerDiameter", "length"]
      })
    ));
  }

  public static function metric(designation:String):LinearBearing return new LinearBearing(catalog().get(designation));

  public static function custom(spec:LinearBearingSpec):LinearBearing return new LinearBearing(spec, true);

  private function new(spec:LinearBearingSpec, codeOnly:Bool = false) {
    if (!(spec.boreDiameter > 0) || !(spec.outerDiameter > spec.boreDiameter)
      || !(spec.length > 0)) throw 'Linear bearing ${spec.designation} has inconsistent dimensions';
    super(
      codeOnly ? customDesignation("LINEAR-BEARING", spec) : spec.designation,
      'Linear ball bearing ${spec.designation}',
      "steel",
      codeOnly
    );
    this.spec = spec;
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, spec.length / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, spec.length));
  }

  override public function hasGeometry():Bool return true;

  /**
   * One turned section from the bore out. The preview steps the outside down at both ends (retaining-ring style rims) and
   * recesses a seal track into each end face, all within the catalogue diameter; the envelope is the plain annulus.
   */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    if (detail == Envelope) return RingParts.annulus(b, outerDiameter, boreDiameter, length);
    var bore = boreDiameter / 2, outer = outerDiameter / 2, l = length;
    var rimWidth = Math.min(1.2, l / 8), rimInner = outer - Math.min(0.2, outerDiameter * 0.02);
    var sealWidth = Math.min(0.8, l / 12), sealInner = bore + Math.min(0.6, (outerDiameter - boreDiameter) * 0.2);
    var sealOuter = Math.min(outer - 0.5, sealInner + 0.8), seals = sealOuter > sealInner;
    var section = new cadkit.parametric.recording.Outline(bore, 0);
    if (seals) section.line(sealInner, 0).line(sealInner, sealWidth).line(sealOuter, sealWidth).line(sealOuter, 0);
    section.line(rimInner, 0).line(rimInner, rimWidth).line(outer, rimWidth).to("outside", outer, l - rimWidth).line(rimInner, l - rimWidth)
      .line(rimInner, l);
    if (seals) section.line(sealOuter, l).line(sealOuter, l - sealWidth).line(sealInner, l - sealWidth).line(sealInner, l);
    return b.label(section.line(bore, l).close("bore").turned(b), "Bearing");
  }

  /** Diameter of the round guide rod for a named shaft fit. The allowance is diametral. */
  public function guideRodDiameter(fit:BearingShaftFit = Slip):Float return boreDiameter + BearingFit.shaftAllowance(
    fit,
    boreDiameter
  );

  /** Diameter of the carriage seat for a named housing fit. The allowance is diametral. */
  public function housingSeatDiameter(fit:BearingHousingFit = Slip):Float return outerDiameter
    + BearingFit.housingAllowance(
      fit,
      outerDiameter
    );

  /** Cylindrical carriage seat tool for this bearing and housing fit. */
  public function housingSeat(?depth:Float, fit:BearingHousingFit = Slip):Part {
    var seatDepth = depth == null ? length : depth;
    if (!(seatDepth > 0) || !Math.isFinite(seatDepth)) throw "Linear bearing housing seat depth must be positive";
    return Part.cylinderSpan(housingSeatDiameter(fit) / 2, 0, seatDepth);
  }

  function get_boreDiameter():Float return spec.boreDiameter;
  function get_outerDiameter():Float return spec.outerDiameter;
  function get_length():Float return spec.length;

  private static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.motion.linear-bearing",
      [ComponentRecipeSupport.catalog("designation", LinearBearing.catalog(), "LM8UU")],
      v -> LinearBearing.metric(v.token("designation")),
      true
    ));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return new ComponentValues().setToken("designation", this.spec.designation).setToken("material", materialSpec());
  }

}
