import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;

/** Specification for one machined feature on `ReferenceHousing`. */
typedef HousingFeatureSpec = {
  var id:String;
  var kind:String;
  var setup:String;
  var entry:Vector;
  var approach:Vector;
  var section:Array<{r:Float, z:Float}>;
  var tolerance:String;
  var source:String;
}

/** One machined feature. `approach` is the unit tool axis pointing out of the material, towards the spindle;
 * `entry` is where the tool axis crosses the surface the feature starts from. The cutter is a half-section
 * (r, depth) revolved about the tool axis, depth measured into the material from `entry`.
 */
class HousingFeature {
  public final id:String;
  public final kind:String;
  public final setup:String;
  public final entry:Vector;
  public final approach:Vector;
  public final section:Array<{r:Float, z:Float}>;
  public final tolerance:String;
  public final source:String;

  public function new(spec:HousingFeatureSpec) {
    id = spec.id;
    kind = spec.kind;
    setup = spec.setup;
    entry = spec.entry;
    approach = spec.approach.normalized();
    section = spec.section;
    tolerance = spec.tolerance;
    source = spec.source;
  }

  public function diameter():Float {
    var r = 0.0;
    for (point in section) r = Math.max(r, point.r);
    return 2 * r;
  }

  public function depth():Float {
    var z = 0.0;
    for (point in section) z = Math.max(z, point.z);
    return z;
  }

  /** Records the removed material into `b`, extended 1 mm outside the entry surface so coincident faces cut cleanly;
   * `radialStock` leaves that much on every wall (a finish allowance). */
  public function recordCutter(b:DocumentBuilder, radialStock:Float = 0):Feature {
    // The mouth extends 1 mm up at its own width; the section below it keeps its shape (a chamfer its cone).
    final profile:Array<{r:Float, z:Float}> = [];
    for (point in section) {
      final r = point.r > 0 ? point.r - radialStock : 0.0;
      if (point.z == 0) profile.push({r: r, z: -1.0});
      if (point.z != 0 || r > 0) profile.push({r: r, z: point.z});
    }
    final outline = Outline(profile[0].r, profile[0].z);
    for (i in 1...profile.length) outline.line(profile[i].r, profile[i].z);
    final local = outline.close().turned(b);
    final into = approach.scale(-1);
    final reference = Math.abs(into.z) < 0.9 ? Vector.Z() : Vector.X();
    final xDirection = reference.subtract(into.scale(reference.dot(into))).normalized();
    return b.label(b.placeIn(local, Plane(entry, xDirection, into)), id);
  }

  /** The removed material, extended 1 mm outside the entry surface so coincident faces cut cleanly; `radialStock` leaves
   * that much on every wall (a finish allowance). */
  public function cutter(radialStock:Float = 0):Part
    return PartRecordings.evaluate(b -> recordCutter(b, radialStock));
}

/** A 4th-axis setup: rotary axis `axis` (part frame, through `centre`), index 0 presents `zero` to the spindle and
 * positive index turns `axis × zero` towards it.
 */
class HousingSetup {
  public final axis:Vector;
  public final zero:Vector;

  public function new(public final id:String, public final label:String, axis:Vector, zero:Vector,
      public final centre:Vector) {
    this.axis = axis.normalized();
    this.zero = zero.normalized();
  }

  /** Index angle in degrees [0, 360) that points `approach` at the spindle, or null if it lies off the rotary plane. */
  public function index(approach:Vector):Null<Float> {
    if (Math.abs(approach.dot(axis)) > 1e-9) return null;
    var angle = Math.atan2(approach.dot(axis.cross(zero)), approach.dot(zero)) * 180 / Math.PI;
    angle = angle.roundTo(6);
    return angle < 0 ? angle + 360 : angle;
  }
}

/** Machinable reference for an eRob70T-class T housing (DRILL_TAP_PLAN.md DT0), in the supplier STEP frame:
 * drum axis +Z with the output at +Z, stem axis -Y with the link socket at the -Y end, millimetres.
 *
 * Exterior and link socket follow ZeroErr's 70T interface drawing and `eRob70H××T.STEP` (solid 8). The supplier
 * model fills the drum, so the inside is a representative size-14 strain-wave stack built from catalogue-class
 * sizes and labelled assumptions: a machining reference, not an actuator design.
 */
