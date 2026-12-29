package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames as F;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentView;
import materia.machine.component.Connector;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.FrameMath;
import materia.machine.component.MachineComponent;
import materia.machine.motion.transmission.GearRackSpec.GearRackCatalog;
import std.thread.Once;

/** One catalogue section; the host mount derives its holes from mount1…N.
 * Nominal tooth drawing; supplier mass/holes/ratings. No rack seat is generated.
 * CAD axes match HelicalRack: length +Z, teeth +Y, face width +X.
 */
class GearRack extends MachineComponent {
  public final spec:GearRackSpec;
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [P.choice("designation",
    GearRackCatalog.catalog().designations(),
    "29-15-105")];
  public static function catalogue(designation:String):GearRack return GearRack(ComponentValues()
    .setToken("designation",
    designation));
  public function new(?values:ComponentValues) {
    final v = P.resolve(inputs(), values);
    final s = GearRackCatalog.catalog().get(v.token("designation"));
    super("ATLANTA-" + s.designation, "ATLANTA HPR helical rack " + s.designation, "steel", true, v);
    spec = s;
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("ratingsBasis",
      "Catalog").setToken("source", GearRackCatalog.SOURCE)));
    // Like LinearRail, mount connectors lie on the screw-entry face and
    // point out of the part. Counterbores start at x=0; receiver steel is
    // beyond x=faceWidth. Do not seat heads from the support-side face.
    for (i in 0...spec.holeCount) {
      addConnector('mount${i+1}',
        Mount,
        FrameMath.orient(0,
        -spec.pitchHeightMm + spec.holeHeightMm,
        spec.holeEndMm + i * spec.holePitchMm,
        [-1.0, 0, 0],
        [0.0, 0, 1]));
    }
    for (i in 0...2) {
      addConnector('pinPilot${i+1}',
        Mount,
        FrameMath.orient(0,
        -spec.pitchHeightMm + spec.holeHeightMm,
        i == 0 ? spec.pinEndMm : spec.lengthMm - spec.pinEndMm,
        [-1.0, 0, 0],
        [0.0, 0, 1]));
    }
    addConnector("back", Mount, F.translation(0, -spec.pitchHeightMm, 0));
    addConnector("referenceSide", Mount, FrameMath.orient(spec.faceWidthMm, 0, 0, [-1.0, 0, 0], [0.0, 0, 1]));
    addConnector("pitch", Pitch, F.axial(spec.faceWidthMm / 2, 0, 0));
    addConnector("end", Mount, F.axial(spec.faceWidthMm / 2, 0, spec.lengthMm));
    // Datasheet mass; envelope inertia is an explicit nominal approximation.
    final m = spec.massKg;
    final b = spec.faceWidthMm;
    final h = spec.overallHeightMm;
    final l = spec.lengthMm;
    declareMass(m,
      Vector(b / 2, -spec.pitchHeightMm + h / 2, l / 2),
      InertiaTensor(m * (h * h + l * l) / 12, 0, 0, m * (b * b + l * l) / 12, 0, m * (b * b + h * h) / 12));
  }
  /** The maker the catalogue sections are bought from. */
  public static inline final SUPPLIER:String = "ATLANTA";

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.transmission.gear-rack",
      inputs(),
      v -> GearRack(v),
      true).procured(v -> Buy(SUPPLIER, v.token("designation"), null)));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function presentationView():Null<ComponentView> return ComponentView.lengthAlongZ();
  override public function hasGeometry():Bool return true;
  public function helixAngle():Float return Math.acos(Math.PI * spec.normalModule / (spec.lengthMm / spec.teeth));
  public function mountingConnectors():Array<Connector> return [for (i in 0...spec.holeCount) connector('mount${i+1}')];
  public function mountingHole():{
    diameter:Float,
    counterboreDiameter:Float,
    counterboreDepth:Float,
    reference:String
  } return {
    diameter: spec.boreMm,
    counterboreDiameter: spec.counterboreMm,
    counterboreDepth: spec.counterboreDepthMm,
    reference: GearRackCatalog.SOURCE + "#page=76"
  };
  public function mountingThread():materia.cad.threads.ThreadSpec return materia.machine.standard.FastenerThreads
    .metric(6,
    1).mating();
  /** Published perfect-condition rating, not automatically admissible for an unverified pinion.
   * ATLANTA materials; case-hardened 16MnCr5 pinion; v=1.5 m/s; Sb=fn=KHb=1;
   * correct alignment/grease; check screws separately. Application factors still apply.
   */
  public function publishedFeedForceN(pinionTeeth:Int):Float {
    final force = switch pinionTeeth {
      case 15:
        spec.force15N;
      case 20:
        spec.force20N;
      case _:
        throw "No reviewed feed-force table row for this pinion";
    };
    return force * spec.sectionForceFactor;
  }
  /** Engineering relation fields (stiffness/backlash/efficiency) remain assumptions,
   * separate from the catalogue capacity and dimensional data above. */
  public function nominalRack():HelicalRack return HelicalRack(ComponentValues().setNumber("normalModule",
    spec.normalModule).setInteger("teeth",
    spec.teeth).setNumber("faceWidth",
    spec.faceWidthMm).setNumber("helixAngle",
    helixAngle()).setNumber("barHeight",
    spec.pitchHeightMm - 1.25 * spec.normalModule).setToken("hand",
    "right"));
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final y = -spec.pitchHeightMm + spec.holeHeightMm;
    final through = spec.faceWidthMm + 0.1;
    final tools:Array<Feature> = [];
    function bore(diameter:Float, end:Float, z:Float, label:String):Void
      tools.push(b.label(b.cylinderAlong(Vector(0, y, z), Vector.X(), diameter / 2, -0.1, end), label));
    for (i in 0...spec.holeCount) {
      final z = spec.holeEndMm + i * spec.holePitchMm;
      bore(spec.boreMm, through, z, 'Bolt ${i + 1}');
      bore(spec.counterboreMm, spec.counterboreDepthMm, z, 'Counterbore ${i + 1}');
    }
    for (k => z in [spec.pinEndMm, spec.lengthMm - spec.pinEndMm]) {
      bore(spec.pinPilotMm, through, z,
        'Pin pilot ${k + 1}');
    }
    return b.label(b.cutAll(b.label(nominalRack().recordBar(b), "Rack"), tools), "Drilled rack");
  }
}
