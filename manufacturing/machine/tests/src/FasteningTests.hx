import CadKit;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.assembly.FlangeBearingAssembly;
import materia.machine.assembly.FlangeTappedPlate;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.screwdriving.FastenedAssembly;
import materia.machine.screwdriving.Fastening.TighteningAngleWindow;
import materia.machine.screwdriving.Fastenings;
import materia.machine.screwdriving.Fastenings.FasteningsResult;
import materia.machine.screwdriving.FlangeBearingMount;
import materia.machine.screwdriving.NemaMotorMount;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.HexBolt;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;

class FasteningClamp extends MachineComponent {
  public function new(final diameter:Float = 6.6) {
    super("TEST-CLAMP", "test clamp", "steel", true);
    addConnector("head", Face, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final base = b.translate(b.block(20, 20, 5), 0, 0, -5);
    return b.cutAll(base, [b.label(b.cylinderZ(diameter / 2, -5.1, 0.1), "clearance")]);
  }
}

class FasteningTap extends MachineComponent {
  public function new(final spec:ThreadSpec, material:String = "steel", final shift:Float = 0) {
    super("TEST-TAP", "test tap", material, true);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final base = b.translate(b.block(20, 20, 20), 0, 0, -25);
    final tapDrill = Math.min(5, spec.majorDiameter - 0.2);
    final tap = b.thread(b.cylinderZ(tapDrill / 2, -20, -5, shift, 0), "cyl.side", spec, AxisMaximum, 15);
    return b.cutAll(base, [tap]);
  }
}

class FasteningObstacle extends MachineComponent {
  public function new(final bored:Bool) {
    super("TEST-OBSTACLE", "test obstacle", "steel", true);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final base = b.translate(b.block(20, 20, 2), 0, 0, -7);
    return bored ? b.cutAll(base, [b.label(b.cylinderZ(3.3, -7.1, -4.9), "plain")]) : base;
  }
}

class FasteningConicalTap extends MachineComponent {
  public function new(final spec:ThreadSpec) {
    super("TEST-CONE", "test cone", "steel", true);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final base = b.translate(b.block(20, 20, 20), 0, 0, -25);
    final profile = b.profile([
      Straight(Vector(0, -20), Vector(2, -20)),
      Named("wall", Straight(Vector(2, -20), Vector(2.5, -5))),
      Straight(Vector(2.5, -5), Vector(0, -5)),
      Straight(Vector(0, -5), Vector(0, -20))
    ], Plane.XZ());
    final cone = b.revolve(profile, Vector(), Vector.Z(), Math.PI * 2);
    final tap = b.thread(cone, DocumentBuilder.sweptFace(cone, "wall"), spec, AxisMaximum, 15);
    return b.cutAll(base, [tap]);
  }
}

/** Failures are checked against actual seated geometry, including rebuilt occurrences. */
class FasteningTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(a:Float, b:Float):Void check(Math.abs(a - b) < 1e-4, 'fastening expected $b, got $a');
  static function convexHull(points:Array<Vector>):Array<Vector> {
    final sorted:Array<Vector> = [];
    for (point in points) {
      var duplicate = false;
      for (existing in sorted) {
        if (Math.abs(existing.x - point.x) < 1e-8
          && Math.abs(existing.y - point.y) < 1e-8) {
          duplicate = true;
        }
      }
      if (!duplicate) sorted.push(point);
    }
    sorted.sort((a, b) -> {
      if (a.x < b.x) return -1;
      if (a.x > b.x) return 1;
      if (a.y < b.y) return -1;
      if (a.y > b.y) return 1;
      return 0;
    });
    final lower:Array<Vector> = [];
    for (point in sorted) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], point) <= 1e-10) lower.pop();
      lower.push(point);
    }
    final upper:Array<Vector> = [];
    var cursor = sorted.length - 1;
    while (cursor >= 0) {
      final point = sorted[cursor];
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], point) <= 1e-10) upper.pop();
      upper.push(point);
      cursor--;
    }
    if (lower.length > 0) lower.pop();
    if (upper.length > 0) upper.pop();
    return lower.concat(upper);
  }
  static function cross(origin:Vector, first:Vector, second:Vector):Float return (first.x
    - origin.x) * (second.y - origin.y) - (first.y - origin.y) * (second.x - origin.x);
  static function hullContainsAt(hull:Array<Float>, x:Float, y:Float, z:Float):Bool {
    if (hull == null || hull.length % 3 != 0) return false;
    final points:Array<Vector> = [];
    var lower = Math.POSITIVE_INFINITY;
    var upper = Math.NEGATIVE_INFINITY;
    for (index in 0...(hull.length / 3).toInt()) {
      final px = hull[index * 3];
      final py = hull[index * 3 + 1];
      final pz = hull[index * 3 + 2];
      if (pz < lower) lower = pz;
      if (pz > upper) upper = pz;
      points.push(Vector(px, py));
    }
    if (z < lower - 1e-8 || z > upper + 1e-8) return false;
    final polygon = convexHull(points);
    var sign = 0;
    if (polygon.length < 3) return false;
    for (index in 0...polygon.length) {
      final side = cross(polygon[index], polygon[(index + 1) % polygon.length], Vector(x, y));
      if (Math.abs(side) <= 1e-8) continue;
      final next = side > 0 ? 1 : -1;
      if (sign != 0 && sign != next) return false;
      sign = next;
    }
    return true;
  }
  static function hullsContainAt(hulls:Array<Array<Float>>, x:Float, y:Float, z:Float):Bool {
    for (hull in hulls) {
      if (hullContainsAt(hull, x, y, z)) return true;
    }
    return false;
  }
  static function error(result:FasteningsResult, code:String, validCount:Int = 0):Void {
    var found = false;
    for (item in result.diagnostics.items) {
      if (item.code == code) found = true;
    }
    check(found, 'missing diagnostic $code: ${result.diagnostics.items}');
    check(result.fastenings.length == validCount, "a failed connection never yields a fastening");
  }
  static function fixture(screw:SocketHeadCapScrew,
      tap:MachineComponent = null, clamp:MachineComponent = null):FastenedAssembly {
    final assembly = FastenedAssembly();
    assembly.addComponent("clamp", clamp ?? FasteningClamp());
    assembly.addComponent("screw", screw);
    assembly.addComponent("tap", tap ?? FasteningTap(screw.thread.mating()));
    assembly.addMate("seat", "fixed", "clamp", "head", "screw", "head");
    return assembly;
  }
  public static function main():Void run();
  static function compactPlateProxy():Void {
    final centers = [for (x in [-5.0, 5.0]) for (y in [-5.0, 5.0]) Vector(x, y)];
    final proxy = CollisionHullFacet.aroundCircularOpenings(20, 20, 0, 2, centers, 1);
    check(proxy.hulls.length <= 10, "Four openings do not retain a separate collision body for every grid cell");
    final boxes = [for (hull in proxy.hulls) {
      final bounds = [
        Math.POSITIVE_INFINITY,
        Math.POSITIVE_INFINITY,
        Math.POSITIVE_INFINITY,
        Math.NEGATIVE_INFINITY,
        Math.NEGATIVE_INFINITY,
        Math.NEGATIVE_INFINITY
      ];
      for (i in 0...(hull.length / 3).toInt()) {
        for (axis in 0...3) {
          bounds[axis] = Math.min(bounds[axis], hull[i * 3 + axis]);
          bounds[axis + 3] = Math.max(bounds[axis + 3], hull[i * 3 + axis]);
        }
      }
      bounds;
    }];
    var volume = 0.0;
    var disjoint = true;
    var footprint = true;
    for (i in 0...boxes.length) {
      final a = boxes[i];
      volume += (a[3] - a[0]) * (a[4] - a[1]) * (a[5] - a[2]);
      for (j in (i + 1)...boxes.length) {
        final b = boxes[j];
        if (Math.min(a[3],
          b[3]) > Math.max(a[0], b[0]) && Math.min(a[4], b[4]) > Math.max(a[1], b[1])) {
          disjoint = false;
        }
      }
    }
    near(volume, (20 * 20 - 4 * 2 * 2) * 2);
    check(disjoint, "Merged plate collision pieces have disjoint interiors");
    for (xi in 0...40) {
      for (yi in 0...40) {
        final x = -9.75 + xi * 0.5;
        final y = -9.75 + yi * 0.5;
        var material = true;
        for (center in centers) {
          if (Math.abs(x - center.x) < 1 && Math.abs(y - center.y) < 1) material = false;
        }
        if (hullsContainAt(proxy.hulls, x, y, 1) != material) footprint = false;
      }
    }
    check(footprint, "The compact proxy preserves solid material and every authored square opening");
  }
  public static function run():Void {
    assertions = 0;
    compactPlateProxy();
    final flange = FlangeBearingMount(DeepGrooveBearing.metric("608"));
    final found = flange.fastenings().require();
    check(found.length == 4, "flange gives four fastenings");
    final unfitted = FlangeBearingMount(DeepGrooveBearing.metric("608"), 10, false);
    check(flange.components().count(item -> item.id == "flange/bearing") == 1
      && !unfitted.components().any(item -> item.id == "flange/bearing"),
      "An unfitted housing omits the bearing while the default assembly retains it");
    final unfittedFastenings = unfitted.fastenings().require();
    check(unfittedFastenings.length == found.length, "Unfitted housing retains all CAD fastenings");
    for (i in 0...found.length) {
      check(unfittedFastenings[i].name() == found[i].name(), "Bearing fitting does not change fastening identity");
      near(unfittedFastenings[i].engagementLength, found[i].engagementLength);
    }
    final housingCollision = CollisionHullFacet.of(flange.flange.housing);
    final plateCollision = CollisionHullFacet.of(flange.plate);
    if (housingCollision == null || plateCollision == null) throw "Flange fixture needs authored collision pieces";
    check(housingCollision.hulls.length < 128 && plateCollision.hulls.length < 128,
      'Flange collision decomposition stays compact: housing ${housingCollision.hulls.length}, plate ${plateCollision.hulls.length}');
    check(!hullsContainAt(housingCollision.hulls, 0, 0, flange.flange.housing.depth / 2),
      "Flange collision pieces preserve the bearing bore");
    for (point in flange.flange.housing.boltPattern()) {
      check(!hullsContainAt(housingCollision.hulls, point.x, point.y, flange.flange.housing.depth / 2),
        "Flange collision pieces preserve a mounting clearance");
      check(!hullsContainAt(plateCollision.hulls, point.x, point.y, flange.plate.thickness - 1),
        "Plate collision pieces preserve each tapped entrance");
    }
    for (fastening in found) {
      near(fastening.engagementLength, flange.flange.screw.length - flange.flange.housing.depth);
      near(fastening.minimumEngagement, 1.5 * flange.flange.screw.diameter);
      check(fastening.threaded.member == "plate" && fastening.screw.member.indexOf("flange/screw") == 0,
        "occurrence identities survive flattening");
      check(fastening.angleWindow == null, "CAD does not invent qualified angle limits");
      check(fastening.torqueTarget == null, "Catalog guidance does not invent a joint torque target");
    }
    final shortened = FlangeBearingAssembly(DeepGrooveBearing.metric("608"));
    shortened.replaceComponent("screw1",
      SocketHeadCapScrew.metric(shortened.screw.spec.size, shortened.housing.depth + 0.5 * shortened.screw.diameter));
    shortened.addMemberConnector("housing", "mount", AssemblyFrames.axial(0, 0, 0));
    shortened.exposeConnector("mount", "housing", "mount");
    final shortMount = FastenedAssembly();
    shortMount.addComponent("plate", FlangeTappedPlate(shortened.housing, shortened.screw));
    shortMount.include("flange", shortened);
    final mount = shortMount.connector("flange/mount");
    shortMount.addMate("flange-seat", "fixed", "plate", "mount", mount.instanceId, mount.connectorName);
    error(shortMount.fastenings(), "fastening.under-engagement", 3);
    final name = found[0].name();
    flange.replaceComponent("plate", FlangeTappedPlate(flange.flange.housing, flange.flange.screw, 22, 18));
    check(flange.fastenings().require()[0].name() == name, "plate depth edit keeps face-derived fastening name");
    flange.replaceComponent("plate", FlangeTappedPlate(flange.flange.housing, flange.flange.screw, 20, 16, 2));
    final moved = flange.fastenings();
    check(moved.fastenings.length == 0, "offset holes never match by radius");
    error(moved, "fastening.no-thread");

    final six = SocketHeadCapScrew.metric("M6", 12);
    final screwCollision = CollisionHullFacet.of(six);
    if (screwCollision == null) throw "M6 screw has no authored collision envelope";
    final threadedHull = screwCollision.hulls[0];
    near(2 * Math.sqrt(threadedHull[0] * threadedHull[0] + threadedHull[1] * threadedHull[1]),
      six.thread.externalMinorDiameter());
    final basic = fixture(six);
    final one = basic.fastenings().require()[0];
    near(one.engagementLength, 7);
    near(one.minimumEngagement, 6);
    near(one.tightening.torqueNm, six.tightening().torqueNm);
    final rotated = FastenedAssembly();
    rotated.include("work",
      basic,
      AssemblyFrames.fromRotationMatrix(40, 30, 20, [0.0, 0.0, 1.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0]));
    final turned = rotated.fastenings().require()[0];
    near(turned.engagementLength, 7);
    near(turned.frame.normal.x, -1);
    near(turned.frame.origin.x, 35);
    final bolt = FastenedAssembly();
    bolt.addComponent("clamp", FasteningClamp());
    bolt.addComponent("screw", HexBolt.metric("M6", 12));
    bolt.addComponent("tap", FasteningTap(six.thread.mating()));
    bolt.addMate("seat", "fixed", "screw", "head", "clamp", "head");
    near(bolt.fastenings().require()[0].engagementLength, 7);
    near(fixture(six, FasteningConicalTap(six.thread.mating())).fastenings().require()[0].engagementLength, 7);
    error(fixture(SocketHeadCapScrew.metric("M6", 25), FasteningConicalTap(six.thread.mating())).fastenings(),
      "fastening.blind-bottom");
    for (bored in [false, true]) {
      final blocked = FastenedAssembly();
      blocked.addComponent("clamp", FasteningClamp());
      blocked.addComponent("screw", six);
      blocked.addComponent("tap", FasteningTap(six.thread.mating()), AssemblyFrames.translation(0, 0, -2));
      blocked.addComponent("intervening", FasteningObstacle(bored));
      blocked.addMate("seat", "fixed", "clamp", "head", "screw", "head");
      error(blocked.fastenings(), bored ? "fastening.no-thread" : "fastening.blocked-path");
    }
    basic.replaceComponent("screw", SocketHeadCapScrew.metric("M6", 8));
    error(basic.fastenings(), "fastening.under-engagement");
    basic.replaceComponent("screw", SocketHeadCapScrew.metric("M6", 25));
    error(basic.fastenings(), "fastening.blind-bottom");
    error(fixture(SocketHeadCapScrew.metric("M6", 40)).fastenings(), "fastening.plain-shank");
    final unspecified = fixture(six, FasteningTap(six.thread.mating(), "bronze"));
    error(unspecified.fastenings(), "fastening.engagement-material");
    final specified = unspecified.declareFastening("screw", 1);
    near(specified.fastenings().require()[0].engagementLength, 7);
    final unseated = FastenedAssembly();
    unseated.addComponent("missing", six);
    final missing = unseated.declareFastening("missing");
    error(missing.fastenings(), "fastening.missing-seat");
    error(fixture(six, null, FasteningClamp(5.5)).fastenings(), "fastening.clearance-small");
    error(fixture(six, FasteningTap(ThreadSpec("M6x0.75", 6, 0.75, {internal: true}))).fastenings(),
      "fastening.thread-mismatch");
    error(fixture(six, FasteningTap(ThreadSpec("M6", 6, 1, {hand: LeftHand, internal: true}))).fastenings(),
      "fastening.thread-mismatch");
    error(fixture(six, FasteningTap(ThreadSpec("M6", 6, 1, {starts: 2, internal: true}))).fastenings(),
      "fastening.thread-mismatch");
    error(fixture(six, FasteningTap(ThreadSpec("M5", 5, 0.8, {internal: true}))).fastenings(),
      "fastening.thread-mismatch");
    error(fixture(six,
      FasteningTap(ThreadSpec("M6", 6, 1,
      {internal: true, toleranceClass: "nominal", profile: Trapezoidal}))).fastenings(),
      "fastening.thread-mismatch");
    final aluminium = fixture(six, FasteningTap(six.thread.mating(), "aluminium 6061"));
    error(aluminium.fastenings(), "fastening.under-engagement");
    final ambiguous = fixture(six);
    ambiguous.addComponent("other", FasteningTap(six.thread.mating()));
    error(ambiguous.fastenings(), "fastening.ambiguous-thread");
    final fine = SocketHeadCapScrew.custom({
      size: "M6x0.75",
      diameter: 6,
      pitch: 0.75,
      headDiameter: 10,
      headHeight: 6,
      socketSize: 5,
      socketDepth: 3,
      threadLength: 18,
      tapDrill: 5.2,
      clearanceFine: 6.4,
      clearanceMedium: 6.6,
      clearanceCoarse: 7,
      counterboreDiameter: 11,
      counterboreDepth: 6.5
    },
      12);
    error(fixture(fine).fastenings(), "fastening.tightening-data");

    final badPolicy:Map<String, materia.machine.screwdriving.FastenedAssembly.FasteningPolicy> = [];
    badPolicy.set("screw", {minimumDiameters: null, angleWindow: null, torqueTarget: {torqueNm: 2.5, source: " "}});
    error(Fastenings.find(fixture(six), badPolicy), "fastening.torque-target");
    final nut = HexNut.metric("M6");
    // Put the nut's top bearing face on the clamp's underside; it is a through bore.
    final nutAssembly = FastenedAssembly();
    nutAssembly.addComponent("clamp", FasteningClamp());
    nutAssembly.addComponent("screw", six);
    nutAssembly.addComponent("nut", nut, AssemblyFrames.translation(0, 0, -5 - nut.height));
    nutAssembly.addMate("seat", "fixed", "clamp", "head", "screw", "head");
    var torqueTarget:materia.machine.screwdriving.Fastening.TighteningTorqueTarget = {
      torqueNm: 2.5,
      source: "test:nut-specification"
    };
    nutAssembly.declareFastening("screw",
      nut.height / six.diameter,
      {minimum: 0.1, maximum: 0.3},
      torqueTarget);
    torqueTarget = {torqueNm: 99, source: "changed-input"};
    final nutFastening = nutAssembly.fastenings().require()[0];
    near(nutFastening.engagementLength, nut.height);
    check(torqueTarget.torqueNm == 99 && nutFastening.angleWindow != null, "authored angle limits are retained");
    var angle:TighteningAngleWindow = nutFastening.angleWindow ?? throw Exception("Missing angle window");
    angle = {minimum: angle.minimum, maximum: 1};
    final rebuiltAngle:TighteningAngleWindow = nutAssembly.fastenings().require()[0].angleWindow
      ?? throw Exception("Missing angle window");
    near(rebuiltAngle.maximum, 0.3);
    var target:materia.machine.screwdriving.Fastening.TighteningTorqueTarget = nutFastening.torqueTarget
      ?? throw Exception("Missing torque target");
    check(angle.maximum == 1 && target.torqueNm == 2.5 && target.source == "test:nut-specification",
      "Joint target is detached from the authored input");
    target = {torqueNm: 77, source: "changed-result"};
    final rebuiltTarget:materia.machine.screwdriving.Fastening.TighteningTorqueTarget =
      nutAssembly.fastenings().require()[0].torqueTarget ?? throw Exception("Missing torque target");
    check(target.torqueNm == 77 && rebuiltTarget.torqueNm == 2.5 && rebuiltTarget.source == "test:nut-specification",
      "Rebuilt CAD retains the original authored joint target");
    final nema = NemaMotorMount();
    final motorFastenings = nema.fastenings().require();
    check(motorFastenings.length == 4, "NEMA has four M3 fastenings");
    for (fastening in motorFastenings) near(fastening.engagementLength, 4);
    println('Fastenings: $assertions assertions passed');
  }
}