class ReferenceHousing extends MachineComponent {
  public static inline final RADIUS:Float = 36.5;
  public static inline final FRONT:Float = 40;
  public static inline final REAR:Float = -45;
  public static inline final SOCKET_FLOOR:Float = -39;
  public static inline final SOCKET_FACE:Float = -48.5;
  public static inline final BOSS_RADIUS:Float = 35.5;
  public static inline final SOCKET_RADIUS:Float = 29;
  public static inline final LINK_ROW:Float = -43;
  public static inline final PILOT_RADIUS:Float = 35;
  public static inline final PILOT_LENGTH:Float = 8;
  /** 6061-T6, g/mm³. */
  public static inline final DENSITY:Float = 2.70e-3;

  /** Square bar: X along the bar, section centred on the Op 1 rotary axis. */
  public static inline final BAR:Float = 90;
  public static inline final BAR_LENGTH:Float = 155;
  public static inline final GRIP:Float = 20;
  /** Bar kept between the cuts and the chuck face, where the bar's ends part off and leave with the workholding. It
   * leaves the Ø16 rougher 18 mm between the drum and the bar end: its diameter, the allowance either side and 1 mm
   * (`DrillTapHousingProgram` checks it against the rougher). */
  public static inline final PARTING:Float = 3;
  public static inline final TAB_RADIUS:Float = 15;
  /** Drilled holes are drawn as drilled: full diameter to the stated depth, then a point of this included angle. */
  public static inline final DRILL_POINT:Float = 118;
  /** The M3 form tap's core: the drilled diameter of a tapped hole. */
  public static inline final FORM_TAP_CORE:Float = 2.8;
  /** The drum–stem crease's edge state (ISO 13715, internal edge): material may stand this far from the sharp edge, a blend
   * a ball of this radius leaves. */
  public static inline final JUNCTION_BLEND:Float = 3;
  /** How far a through hole's full diameter runs past the wall it breaks into. */
  public static inline final BREAKTHROUGH:Float = 1;
  public static final BAR_CENTRE = Vector(0, -6, -2.5);

  static inline final STEP = "eRob70H××T.STEP solid 8";
  static inline final DRAWING = "ZeroErr eRob70T interface drawing";
  static inline final ASSUMED = "assumed, representative size-14 stack";

  public final features:Array<HousingFeature>;
  public final setups:Array<HousingSetup>;

