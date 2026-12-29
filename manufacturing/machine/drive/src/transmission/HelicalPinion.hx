package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Assumed catalogue-class normal-module helical pinion. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class HelicalPinion extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("normalModule", 1.5),
    P.count("teeth", 20),
    P.length("faceWidth", 20),
    P.quantity("helixAngle", Math.acos(3 * Math.PI / 10), "rad"),
    P.quantity("pressureAngle", 0.3490658504, "rad"),
    P.choice("hand", ["right", "left"], "right"),
    P.length("bore", 14),
    P.length("backlash", 0.02)
  ];
  public function new(?v:ComponentValues) {
    super("helical-pinion", "normal-module helical pinion", "steel", inputs(), v);
    positive(["normalModule", "faceWidth", "helixAngle", "pressureAngle"]);
    require(n("helixAngle") < Math.PI / 4 && SpurGear.validPressureAngle(n("pressureAngle")),
      "unsupported helix/pressure angle");
    require(parameterCount("teeth") >= 3
      && parameterCount("teeth") / Math.pow(Math.cos(n("helixAngle")), 3) >= 2 / Math.pow(Math.sin(n("pressureAngle")),
      2),
      "pinion virtual tooth count requires undercut; increase teeth or pressure angle");
    require(n("bore") < rootDiameter() && n("backlash") < Math.PI * transverseModule() / 4,
      "bore/backlash leaves insufficient tooth material");
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, n("faceWidth") / 2));
    addConnector("pitch", Pitch, AssemblyFrames.axial(0, -pitchDiameter() / 2, n("faceWidth") / 2));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.transmission.helical-pinion",
      inputs(),
      v -> HelicalPinion(v))
      .numbered(v -> 'PIN-ASSUMED-M${Dimension.format(v.number("normalModule"))}-${v.integer("teeth")}T-'
      + 'B${Dimension.format(v.number("bore"))}-H${Dimension.format(v.number("helixAngle"))}-'
      + (v.token("hand") == "" ? "" : v.token("hand")
      .slice(v.token("hand").startIndex(), v.token("hand").indexAfter(v.token("hand").startIndex()))
      .toUpperCase())).procured(_ -> Buy(null, null, null)).requiringInputs([
        "normalModule",
        "teeth",
        "faceWidth",
        "helixAngle",
        "pressureAngle",
        "hand",
        "bore"
      ], [], ["backlash"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final face = n("faceWidth");
    final count = parameterCount("teeth");
    if (detail == Envelope) return b.label(b.cylinderZ(pitchDiameter() / 2 + n("normalModule"), 0, face), "Envelope");
    // Each tooth is lofted on its own. One tooth has a unique root edge: lofting the complete periodic outline lets OCCT
    // re-index equivalent wire starts and alter the helix. Lofting it where it stands, rather than copying the first, gives
    // its faces names of their own. A smooth loft through the twisted sections makes each flank one helical face.
    final edges = toothOutline();
    final stations = 7;
    final twist = handSign() * 2 * Math.tan(n("helixAngle")) / pitchDiameter();
    final pieces:Array<Feature> = [b.label(b.cylinderZ(rootDiameter() / 2, 0, face), "Core")];
    for (tooth in 0...count) {
      pieces.push(b.label(b.loft([for (i in 0...stations) {
        final z = face * i / (stations - 1);
        b.profile(edges, turned(z, 2 * Math.PI * tooth / count + z * twist));
      }]), 'Tooth ${tooth + 1}'));
    }
    final body = b.label(b.unionAll(pieces), "Teeth");
    return n("bore") == 0 ? body : b.label(b.cutAll(body, [b.cylinderZ(n("bore") / 2, -1, face + 1)], ["Shaft bore"]),
      "Bored pinion");
  }

  /** The plane across the axis at height `z`, turned by `angle` radians about +Z. */
  static function turned(z:Float, angle:Float):Plane
    return Plane(Vector(0, 0, z), Vector(Math.cos(angle), Math.sin(angle), 0), Vector.Z());

  public function handSign():Int return parameterToken("hand") == "right" ? 1 : -1;
  public function transverseModule():Float return n("normalModule") / Math.cos(n("helixAngle"));
  public function transversePressureAngle():Float return Math.atan(Math.tan(n("pressureAngle"))
    / Math.cos(n("helixAngle")));
  public function pitchDiameter():Float return transverseModule() * parameterCount("teeth");
  public function rootDiameter():Float return pitchDiameter() - 2.5 * n("normalModule");
  public function travelPerRevolution():Float return Math.PI * pitchDiameter();
  /** Signed axial force for a signed tangential force; bearing reactions oppose this. */
  public function axialThrust(tangentialForce:Float):Float {
    require(Math.isFinite(tangentialForce), "invalid tangential force");
    return handSign() * tangentialForce * Math.tan(n("helixAngle"));
  }
  public function separatingForce(tangentialForce:Float):Float return Math.abs(tangentialForce)
    * Math.tan(transversePressureAngle());
  public function overlapRatio():Float return n("faceWidth")
    * Math.sin(n("helixAngle")) / (Math.PI * n("normalModule"));
  /** Transverse pinion/rack contact ratio for unshifted full-depth teeth. */
  public function transverseContactRatio():Float {
    final r = pitchDiameter() / 2;
    final a = transversePressureAngle();
    final ra = r + n("normalModule");
    final rb = r * Math.cos(a);
    return (Math.sqrt(ra * ra
      - rb * rb) - r * Math.sin(a) + n("normalModule") / Math.sin(a)) / (Math.PI * transverseModule() * Math.cos(a));
  }
  public function contactRatio():Float return transverseContactRatio() + overlapRatio();
  /**
   * Tooth 0's transverse outline: spline flanks through the involute, a tip arc on the outside circle, and a
   * root closed by chords inside the core it is united with.
   */
  function toothOutline():Array<ProfileEdge> {
    final r = pitchDiameter() / 2;
    final a = transversePressureAngle();
    final rb = r * Math.cos(a);
    final rf = rootDiameter() / 2;
    final ra = r + n("normalModule");
    final start = Math.max(rb,
      rf);
    final half = (Math.PI * transverseModule() / 2 - n("backlash")) / (2 * r);
    final invPitch = involute(r,
      rb);
    final rootAngle = half + invPitch - involute(start, rb);
    final right = [for (j in 0...7) {
      final rr = start + (ra - start) * j / 6;
      final aa = -half + involute(rr, rb) - invPitch;
      Vector(rr * Math.cos(aa), rr * Math.sin(aa));
    }];
    final left = [for (j in 0...7) {
      final rr = ra - (ra - start) * j / 6;
      final aa = half - involute(rr, rb) + invPitch;
      Vector(rr * Math.cos(aa), rr * Math.sin(aa));
    }];
    // The arc's ends are the flanks' own angles, so the pieces join end to start.
    final axis = Vector(0, 0, 0);
    final tip = Math.atan2(left[0].y, left[0].x);
    final result:Array<ProfileEdge> = [
      Named("right", Spline(right)),
      Named("tip", Arc(axis, ra, -tip, tip, false)),
      Named("left", Spline(left))
    ];
    if (rf < start - 1e-10) {
      final rootA = Vector(rf * Math.cos(-rootAngle), rf * Math.sin(-rootAngle));
      final rootB = Vector(rf * Math.cos(rootAngle), rf * Math.sin(rootAngle));
      result.push(Named("root-left", Straight(left[6], rootB)));
      result.push(Named("root", Straight(rootB, rootA)));
      result.push(Named("root-right", Straight(rootA, right[0])));
    } else {
      result.push(Named("root", Straight(left[6], right[0])));
    }
    return result;
  }
  static function involute(r:Float, rb:Float):Float {
    final t = Math.sqrt(Math.max(0, r * r / (rb * rb) - 1));
    return t - Math.atan(t);
  }

}
