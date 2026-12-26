package machinekit.transmission;

import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue.*;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import materia.assembly.AssemblyFrames;

import cadkit.modeling.Vector;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;

/** Timing belt pulley with an explicit belt family and a simplified tooth outline. The
 * groove is a straight-flank preview, not a belt manufacturer's tooth profile. The pitch line
 * lies in the belt cords outside the pulley, so OD = pitch diameter - 2 * PLD.
 */
class TimingPulley extends MachineComponent {
  /** It spins about its own +Z, along which it is built. */
  override public function spinAxis():Null<materia.assembly.AssemblyRecord.AssemblyFrame>
    return materia.assembly.AssemblyFrames.identity();

  public final beltProfile:TimingBeltProfile;
  public final pitch:Float;
  public final pitchLineDifferential:Float;
  public final teeth:Int;
  public final boreDiameter:Float;
  public final thickness:Float;
  public final pitchDiameter:Float;
  public final outsideDiameter:Float;
  public final grooveDiameter:Float;

  public function new(beltProfile:TimingBeltProfile, teeth:Int, boreDiameter:Float, thickness:Float) {
    var dimensions = profileDimensions(beltProfile);
    var pitch = dimensions.pitch;
    var pld = dimensions.pld;
    if (!(pitch > 0) || !Math.isFinite(pitch)) throw "Timing pulley needs a positive belt pitch";
    if (teeth < 8) throw "Timing pulley needs at least 8 teeth";
    if (!(boreDiameter > 0)) throw "Timing pulley needs a positive bore diameter";
    if (!(thickness > 0)) throw "Timing pulley needs a positive thickness";

    if (!(pld >= 0)
      || !(pld < 0.25 * pitch)) throw "Timing pulley pitch line differential must be between 0 and a quarter pitch";
    var pitchDia = pitch * teeth / Math.PI;
    var grooveDepth = 0.2 * pitch;
    var outsideDia = pitchDia - 2 * pld;
    var grooveDia = outsideDia - 2 * grooveDepth;
    if (!(grooveDia
      > boreDiameter)) throw "Timing pulley groove diameter must clear the bore; use more teeth or a smaller bore";
    var pitchText = Dimension.format(pitch);
    super('PULLEY-${dimensions.name}-${teeth}T',
      '${dimensions.name} timing pulley, $pitchText mm pitch, ${teeth} teeth',
      "aluminium 6061");
    this.beltProfile = beltProfile;
    this.pitch = pitch;
    this.pitchLineDifferential = pld;
    this.teeth = teeth;
    this.boreDiameter = boreDiameter;
    this.thickness = thickness;
    pitchDiameter = pitchDia;
    outsideDiameter = outsideDia;
    grooveDiameter = grooveDia;
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, thickness / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, thickness));
  }

  public static function profileDimensions(profile:TimingBeltProfile):{name:String,
    pitch:Float, pld:Float} return switch (profile) {
      case GT2:
        {name: "GT2", pitch: 2.0, pld: 0.254};
      case HTD3M:
        {name: "HTD3M", pitch: 3.0, pld: 0.381};
      case HTD5M:
        {name: "HTD5M", pitch: 5.0, pld: 0.5715};
      case HTD8M:
        {name: "HTD8M", pitch: 8.0, pld: 0.686};
      case HTD14M:
        {name: "HTD14M", pitch: 14.0, pld: 1.397};
      case T5:
        {name: "T5", pitch: 5.0, pld: 0.5};
      case XL:
        {name: "XL", pitch: 5.08, pld: 0.254};
      case Custom(family, pitch, pld):
        if (family != "CUSTOM") throw 'Custom timing belt family must be "CUSTOM"';
        {
          name: 'CUSTOM-${family}-P${Dimension.format(pitch)}-PLD${Dimension.format(pld)}', pitch: pitch, pld: pld
        };
    };

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var body = b.label(b.extrude(b.profile(edges(), null, [
      {name: "outsideDiameter", value: outsideDiameter},
      {name: "grooveDiameter",
        value: grooveDiameter}
    ]), thickness), "Pulley");
    return b.label(b.cutAll(body, [b.cylinderZ(boreDiameter / 2, -0.1, thickness + 0.1)], ["Bore"]), "Bored pulley");
  }

  /**
   * Nominal grooves, one centred on each multiple of 2*pi/teeth, edges named after groove `k` (from 1): straight flanks
   * `g<k>.lead` and `g<k>.trail`, the groove bottom `g<k>.bottom` an arc on the groove circle, and the land after it `g<k>.land`
   * an arc on the outside circle.
   */
  function edges():Array<ProfileEdge> {
    var ra = outsideDiameter / 2, rf = grooveDiameter / 2, centre = new Vector(0, 0, 0);
    var angleStep = 2 * Math.PI / teeth;
    var halfLand = 0.3 * angleStep / 2, halfGroove = 0.15 * angleStep / 2;
    inline function polar(r:Float, angle:Float):Vector return new Vector(r * Math.cos(angle), r * Math.sin(angle));
    var result:Array<ProfileEdge> = [];
    for (i in 0...teeth) {
      var center = i * angleStep, groove = 'g${i + 1}';
      result.push(Named('$groove.lead', Straight(polar(ra, center - halfLand), polar(rf, center - halfGroove))));
      result.push(Named('$groove.bottom', Arc(centre, rf, center - halfGroove, center + halfGroove, false)));
      result.push(Named('$groove.trail', Straight(polar(rf, center + halfGroove), polar(ra, center + halfLand))));
      result.push(Named('$groove.land', Arc(centre, ra, center + halfLand, center + angleStep - halfLand, false)));
    }
    return result;
  }

  private static final standardRecipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function profileFromToken(value:String):TimingBeltProfile return switch value {
    case "GT2":
      GT2;
    case "HTD3M":
      HTD3M;
    case "HTD5M":
      HTD5M;
    case "HTD8M":
      HTD8M;
    case "HTD14M":
      HTD14M;
    case "T5":
      T5;
    case "XL":
      XL;
    default:
      throw 'Unknown belt profile "$value"';
  };

  public static function standardRecipeType():ComponentType {
    return standardRecipeTypeCache.get(() -> new ComponentType("machinekit.transmission.timing-pulley",
      [
        ComponentRecipeSupport.choice("profile", ["GT2", "HTD3M", "HTD5M", "HTD8M", "HTD14M", "T5", "XL"], "GT2"),
        ComponentRecipeSupport.count("teeth", 20),
        ComponentRecipeSupport.length("boreDiameter", 5),
        ComponentRecipeSupport.length("thickness", 6)
      ],
      v -> new TimingPulley(profileFromToken(v.token("profile")),
      v.integer("teeth"),
      v.number("boreDiameter"),
      v.number("thickness"))).numbered(v -> 'PULLEY-${v.token("profile")}-${v.integer("teeth")}T-'
      + 'B${Dimension.format(v.number("boreDiameter"))}-W${Dimension.format(v.number("thickness"))}')
      .procured(_ -> Buy(null, null, null)));
  }

  private static final customRecipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function customRecipeType():ComponentType {
    return customRecipeTypeCache.get(() -> new ComponentType("machinekit.transmission.custom-timing-pulley",
      [
        ComponentRecipeSupport.choice("family", ["CUSTOM"], "CUSTOM"),
        ComponentRecipeSupport.length("pitch", 2),
        ComponentRecipeSupport.length("pitchLineDifferential", 0.254),
        ComponentRecipeSupport.count("teeth", 20),
        ComponentRecipeSupport.length("boreDiameter", 5),
        ComponentRecipeSupport.length("thickness", 6)
      ],
      v -> new TimingPulley(Custom(v.token("family"), v.number("pitch"), v.number("pitchLineDifferential")),
      v.integer("teeth"),
      v.number("boreDiameter"),
      v.number("thickness"))).numbered(v -> 'PULLEY-${v.token("family")}-P${Dimension.format(v.number("pitch"))}-'
      + 'D${Dimension.format(v.number("pitchLineDifferential"))}-${v.integer("teeth")}T-'
      + 'B${Dimension.format(v.number("boreDiameter"))}-W${Dimension.format(v.number("thickness"))}')
      .procured(_ -> Make("CNC machining")));
  }

  override public function componentType():Null<ComponentType> return switch beltProfile {
    case Custom(_, _, _):
      true;
    default:
      false;
  }
    ? customRecipeType() : standardRecipeType();

  override public function values():ComponentValues {
    if (switch beltProfile {
      case Custom(_, _, _):
        true;
      default:
        false;
    }) {
      var pulley:TimingPulley = this;
      var values = new ComponentValues().setInteger("teeth", pulley.teeth).setNumber("boreDiameter",
        pulley.boreDiameter).setNumber("thickness",
        pulley.thickness);
      switch pulley.beltProfile {
        case Custom(family, pitch, differential):
          values.setToken("family", family).setNumber("pitch", pitch).setNumber("pitchLineDifferential", differential);
        default:
          throw "Expected custom timing pulley";
      }
      return values.setToken("material", materialSpec());
    }
    return new ComponentValues().setToken("profile",
      '${this.beltProfile}').setInteger("teeth", this.teeth).setNumber("boreDiameter",
      this.boreDiameter).setNumber("thickness",
      this.thickness).setToken("material",
      materialSpec());
  }

}