  public function new() {
    super("REFERENCE-HOUSING-70T", "Machinable eRob70T-class T housing (DT0 reference)", "aluminium 6061", true);
    final c = BAR_CENTRE;
    setups = [
      HousingSetup("op1",
        "Op 1: bar ends in chuck and tailstock, A across drum and stem",
        Vector.X(),
        Vector.Z(),
        c),
      HousingSetup("op2",
        "Op 2: front register on an angle bracket, A along the stem",
        Vector(0, -1, 0),
        Vector.X(),
        Vector(0, 0, 0))
    ];
    features = [];
    final front = Vector.Z();
    final rear = Vector(0, 0, -1);
    final socket = Vector(0, -1, 0);

    // Op 1, index 0: the front bore stack, every precision diameter stepping down away from the spindle.
    add({
      id: "front-face",
      kind: "face",
      setup: "op1",
      entry: Vector(0, 0, FRONT),
      approach: front,
      section: [],
      tolerance: "flat 0.01",
      source: STEP
    });
    add({
      id: "output-recess",
      kind: "bore",
      setup: "op1",
      entry: Vector(0, 0, FRONT),
      approach: front,
      section: bore(35.2, 3.5),
      tolerance: "±0.05",
      source: STEP
    });
    add({
      id: "gear-register",
      kind: "precision-bore",
      setup: "op1",
      entry: Vector(0, 0, 36.5),
      approach: front,
      section: bore(33, 10),
      tolerance: "Ø66 H7, datum A",
      source: ASSUMED
    });
    add({
      id: "stator-bore",
      kind: "precision-bore",
      setup: "op1",
      entry: Vector(0, 0, 26.5),
      approach: front,
      section: bore(25, 36.5),
      tolerance: "Ø50 H7, ◎0.01 A",
      source: ASSUMED
    });
    add({
      id: "rotor-bearing-seat",
      kind: "precision-bore",
      setup: "op1",
      entry: Vector(0, 0, -10),
      approach: front,
      section: bore(21, 7),
      tolerance: "Ø42 K6 (6806), ◎0.01 A",
      source: "ISO 15 bearing 6806, 30 × 42 × 7"
    });
    add({
      id: "bearing-shoulder",
      kind: "bore",
      setup: "op1",
      entry: Vector(0, 0, -17),
      approach: front,
      section: bore(19, 3),
      tolerance: "±0.1",
      source: ASSUMED
    });
    for (i in 0...12) {
      final a = i * Math.PI / 6;
      add({
        id: 'gear-screw-$i',
        kind: "form-tap M3",
        setup: "op1",
        entry: Vector(29 * Math.cos(a), 29 * Math.sin(a), 26.5),
        approach: front,
        section: tapped(8),
        tolerance: "M3 6H, 6 full threads",
        source: ASSUMED + "; axial bolt circle replaces rim screws"
      });
    }
    add({
      id: "drum-od-front",
      kind: "contour",
      setup: "op1",
      entry: Vector(RADIUS, 0, FRONT),
      approach: front,
      section: [],
      tolerance: "Ø73 ±0.05",
      source: DRAWING
    });

    // Op 1, index 90: the link socket, cut in the same clamping as the drum so 39 ± 0.05 and squareness hold.
    add({
      id: "socket-face",
      kind: "face",
      setup: "op1",
      entry: Vector(0, SOCKET_FACE, 0),
      approach: socket,
      section: [],
      tolerance: "flat 0.01",
      source: DRAWING
    });
    add({
      id: "link-socket",
      kind: "precision-bore",
      setup: "op1",
      entry: Vector(0, SOCKET_FACE, 0),
      approach: socket,
      section: bore(SOCKET_RADIUS, 9.5),
      tolerance: "Ø58 G7, datum B, ⟂0.02 A, floor 39 ± 0.05 from A",
      source: DRAWING
    });
    add({
      id: "stem-pocket",
      kind: "pocket",
      setup: "op1",
      entry: Vector(0, SOCKET_FLOOR, 0),
      approach: socket,
      section: bore(16, 8),
      tolerance: "±0.1",
      source: ASSUMED + "; lightening"
    });
    add({
      id: "cable-hole",
      kind: "hole",
      setup: "op1",
      entry: Vector(0, SOCKET_FLOOR, -24),
      approach: socket,
      section: bore(5, 12),
      tolerance: "±0.1",
      source: ASSUMED + "; socket to rear cavity"
    });
    add({
      id: "stem-od",
      kind: "contour",
      setup: "op1",
      entry: Vector(BOSS_RADIUS, SOCKET_FACE, 0),
      approach: socket,
      section: [],
      tolerance: "Ø71 / Ø73 ±0.05",
      source: STEP
    });
    // Two equal cylinders meet in a sharp concave crease no rotating cutter forms; the drawing allows a blend there.
    add({
      id: "junction-blend",
      kind: "blend",
      setup: "op1",
      entry: Vector(0, -RADIUS, 0),
      approach: socket,
      section: [],
      tolerance: 'internal edge +$JUNCTION_BLEND (ISO 13715), ±0.1',
      source: "machinable drum–stem junction"
    });

    // Op 1, index 180: rear cavity, cover pilot and cover screws.
    add({
      id: "rear-face",
      kind: "face",
      setup: "op1",
      entry: Vector(0, 0, REAR),
      approach: rear,
      section: [],
      tolerance: "flat 0.02",
      source: STEP
    });
    add({
      id: "rear-cavity",
      kind: "pocket",
      setup: "op1",
      entry: Vector(0, 0, REAR),
      approach: rear,
      section: bore(28, 25),
      tolerance: "±0.05",
      source: ASSUMED + "; boards and brake"
    });
    add({
      id: "rear-pilot",
      kind: "contour",
      setup: "op1",
      entry: Vector(PILOT_RADIUS, 0, REAR),
      approach: rear,
      section: [],
      tolerance: "Ø70 h8",
      source: ASSUMED
    });
    for (i in 0...6) {
      final a = Math.PI / 6 + i * Math.PI / 3;
      add({
        id: 'cover-screw-$i',
        kind: "form-tap M3",
        setup: "op1",
        entry: Vector(31.75 * Math.cos(a), 31.75 * Math.sin(a), REAR),
        approach: rear,
        section: tapped(8),
        tolerance: "M3 6H, 5.0 engagement (manual)",
        source: ASSUMED
      });
    }
    add({
      id: "drum-od-rear",
      kind: "contour",
      setup: "op1",
      entry: Vector(RADIUS, 0, REAR),
      approach: rear,
      section: [],
      tolerance: "Ø73 ±0.05",
      source: DRAWING
    });

    // Op 2: ZeroErr's radial link screws around the socket boss, and the bar-end tabs.
    for (degrees in [0, 30, 60, 120, 150, 180, 210, 240, 270, 300, 330]) {
      final a = degrees * Math.PI / 180;
      final out = Vector(Math.cos(a), 0, Math.sin(a));
      add({
        id: 'link-cbore-$degrees',
        kind: "counterbored hole",
        setup: "op2",
        entry: Vector(BOSS_RADIUS * out.x, LINK_ROW, BOSS_RADIUS * out.z),
        approach: out,
        section: [{r: 0.0, z: 0.0}, {r: 2.9, z: 0.0}, {r: 2.9, z: 3.4}].concat(drilled(1.65, 3.4, intoSocket(1.65))),
        tolerance: "Ø3.3 thru, ⌴Ø5.8 × 3.4",
        source: DRAWING
      });
    }
    for (degrees in [90, 225, 315]) {
      final a = degrees * Math.PI / 180;
      final out = Vector(Math.cos(a), 0, Math.sin(a));
      add({
        id: 'link-csk-$degrees',
        kind: "countersunk hole",
        setup: "op2",
        entry: Vector(BOSS_RADIUS * out.x, LINK_ROW, BOSS_RADIUS * out.z),
        approach: out,
        section: [{r: 0.0, z: 0.0}, {r: 3.3, z: 0.0}].concat(drilled(1.7, 1.6, intoSocket(1.7))),
        tolerance: "Ø3.4 thru, ⌵Ø6.6 × 90°",
        source: DRAWING
      });
    }
    for (side in [1, -1]) {
      add({
        id: side > 0 ? "tab-px" : "tab-nx",
        kind: "tab removal",
        setup: "op2",
        entry: Vector(side * RADIUS, c.y, c.z),
        approach: Vector(side, 0, 0),
        section: [],
        tolerance: "blend to Ø73, ±0.1",
        source: "stock holding"
      });
    }
    addFacet(materia.machine.component.ProcurementIntent(Buy("ZeroErr", null, null)));
  }

