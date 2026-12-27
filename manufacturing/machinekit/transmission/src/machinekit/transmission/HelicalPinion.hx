package machinekit.transmission;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.AssumedCatalogComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import materia.assembly.AssemblyFrames;

/** Assumed catalogue-class normal-module helical pinion. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class HelicalPinion extends AssumedCatalogComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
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
    return recipe.get(() -> new ComponentType("machinekit.transmission.helical-pinion",
      inputs(),
      v -> new HelicalPinion(v))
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
    var face = n("faceWidth"), count = parameterCount("teeth");
    if (detail == Envelope) return b.label(b.cylinderZ(pitchDiameter() / 2 + n("normalModule"), 0, face), "Envelope");
    // Each tooth is lofted on its own. One tooth has a unique root edge: lofting the complete periodic outline lets OCCT
    // re-index equivalent wire starts and alter the helix. Lofting it where it stands, rather than copying the first, gives
    // its faces names of their own. A smooth loft through the twisted sections makes each flank one helical face.
    var edges = toothOutline(), stations = 7, twist = handSign() * 2 * Math.tan(n("helixAngle")) / pitchDiameter();
    var pieces:Array<Feature> = [b.label(b.cylinderZ(rootDiameter() / 2, 0, face), "Core")];
    for (tooth in 0...count) {
      pieces.push(b.label(b.loft([for (i in 0...stations) {
        var z = face * i / (stations - 1);
        b.profile(edges, turned(z, 2 * Math.PI * tooth / count + z * twist));
      }]), 'Tooth ${tooth + 1}'));
    }
    var body = b.label(b.unionAll(pieces), "Teeth");
    return n("bore") == 0 ? body : b.label(b.cutAll(body, [b.cylinderZ(n("bore") / 2, -1, face + 1)], ["Shaft bore"]),
      "Bored pinion");
  }

  /** The plane across the axis at height `z`, turned by `angle` radians about +Z. */
  static function turned(z:Float, angle:Float):Plane
    return new Plane(new Vector(0, 0, z), new Vector(Math.cos(angle), Math.sin(angle), 0), Vector.Z());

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
    var r = pitchDiameter() / 2, a = transversePressureAngle(), ra = r + n("normalModule"), rb = r * Math.cos(a);
    return (Math.sqrt(ra * ra
      - rb * rb) - r * Math.sin(a) + n("normalModule") / Math.sin(a)) / (Math.PI * transverseModule() * Math.cos(a));
  }
  public function contactRatio():Float return transverseContactRatio() + overlapRatio();
  /**
   * Tooth 0's transverse outline: spline flanks through the involute, a tip arc on the outside circle, and a
   * root closed by chords inside the core it is united with.
   */
  function toothOutline():Array<ProfileEdge> {
    var r = pitchDiameter() / 2,
      a = transversePressureAngle(),
      rb = r * Math.cos(a),
      rf = rootDiameter() / 2,
      ra = r + n("normalModule");
    var start = Math.max(rb,
      rf),
      half = (Math.PI * transverseModule() / 2 - n("backlash")) / (2 * r),
      invPitch = involute(r,
        rb);
    var rootAngle = half + invPitch - involute(start, rb);
    var right = [for (j in 0...7) {
      var rr = start + (ra - start) * j / 6, aa = -half + involute(rr, rb) - invPitch;
      new Vector(rr * Math.cos(aa), rr * Math.sin(aa));
    }];
    var left = [for (j in 0...7) {
      var rr = ra - (ra - start) * j / 6, aa = half - involute(rr, rb) + invPitch;
      new Vector(rr * Math.cos(aa), rr * Math.sin(aa));
    }];
    // The arc's ends are the flanks' own angles, so the pieces join end to start.
    var axis = new Vector(0, 0, 0), tip = Math.atan2(left[0].y, left[0].x);
    var result:Array<ProfileEdge> = [
      Named("right", Spline(right)),
      Named("tip", Arc(axis, ra, -tip, tip, false)),
      Named("left", Spline(left))
    ];
    if (rf < start - 1e-10) {
      var rootA = new Vector(rf * Math.cos(-rootAngle), rf * Math.sin(-rootAngle));
      var rootB = new Vector(rf * Math.cos(rootAngle), rf * Math.sin(rootAngle));
      result.push(Named("root-left", Straight(left[6], rootB)));
      result.push(Named("root", Straight(rootB, rootA)));
      result.push(Named("root-right", Straight(rootA, right[0])));
    } else {
      result.push(Named("root", Straight(left[6], right[0])));
    }
    return result;
  }
  static function involute(r:Float, rb:Float):Float {
    var t = Math.sqrt(Math.max(0, r * r / (rb * rb) - 1));
    return t - Math.atan(t);
  }

}
