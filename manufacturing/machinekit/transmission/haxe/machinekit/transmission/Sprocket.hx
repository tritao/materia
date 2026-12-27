package machinekit.transmission;

import cadkit.parametric.Feature;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue.*;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.Procurement;
import materia.assembly.AssemblyFrames;
import materialkit.ValueBasis;

import cadkit.modeling.Vector;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;

/** Roller chain sprocket with a simplified tooth outline (straight flanks between root and tip
 * radii, not the true ANSI B29.1 seating-curve profile), extruded along local +Z.
 * Diameters follow the standard relations: pitch diameter p / sin(pi/z), root (seating) diameter
 * pitch diameter minus the roller diameter, outside diameter p * (0.6 + cot(pi/z)). The roller
 * generic constructor defaults roller diameter to 0.625 p; `forChain` uses tabulated
 * nominal pitch and roller diameter from a specific ANSI chain family.
 * CAD frame: front face at z=0, back face at z=thickness, matching `DeepGrooveBearing`.
 * Connectors: `front`, `back` (faces) and `axis` (mid-thickness), all with +Y along +Z.
 */
class Sprocket extends MachineComponent {
  /** It spins about its own +Z, along which it is built. */
  override public function spinAxis():Null<materia.assembly.AssemblyRecord.AssemblyFrame>
    return AssemblyFrames.identity();
  /** Assumed chain efficiency and bearing drag; chain stretch and chordal variation are not modelled. */
  public static inline final DEFAULT_EFFICIENCY:Float = 0.97;
  public static inline final DEFAULT_DRAG:Float = 0.005;

  /** Resolve the coupling from these parts. */
  public static function relation(sprocket:Sprocket, alignment:Float):TransmissionRelation {
    var result = new TransmissionRelation(alignment * 2 / sprocket.pitchDiameter,
      DEFAULT_EFFICIENCY,
      null,
      null,
      DEFAULT_DRAG);
    result.setBasis("efficiency", ValueBasis.Assumed, "chain efficiency");
    result.setBasis("drag", ValueBasis.Assumed, "chain drag");
    result.setBasis("stiffness", materialkit.ValueBasis.Assumed, "rigid");
    return result;
  }

  static final chainTable = new machinekit.cache.Once<Catalog<RollerChainSpec>>();
  public final chain:Null<String>;

  public static function chainCatalog():Catalog<RollerChainSpec> {
    return chainTable.get(() -> new Catalog("roller chain",
      spec -> spec.designation,
      [
        {designation: "ANSI25", pitch: 6.35, rollerDiameter: 3.30},
        {designation: "ANSI35", pitch: 9.525, rollerDiameter: 5.08},
        {designation: "ANSI40", pitch: 12.7, rollerDiameter: 7.92},
        {designation: "ANSI50", pitch: 15.875, rollerDiameter: 10.16},
      ],
      _ -> ({
        source: "https://www.renold.com/media/4131298/renold-as-roller-chain-uk.pdf",
        standard: "ANSI B29.1",
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: GenericApproximation
      })));
  }

  public static function forChain(chain:String, teeth:Int, boreDiameter:Float, thickness:Float):Sprocket {
    var spec = chainCatalog().get(chain);
    return new Sprocket(spec.pitch, teeth, boreDiameter, thickness, spec.rollerDiameter, chain);
  }

  public final pitch:Float;
  public final rollerDiameter:Float;
  public final teeth:Int;
  public final boreDiameter:Float;
  public final thickness:Float;
  public final pitchDiameter:Float;
  public final outsideDiameter:Float;
  public final rootDiameter:Float;