  /** An M3 form-tap hole: drilled Ø2.8 to `depth` with a 90° chamfer to Ø3.2 at its mouth. */
  static function tapped(depth:Float):Array<{r:Float, z:Float}>
    return [{r: 0.0, z: 0.0}, {r: 1.6, z: 0.0}].concat(drilled(FORM_TAP_CORE / 2, 0.2, depth));

  /** A drilled stretch of `radius` from `from` to `depth`, ending in the drill's point. */
  static function drilled(radius:Float, from:Float, depth:Float):Array<{r:Float, z:Float}>
    return [{r: radius, z: from}, {r: radius, z: depth}, {r: 0.0, z: depth + pointLength(radius)}];

  /** The length of a drill point of `radius`. */
  public static function pointLength(radius:Float):Float return radius / Math.tan(DRILL_POINT / 2 * Math.PI / 180);

  /** A radial hole of `radius` from the boss into the link socket: its full diameter clears the socket wall at the
   * hole's edge by `BREAKTHROUGH`. */
  static function intoSocket(radius:Float):Float
    return BOSS_RADIUS - Math.sqrt(SOCKET_RADIUS * SOCKET_RADIUS - radius * radius) + BREAKTHROUGH;

  static function bore(radius:Float, depth:Float):Array<{r:Float, z:Float}> return [
    {r: 0.0, z: 0.0},
    {r: radius, z: 0.0},
    {r: radius, z: depth},
    {r: 0.0, z: depth}
  ];

  function add(spec:HousingFeatureSpec):Void features.push(HousingFeature(spec));

  override public function hasGeometry():Bool return true;

  /** Records the finished exterior before any feature is cut. */
  public static function recordEnvelope(b:DocumentBuilder):Feature {
    final drum = b.label(b.cylinderZ(RADIUS, REAR, FRONT), "Drum");
    final stem = b.label(b.cylinderAlong(Vector(), Vector.Y(), RADIUS, SOCKET_FLOOR, 0), "Stem");
    final boss = b.label(b.cylinderAlong(Vector(), Vector.Y(), BOSS_RADIUS, SOCKET_FACE, SOCKET_FLOOR), "Boss");
    final body = b.label(b.unionAll([drum, stem, boss]), "Exterior");
    final pilotRing = b.label(Outline(PILOT_RADIUS, REAR - 1).line(RADIUS + 1, REAR - 1)
      .line(RADIUS + 1, REAR + PILOT_LENGTH).line(PILOT_RADIUS, REAR + PILOT_LENGTH).close().turned(b), "Pilot relief");
    return b.label(b.subtract(body, pilotRing), "Envelope");
  }

  /** Finished exterior before any feature is cut. */
  public static function envelope():Part return PartRecordings.evaluate(recordEnvelope);

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = recordEnvelope(b);
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [for (feature in features) if (feature.section.length > 0) feature.recordCutter(b)]),
      "Housing");
  }

  /** 90 mm square bar with the two holding tabs left by Op 1: the stock state between the operations is this part
   * fused with `tabs()`. */
  public static function stock():Part return PartRecordings.evaluate(b -> b.boxBetween(
    -BAR_LENGTH / 2, BAR_LENGTH / 2,
    BAR_CENTRE.y - BAR / 2, BAR_CENTRE.y + BAR / 2,
    BAR_CENTRE.z - BAR / 2, BAR_CENTRE.z + BAR / 2));

  /** How far out the part reaches along the bar: the tabs' ends, where it parts from the bar ends. */
  public static inline function partingReach():Float return BAR_LENGTH / 2 - GRIP - PARTING;

  /** The holding tabs out to the parting planes, each `grow` larger in radius (what a cutter that size leaves round them). */
  public static function tabs(grow:Float = 0):Part {
    final reach = partingReach();
    final c = BAR_CENTRE;
    return PartRecordings.evaluate(b -> b.unionAll([for (side in [1, -1])
      b.cylinderAlong(Vector(side * (RADIUS - 2), c.y, c.z),
      Vector(side, 0, 0),
      TAB_RADIUS + grow,
      0,
      reach - RADIUS + 2)]));
  }

  /** The drum–stem crease at `t` radians round the stem from +Z: the two Ø73 cylinders meet where |y| = |z|, y < 0. */
  public static function crease(t:Float):Vector
    return Vector(RADIUS * Math.sin(t), -RADIUS * Math.abs(Math.cos(t)), RADIUS * Math.cos(t));

  /** How far `p` lies from the drum–stem crease, mm: sampled round the stem, then narrowed about the nearest sample. */
  public static function creaseDistance(p:Vector):Float {
    final n = 720;
    var best = 0;
    for (k in 1...n) {
      if (crease(2 * Math.PI * k / n).subtract(p).length()
        < crease(2 * Math.PI * best / n).subtract(p).length()) {
        best = k;
      }
    }
    var lo = 2 * Math.PI * (best - 1) / n;
    var hi = 2 * Math.PI * (best + 1) / n;
    for (_ in 0...40) {
      final a = lo + (hi - lo) / 3;
      final b = hi - (hi - lo) / 3;
      if (crease(a).subtract(p).length() < crease(b).subtract(p).length()) hi = b else lo = a;
    }
    return crease((lo + hi) / 2).subtract(p).length();
  }

  public function featuresIn(setup:String):Array<HousingFeature> return [for (feature in features) if (feature.setup
    == setup) feature];

  public function feature(id:String):HousingFeature {
    for (feature in features) {
      if (feature.id == id) return feature;
    }
    throw 'Unknown housing feature $id';
  }

  public function setup(id:String):HousingSetup {
    for (setup in setups) {
      if (setup.id == id) return setup;
    }
    throw 'Unknown housing setup $id';
  }
}