  public function new(pitch:Float,
      teeth:Int, boreDiameter:Float, thickness:Float, ?rollerDiameter:Float, ?chain:String) {
    if (chain != null) {
      var spec = chainCatalog().get(chain);
      if (pitch != spec.pitch || rollerDiameter
        != spec.rollerDiameter) {
        throw "Sprocket chain pitch and roller diameter must match its catalog entry";
      }
    }
    if (!(pitch > 0)) throw "Sprocket needs a positive chain pitch";
    if (teeth < 8) throw "Sprocket needs at least 8 teeth";
    if (!(boreDiameter > 0)) throw "Sprocket needs a positive bore diameter";
    if (!(thickness > 0)) throw "Sprocket needs a positive thickness";
    var roller = rollerDiameter ?? 0.625 * pitch;
    if (!(roller > 0) || !(roller < pitch)) throw "Sprocket roller diameter must be positive and less than the pitch";
    var pitchDia = pitch / Math.sin(Math.PI / teeth);
    var outsideDia = pitch * (0.6 + Math.cos(Math.PI / teeth) / Math.sin(Math.PI / teeth));
    var rootDia = pitchDia - roller;
    var rootRadius = rootDia / 2;
    var maxBore = 2 * rootRadius * Math.cos(0.325 * 2 * Math.PI / teeth);
    if (!(maxBore
      > boreDiameter)) {
      throw "Sprocket bore must clear the tooth-root land; use more teeth or a smaller bore";
    }
    var pitchText = Dimension.format(pitch);
    super(chain == null ? 'GENERIC-SPROCKET-P$pitchText-${teeth}T' : 'SPROCKET-${chain}-${teeth}T',
      chain == null ? 'Generic sprocket, $pitchText mm pitch, ${teeth} teeth' : '$chain sprocket, ${teeth} teeth',
      "steel");
    this.chain = chain;
    this.pitch = pitch;
    this.rollerDiameter = roller;
    this.teeth = teeth;
    this.boreDiameter = boreDiameter;
    this.thickness = thickness;
    pitchDiameter = pitchDia;
    outsideDiameter = outsideDia;
    rootDiameter = rootDia;
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, thickness / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, thickness));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var body = b.label(b.extrude(b.profile(outline(), null, [
      {name: "pitchDiameter", value: pitchDiameter},
      {name: "outsideDiameter", value: outsideDiameter},
      {name: "rootDiameter", value: rootDiameter}
    ]), thickness), "Teeth");
    return b.label(b.cutAll(body, [b.cylinderZ(boreDiameter / 2, -0.1, thickness + 0.1)], ["Bore"]), "Bored sprocket");
  }

  /**
   * Nominal teeth: straight flanks `t<k>.rise` and `t<k>.fall`, the tip `t<k>.tip` an arc on the outside circle, the gap after
   * it `t<k>.root` an arc on the root circle. Tooth `k` counts from 1, the first centred on +X.
   */
  function outline():Array<ProfileEdge> {
    var rf = rootDiameter / 2, ra = outsideDiameter / 2;
    var angleStep = 2 * Math.PI / teeth;
    var halfRoot = 0.35 * angleStep / 2, halfTip = 0.2 * angleStep / 2;
    inline function polar(r:Float, angle:Float):Vector return new Vector(r * Math.cos(angle), r * Math.sin(angle));
    var result:Array<ProfileEdge> = [], axis = new Vector(0, 0, 0);
    for (i in 0...teeth) {
      var center = i * angleStep, tooth = 't${i + 1}';
      result.push(Named('$tooth.rise', Straight(polar(rf, center - halfRoot), polar(ra, center - halfTip))));
      result.push(Named('$tooth.tip', Arc(axis, ra, center - halfTip, center + halfTip, false)));
      result.push(Named('$tooth.fall', Straight(polar(ra, center + halfTip), polar(rf, center + halfRoot))));
      // The last gap closes on the first tooth's own angle, not on one a full turn away.
      var next = i == teeth - 1 ? -halfRoot : center + angleStep - halfRoot;
      result.push(Named('$tooth.root', Arc(axis, rf, center + halfRoot, next, false)));
    }
    return result;
  }

  private static final chainRecipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function chainRecipeType():ComponentType {
    return chainRecipeTypeCache.get(() -> new ComponentType("machinekit.transmission.sprocket",
      [
        ComponentRecipeSupport.count("teeth", 20),
        ComponentRecipeSupport.length("boreDiameter", 8),
        ComponentRecipeSupport.length("thickness", 5),
        ComponentRecipeSupport.catalog("chain", Sprocket.chainCatalog(), "ANSI25")
      ],
      v -> Sprocket.forChain(v.token("chain"), v.integer("teeth"), v.number("boreDiameter"), v.number("thickness")))
      .numbered(v -> 'SPROCKET-${v.token("chain")}-${v.integer("teeth")}T-B${Dimension.format(v.number("boreDiameter"))}-W${Dimension.format(v.number("thickness"))}')
      .procured(_ -> Buy(null, null, "ANSI B29.1")));
  }

  private static final genericRecipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function genericRecipeType():ComponentType {
    return genericRecipeTypeCache.get(() -> new ComponentType("machinekit.transmission.generic-sprocket",
      [
        ComponentRecipeSupport.length("pitch", 6.35),
        ComponentRecipeSupport.count("teeth", 20),
        ComponentRecipeSupport.length("boreDiameter", 8),
        ComponentRecipeSupport.length("thickness", 5),
        ComponentRecipeSupport.length("rollerDiameter", 3.96875)
      ],
      v -> new Sprocket(v.number("pitch"),
      v.integer("teeth"),
      v.number("boreDiameter"),
      v.number("thickness"),
      v.number("rollerDiameter")))
      .numbered(v -> 'SPROCKET-ASSUMED-P${Dimension.format(v.number("pitch"))}-${v.integer("teeth")}T-'
      + 'B${Dimension.format(v.number("boreDiameter"))}-W${Dimension.format(v.number("thickness"))}-R${Dimension.format(v.number("rollerDiameter"))}')
      .procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return chain == null
    ? genericRecipeType() : chainRecipeType();

  override public function values():ComponentValues {
    if (chain == null) {
      return new ComponentValues().setNumber("pitch",
        this.pitch).setInteger("teeth", this.teeth).setNumber("boreDiameter",
        this.boreDiameter).setNumber("thickness",
        this.thickness).setNumber("rollerDiameter",
        this.rollerDiameter).setToken("material",
        materialSpec());
    }
    return new ComponentValues().setInteger("teeth", this.teeth).setNumber("boreDiameter",
      this.boreDiameter).setNumber("thickness",
      this.thickness).setToken("chain",
      this.chain).setToken("material",
      materialSpec());
  }

}
