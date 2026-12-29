import CadKit;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.JointFasteners;
import materia.machine.assembly.JointFasteners.FastenerDerivation;
import materia.machine.assembly.JointSlip;
import materia.machine.assembly.JointSlip.JointLoad;
import materia.machine.assembly.JointSlip.SlipPin;
import materia.machine.assembly.JointSlip.SlipPoint;
import materia.machine.assembly.JointSlip.SlipScrew;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.BoltedFace.ThreadMaterial;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LinearRail;
import materia.assembly.AssemblyFrames;

private typedef Vec = {x:Float, y:Float, z:Float}

private typedef PinnedOptions = {
  ?hostDiameter:Float,
  ?coverDiameter:Float,
  ?hostDepth:Float,
  ?coverDepth:Float,
  ?fixed:Bool,
  ?drawn:Bool
}

/** A part that only states its bolted faces, for exercising `JointFasteners`. */
class FaceBlock extends MachineComponent {

  /** `thickness` > 0 gives the block a 100 x 100 body from z = `low` up, which cuts its derived holes. */
  public function new(name:String, final faces:Array<BoltedFace>, final thickness:Float = 0, final low:Float = 0) {
    super("TEST-FACE-BLOCK-" + name, "Face block " + name, "steel", true);
  }

  override public function fasteningFaces():Array<BoltedFace> return faces;
  override public function machinable():Bool return true;
  override public function hasGeometry():Bool return thickness > 0;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (!(thickness > 0)) return null;
    return b.label(b.translate(b.block(100, 100, thickness), 0, 0, low), "body");
  }
}

/** A part that only states its dowel faces, with a body (z from `low`, `thickness` thick) that cuts their reamed holes. */
class PinBlock extends MachineComponent {

  public function new(name:String, final faces:Array<PinnedFace>, final thickness:Float,
      final low:Float) {
    super("TEST-PIN-BLOCK-" + name, "Pin block " + name, "steel", true);
  }

  override public function pinnedFaces():Array<PinnedFace> return faces;
  override public function machinable():Bool return true;
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.translate(b.block(100, 100, thickness), 0, 0, low), "body");
}

/** A part that states faces but does not cut holes. */
class PlainBlock extends MachineComponent {

  public function new(final faces:Array<BoltedFace>) {
    super("TEST-PLAIN-BLOCK", "Plain block", "steel", true);
  }

  override public function fasteningFaces():Array<BoltedFace> return faces;
}

/**
 * `JointFasteners` on small assemblies with one defect each, and on their sound versions, then on the bench mill: every
 * rail and motor screw of its BOM is derived from the faces its parts declare.
 */
class JointFastenerTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'Joint fasteners: $message';
  }

  /** The cover face looks down (-Z into the cover would be up): face frames are built per case below. */
  static function square(pitch:Float):Array<BoltHole> return [for (x in [-1, 1]) for (y in [-1, 1]) {
    x: x * pitch / 2,
    y: y * pitch / 2
  }];

  static var down:Vec = {x: 0.0, y: 0.0, z: -1.0};
  static var up:Vec = {x: 0.0, y: 0.0, z: 1.0};
  static var across:Vec = {x: 1.0, y: 0.0, z: 0.0};
  static var origin:Vec = {x: 0.0, y: 0.0, z: 0.0};

  /** A host top face at z = `top` looking down into the host. */
  static function hostFace(face:(Float) -> BoltedFace, top:Float = 10):FaceBlock return FaceBlock("HOST",
    [face(top)]);

  static function frameAtTop(top:Float):materia.assembly.AssemblyRecord.AssemblyFrame return BoltedFace.frameOf({
    x: 0,
    y: 0,
    z: top
  }, down, across);

  /** A cover (bottom face at its origin, looking up into the cover) on a host with the given receiving face. */
  static function stack(receiving:BoltedFace, clamped:BoltedFace, lift:Float = 0, fixed:Bool = true):AxisBuilder {
    final builder = AxisBuilder();
    builder.place("host", FaceBlock("HOST", [receiving]), AssemblyFrames.translation(0, 0, 0));
    final cover = FaceBlock("COVER", [clamped]);
    if (fixed) builder.attach("cover", cover, AssemblyFrames.translation(0, 0, 10 + lift), "host");
    else builder.place("cover", cover, AssemblyFrames.translation(0, 0, 10 + lift));
    return builder;
  }

  static function cover(holes:Array<BoltHole>, ?size:String, grip:Float = 6, clearance:Float = 5.5,
      ?recess:materia.machine.component.BoltedFace.BoltRecess, drawn:Bool = true, washer:Bool = false):BoltedFace
    return BoltedFace.clamped("bottom", BoltedFace.frameOf(origin, up, across), holes, clearance, grip, {
      size: size,
      recess: recess,
      drawn: drawn,
      washer: washer
    });

  static function tappedHost(holes:Array<BoltHole>, size:String = "M5", depth:Float = 8, thickness:Float = 8,
      through:Bool = true):BoltedFace
    return BoltedFace.tapped("top", frameAtTop(10), holes, size, depth, thickness, {through: through});

  static function suitHost(width:Float = 100, height:Float = 100, thickness:Float = 21,
      ?material:ThreadMaterial):BoltedFace
    return BoltedFace.drilledToSuit("top", frameAtTop(10), width, height, Math.min(20, thickness), thickness,
      {material: material ?? CastIron});

  static function expect(builder:AxisBuilder, code:String, label:String):Void {
    final result = JointFasteners.derive(builder);
    check(result.codes().contains(code),
      '$label should report $code, found ${result.codes()}: ${[for (i in result.diagnostics.items) i.message].join("; ")}');
  }

  public static function main():Void run();

  static function repeatedMachiningBom():Void {
    function mount(name:String, x:Float, dx:Float = 0,
        thread:String = "M3"):materia.machine.enclosure.cover.WayCoverMount {
      final part = materia.machine.enclosure.cover.WayCoverMount("REPEATED-MOUNT-TEST", 50, 50, 14);
      part.machine([{
        name: name,
        frame: AssemblyFrames.fromRotationMatrix(dx, 25, 0, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]),
        x: x,
        y: 7.0 + dx * 1e-15,
        diameter: 2.5,
        depth: 8.0,
        kind: materia.machine.component.MountingHoles.tappedKind(thread)
      }]);
      return part;
    }
    final a = mount("first-instance", 12, 0, "M3");
    final b = mount("second-instance", 2, 10, "M3");
    final bom = materia.machine.component.Bom();
    final first = a.geometry();
    final second = b.geometry();
    final stock = materia.machine.enclosure.cover.WayCoverMount("REPEATED-MOUNT-TEST", 50, 50, 14).geometry();
    final common = first.intersect(second);
    check(Math.abs(stock.volume() - first.volume() - Math.PI * 1.25 * 1.25 * 8) < 0.01,
      "identity fixture drills a real blind bore in steel");
    check(Math.abs(first.volume() - common.volume()) < 1e-6 && Math.abs(second.volume() - common.volume()) < 1e-6,
      "different joint frames produce the same finished solid");
    common.close();
    stock.close();
    first.close();
    second.close();
    check(a.bom.fingerprint == b.bom.fingerprint,
      "same physical machining survives joint naming, frame choice and rigid-transform roundoff");
    check(a.geometryKey() != b.geometryKey(), "geometry cache preserves instance face labels");
    bom.addComponent(a);
    bom.addComponent(b);
    check(bom.lines().length == 1 && bom.lines()[0].quantity == 2, "repeated machined brackets aggregate in the BOM");
    check(a.bom.fingerprint != mount("first-instance", 13, 0, "M3").bom.fingerprint,
      "moved hole changes manufacturing revision");
    check(a.bom.fingerprint != mount("first-instance", 12, 0, "M4").bom.fingerprint,
      "thread callout changes manufacturing revision");
  }
  public static function run():Void {
    repeatedMachiningBom();
    sound();
    selection();
    machining();
    washersAndNuts();
    suitSeats();
    fit();
    defects();
    dowels();
    slip();
    mill();
    println("joint fasteners: derivation, validation and the bench mill's rail and motor screws pass");
  }

  /** A host (z -10..10) and a cover (z 10..18) located by dowels; each pin face lists its own holes. */
  static function pinned(hostHoles:Array<BoltHole>, coverHoles:Array<BoltHole>, ?options:PinnedOptions):AxisBuilder {
    final hostDiameter = options?.hostDiameter ?? 5.0;
    final coverDiameter = options?.coverDiameter ?? 5.0;
    final hostDepth = options?.hostDepth ?? 10.0;
    final coverDepth = options?.coverDepth ?? 8.0;
    final fixed = options?.fixed ?? true;
    final drawn = options?.drawn ?? false;
    final builder = AxisBuilder();
    builder.place("host", PinBlock("HOST",
      [PinnedFace("top", frameAtTop(10), hostHoles, hostDiameter, hostDepth, {drawn: drawn})], 20, -10),
      AssemblyFrames.translation(0, 0, 0));
    final cover = PinBlock("COVER", [PinnedFace("bottom", BoltedFace.frameOf(origin, up, across), coverHoles,
      coverDiameter, coverDepth, {through: true, drawn: drawn})], 8, 0);
    if (fixed) builder.attach("cover", cover, AssemblyFrames.translation(0, 0, 10), "host");
    else builder.place("cover", cover, AssemblyFrames.translation(0, 0, 10));
    return builder;
  }

  static function selection():Void {
    final builder = stack(tappedHost(square(50)), cover(square(50), "M5"));
    builder.place("uninstalled", FaceBlock("UNINSTALLED", [cover(square(50), "M5")]),
      AssemblyFrames.translation(300, 0, 0));
    final all = JointFasteners.derive(builder);
    check(all.codes().contains("fasteners.unmatched"),
      "default derivation still rejects an unmatched clamped member");
    final selected = JointFasteners.derive(builder, {clampedMembers: ["cover"]});
    selected.require();
    check(selected.joints.length == 1 && selected.count() == 4, "selected clamped members still find unselected hosts");
    check(JointFasteners.derive(builder, {clampedMembers: ["missing"]}).codes().contains("fasteners.selection"),
      "unknown selected clamped members are errors");
    check(JointFasteners.derive(builder, {clampedMembers: ["uninstalled"]}).codes().contains("fasteners.unmatched"),
      "selected unmatched faces remain errors");
    final holes:Array<BoltHole> = [{x: -20.0, y: 0.0}, {x: 20.0, y: 0.0}];
    final pins = pinned(holes, holes);
    pins.place("uninstalled",
      PinBlock("UNINSTALLED", [PinnedFace("pin", frameAtTop(10), holes, 5, 10)], 20, -10),
      AssemblyFrames.translation(300, 0, 0));
    final scopedPins = JointFasteners.derive(pins, {clampedMembers: ["cover"]});
    scopedPins.require();
    check(scopedPins.dowelCount() == 2, "scoped pins pair with unselected hosts");
    check(JointFasteners.derive(pins).codes().contains("fasteners.pin-unmatched"),
      "default derivation still checks every pin face");
    check(JointFasteners.derive(pins, {clampedMembers: ["uninstalled"]}).codes().contains("fasteners.pin-unmatched"),
      "selected unmatched pins remain errors");
  }

  static function dowels():Void {
    final two:Array<BoltHole> = [{x: -20.0, y: 0.0}, {x: 20.0, y: 0.0}];
    final result = JointFasteners.derive(pinned(two, two));
    result.require();
    check(result.dowels.length == 1 && result.dowelCount() == 2 && result.joints.length == 0,
      "two matching pinned faces are one dowelled joint of two pins");
    final joint = result.dowels[0];
    check(joint.size == "5" && joint.length == 10 && joint.item.partNumber == "ISO8734-5x10",
      'a 5 mm dowel takes the shortest standard length that engages one diameter each side: ${joint.item.partNumber}');
    check(Math.abs(joint.engagementA + joint.engagementB - joint.length) < 1e-9 && joint.engagementA >= 5 - 1e-9
      && joint.engagementB >= 5 - 1e-9, "the pin stands in both parts by a diameter or more");
    final lines = result.lines();
    check(lines.length == 1 && lines[0].quantity == 2, "the BOM line is the pin, twice");
    final hostCuts = result.machining.get("host");
    final coverCuts = result.machining.get("cover");
    if (hostCuts == null || coverCuts == null) throw "missing dowel cuts";
    check(hostCuts.length == 2 && materia.cad.parametric.HoleSpec.HoleKinds.isDowel(hostCuts[0].kind)
      && hostCuts[0].fit == "H7" && hostCuts[0].through != true, "the host is reamed blind: " + hostCuts);
    check(coverCuts.length == 2 && coverCuts[0].through == true, "the cover is reamed through");
    // Holes the parts draw are not cut again.
    final drawn = JointFasteners.derive(pinned(two, two, {drawn: true}));
    drawn.require();
    check(drawn.dowels.length == 1 && drawn.machining.get("host") == null,
      "a part that draws its dowel holes gets no derived cuts");
    // A deeper pair takes the longer pin only as far as the holes allow; 8 mm needs 16.
    final big = JointFasteners.derive(pinned(two, two, {
      hostDiameter: 8,
      coverDiameter: 8,
      hostDepth: 12,
      coverDepth: 12
    }));
    big.require();
    check(big.dowels[0].length == 16 && big.dowels[0].item.partNumber == "ISO8734-8x16",
      "an 8 mm dowel in 12 mm holes is 8 x 16: " + big.dowels[0].item.partNumber);
    // The derivation gives the machine its pins in the BOM and the cuts in the parts' geometry.
    final builder = pinned(two, two);
    builder.deriveFasteners();
    final kept = builder.derivedFasteners();
    check(kept != null && kept.dowels.length == 1, "the assembly keeps its derived dowels");
    final host = builder.components()[0].component;
    check(host.machinedCuts().length == 2, "the host machines its reamed holes");
    // Defects.
    expect(pinned(two, two, {coverDiameter: 6}), "fasteners.pin-diameter", "dowel holes of different diameters");
    expect(pinned(two, [{x: -20.0, y: 0.0}, {x: 20.0, y: 3.0}]), "fasteners.pin-pattern",
      "dowel holes that differ in one place");
    expect(pinned(two, [{x: -20.0, y: 0.0}]), "fasteners.pin-pattern", "dowel faces with different hole counts");
    expect(pinned(two, [{x: -30.0, y: 0.0}, {x: 30.0, y: 0.0}]), "fasteners.pin-unmatched",
      "dowel faces with no common hole");
    expect(pinned(two, two, {hostDepth: 4}), "fasteners.dowel-depth", "a dowel hole shallower than one diameter");
    expect(pinned(two, two, {fixed: false}), "fasteners.not-fixed", "dowelled members that are not fixed together");
  }

  /** Slip of bolted and dowelled joints (`JointSlip`): friction grip without pins, pins alone with them, declared loads checked in the derivation. */
  static function slip():Void {
    function near(actual:Float, expected:Float, tolerance:Float,
        what:String):Void check(Math.abs(actual - expected) <= tolerance, '$what: $actual, expected $expected');
    near(JointSlip.stressArea("M6"), 20.12, 0.05, "M6 stress area (ISO 898-1: 20.1)");
    near(JointSlip.stressArea("M8"), 36.6, 0.2, "M8 stress area (ISO 898-1: 36.6)");
    near(JointSlip.preload("M6", materia.machine.standard.PropertyClass.Steel129, 0.7), 13661, 30,
      "M6 12.9 at 70 % of proof");
    // The ring's four M6 on a 47.5 mm radius: mu F sum(r), no pins.
    function ring(rad:Float):Array<SlipPoint> return [for (i in 0...4) SlipPoint(0.0,
      rad * Math.cos(Math.PI / 4 + i * Math.PI / 2),
      rad * Math.sin(Math.PI / 4 + i * Math.PI / 2))];
    final screws:Array<SlipScrew> = [{
      id: "ring",
      size: "M6",
      propertyClass: materia.machine.standard.PropertyClass.Steel129,
      points: ring(47.5)
    }];
    final load:JointLoad = {label: "A axis", between: ["a", "b"], torque: {peak: 204, momentary: 369}};
    final friction = JointSlip.check(load, screws, [])[0];
    near(friction.capacity, 0.15 * 4 * 13661 * 0.0475, 3.0, "four M6 at 47.5 mm");
    check(friction.primary == "friction" && friction.pinCapacity == 0, "no pins: friction is the capacity");
    final momentaryFactor:Float = friction.momentaryFactor ?? throw Exception("Missing momentary factor");
    check(friction.peakFactor > 1.5 && momentaryFactor < 1.2 && !friction.passes,
      'friction alone passes the peak (x${friction.peakFactor}) and misses the momentary load (x$momentaryFactor)');
    // Two 8 mm pins 40 mm out, 12 mm in the weaker part: bearing (240 x 8 x 12 = 23 kN) governs the pin; the torque is the farthest pin's force over sum(r^2)/r_max.
    final pins:Array<SlipPin> = [{
      id: "pins",
      diameter: 8,
      engagement: 12,
      points: [SlipPoint(0.0, 40.0, 0.0), SlipPoint(0.0, -40.0, 0.0)]
    }];
    final pinned = JointSlip.check(load, screws, pins)[0];
    near(pinned.pinCapacity, 240 * 8 * 12 * 0.08, 1.0, "two 8 mm pins at 40 mm");
    check(pinned.primary == "pins" && pinned.capacity == pinned.pinCapacity && pinned.frictionCapacity > 0
      && pinned.passes, "with pins the pins are the capacity and friction is only reported");
    // A locating key (two ribs either side of a block's base): the lesser of its bearing (240 x 3 x 40 = 28.8 kN) and the root shear (140 x 3.5 x 40 = 19.6 kN); no torque; friction not counted.
    final keyed = JointSlip.check({label: "thrust", between: ["a", "b"], shear: {peak: 1000, momentary: 2000}}, screws,
      [], [{
        id: "seat#base",
        height: 3,
        length: 40,
        thickness: 3.5
      }])[0];
    near(keyed.keyCapacity, 140 * 3.5 * 40, 1.0, "a key's root shear");
    check(keyed.primary == "key" && keyed.capacity == keyed.keyCapacity && keyed.pinCapacity == 0,
      "with a key the key is the capacity and friction is only reported");
    check(JointSlip.check(load, screws, [], [{id: "k", height: 3, length: 40, thickness: 3.5}])[0].primary
      == "friction", "a key carries no torque");
    check(JointSlip.check({label: "thrust", between: ["a", "b"], shear: {peak: 1000}}, screws, pins, [{
      id: "k",
      height: 3,
      length: 40,
      thickness: 3.5
    }])[0].primary == "pins+key", "pins and a key add");
    // A shear is mu F n, and the pins share it equally.
    final shear = JointSlip.check({label: "thrust", between: ["a", "b"], shear: {peak: 1000}}, screws, [])[0];
    near(shear.capacity, 0.15 * 4 * 13661, 5.0, "shear by friction");
    near(JointSlip.check({label: "thrust", between: ["a", "b"], shear: {peak: 1000}, friction: 0.12}, screws,
      [])[0].capacity, 0.12 * 4 * 13661, 5.0, "a declared friction coefficient");
    // In an assembly: four M5 12.9 on a square of 50 mm clamp 4 x 0.15 x 9627 N = 5776 N against sliding.
    function loaded(peak:Float, momentary:Null<Float>, between:Array<String>):FastenerDerivation
      return JointFasteners.derive(stack(tappedHost(square(50)), cover(square(50))), {loads: [{
        label: "load",
        between: between,
        shear: {peak: peak, momentary: momentary}
      }]});
    final sound = loaded(3000, 4000, ["cover", "host"]);
    sound.require();
    check(sound.slips.length == 1 && sound.slips[0].passes && Math.abs(sound.slips[0].capacity - 5776) < 20,
      'the declared load is checked: ${sound.slips[0].capacity}');
    check(loaded(4000, null, ["host", "cover"]).codes().contains("fasteners.slip"),
      "a peak load of 4000 N on 5776 N of friction (x1.44) is a finding");
    check(loaded(3000, 5000, ["host", "cover"]).codes().contains("fasteners.slip"),
      "a momentary 5000 N on 5776 N (x1.16) is a finding");
    check(loaded(1000, null, ["host", "nowhere"]).codes().contains("fasteners.slip"),
      "a load between members that share no joint is a finding");
  }

  static function sound():Void {
    // A tapped host: the pattern is the host's, the screw the shortest standard one that engages one diameter.
    final tapped = JointFasteners.derive(stack(tappedHost(square(50)), cover(square(50))));
    tapped.require();
    check(tapped.joints.length == 1 && tapped.count() == 4, "a tapped four-hole joint is one joint of four screws");
    final joint = tapped.joints[0];
    check(joint.size == "M5" && joint.length == 12 && Math.abs(joint.engagement - 6) < 1e-9,
      'M5 on grip 6 is x12, got ${joint.size}x${joint.length}');
    check(!joint.drilledToSuit && joint.item.partNumber == "ISO4762-M5x12",
      "the line is the 12.9 catalogue screw " + joint.item.partNumber);
    // A host drilled to suit in cast iron: 1.5 diameters, so a longer screw, and the host gets its holes.
    final suit = JointFasteners.derive(stack(suitHost(), cover(square(50), "M5")));
    suit.require();
    final drilled = suit.joints[0];
    check(drilled.length == 16 && drilled.drilledToSuit && drilled.hostHoles.length == 4,
      'cast iron takes M5x16, got ${drilled.length}');
    check(Math.abs(drilled.tapDrill - 4.2) < 1e-9 && drilled.drillDepth > drilled.threadDepth
      && drilled.threadDepth >= drilled.engagement, "the host drilling clears the thread");
    final lines = suit.lines();
    check(lines.length == 1 && lines[0].quantity == 4, "the joint is one purchase line of four");
    // The bolt sizes meet: the size comes from either side.
    JointFasteners.derive(stack(tappedHost(square(50)), cover(square(50), "M5"))).require();
    // A property class is carried into the part number.
    final strong = JointFasteners.derive(stack(tappedHost(square(50)), cover(square(50))),
      {propertyClass: materia.machine.standard.PropertyClass.Steel88});
    check(strong.joints[0].item.partNumber == "ISO4762-M5x12-8.8",
      "the class is in the part number: " + strong.joints[0].item.partNumber);
  }

  /** The derived holes are cut into the parts: the host's tap-drill holes, and the cover's clearance holes and counterbores. */
  static function machining():Void {
    final builder = AxisBuilder();
    final host = FaceBlock("HOST", [suitHost()], 21, -11);
    final recess = {diameter: 9.0, depth: 5.0};
    final plate = FaceBlock("COVER", [cover(square(50), "M5", 6, 5.5, recess, false)], 11, 0);
    builder.place("host", host, AssemblyFrames.translation(0, 0, 0));
    builder.attach("cover", plate, AssemblyFrames.translation(0, 0, 10), "host");
    final before = [host.geometryKey(), plate.geometryKey()];
    final solidHost = host.geometry();
    final solidPlate = plate.geometry();
    final hostVolume = solidHost.volume();
    final plateVolume = solidPlate.volume();
    solidHost.close();
    solidPlate.close();
    final derivation = builder.deriveFasteners();
    final joint = derivation.joints[0];
    check(host.geometryKey() != before[0] && plate.geometryKey() != before[1],
      "machining changes the geometry key, so a cache cannot serve the undrilled solid");
    final drilled = host.geometry();
    final counterbored = plate.geometry();
    final tap = 4 * Math.PI * Math.pow(joint.tapDrill / 2, 2) * joint.drillDepth;
    check(Math.abs((hostVolume - drilled.volume()) - tap) < 0.01 * tap,
      'the host loses ${hostVolume - drilled.volume()} mm3, the four tap-drill holes are $tap');
    final clearance = 4 * (Math.PI * Math.pow(5.5 / 2, 2) * 6 + Math.PI * Math.pow(4.5, 2) * 5);
    check(Math.abs((plateVolume - counterbored.volume()) - clearance) < 0.01 * clearance,
      'the cover loses ${plateVolume - counterbored.volume()} mm3, the holes and counterbores are $clearance');
    // The derived cuts name the faces they leave: strong, unique, and under the joint's hole ids.
    for (pair in [
      {part: drilled, role: "tap"},
      {part: counterbored, role: "clearance"},
      {part: counterbored, role: "counterbore"}
    ]) {
      final names = pair.part.shape.elementNames(CadKit.ShapeKind.Face);
      final seen:Map<String, Bool> = [];
      var found = 0;
      for (name in names) {
        check(materia.cad.ElementNames.isStrong(name) && !seen.exists(name),
          'a derived hole face is named strongly and uniquely: $name');
        seen.set(name, true);
        if (name.contains(JointFasteners.cutName(joint.id, 1, pair.role) + ":")
          || name.contains(JointFasteners.cutName(joint.id, 2, pair.role) + ":")) {
          found++;
        }
      }
      check(found >= 2, 'the ${pair.role} holes of ${joint.id} are named by hole: $found faces of ${names.length}');
    }
    drilled.close();
    counterbored.close();
    // A part that does not cut derived holes is refused as a host drilled to suit.
    final plain = AxisBuilder();
    plain.place("host", PlainBlock([suitHost()]), AssemblyFrames.translation(0, 0, 0));
    plain.attach("cover", FaceBlock("COVER", [cover(square(50), "M5")]), AssemblyFrames.translation(0, 0, 10),
      "host");
    expect(plain, "fasteners.machining", "a host that cannot be cut");
  }

  /** A plate with clearance holes and a nut: the washers and the nut come from the derivation, and set the length. */
  static function washersAndNuts():Void {
    final plate = BoltedFace.through("top", frameAtTop(10), square(50), 5.5, 10);
    final builder = stack(plate, cover(square(50), "M5", 6, 5.5, null, true, true));
    final derived = JointFasteners.derive(builder);
    derived.require();
    final joint = derived.joints[0];
    // 6 grip + 1 washer + 10 plate + 1 washer + 4.7 nut + 2 pitches (1.6) = 24.3: the next standard length is 25.
    check(joint.nutted && joint.length == 25 && Math.abs(joint.stack - 18) < 1e-9,
      'a bolt through a plate: x${joint.length}, stack ${joint.stack}');
    final counts = Map<String, Int>();
    for (line in derived.lines()) counts.set(line.item.partNumber, line.quantity);
    check(counts.get("ISO4762-M5x25") == 4 && counts.get("ISO7089-M5") == 8 && counts.get("ISO4032-M5") == 4,
      'bolt lines: ${[for (k in counts.keys()) k + "=" + counts.get(k)]}');
    // The nut side is a plate too: its holes must pass the screw.
    expect(stack(BoltedFace.through("top", frameAtTop(10), square(50), 4.0, 10), cover(square(50), "M5")),
      "fasteners.clearance", "4 mm holes in the plate");
    expect(stack(BoltedFace.through("top", frameAtTop(10), square(40), 5.5, 10), cover(square(50), "M5")),
      "fasteners.pattern", "a plate drilled on another pitch");
    // A washer under the head lifts it: it must still fit the recess.
    expect(stack(tappedHost(square(50)), cover(square(50), null, 6, 5.5, {diameter: 9.0, depth: 5.5}, true, true)),
      "fasteners.head-clearance", "an M5 head on a washer (5.0 + 1.0) in a 5.5 mm recess");
    final washed = JointFasteners.derive(stack(tappedHost(square(50)),
      cover(square(50), null, 6, 5.5, null, true, true)));
    washed.require();
    check(washed.joints[0].length == 12 && washed.joints[0].extras.length == 1 && washed.joints[0].extras[0].count == 4,
      'a washer under the head: x${washed.joints[0].length}');
  }

  /** A clamped footprint drilled to suit takes the pattern of each tapped block face under it. */
  static function suitSeats():Void {
    function seat(width:Float, height:Float):BoltedFace
      return BoltedFace.clampedToSuit("seat", BoltedFace.frameOf(origin, up, across), width, height, 5.5, 6,
        {size: "M5"});
    function two(footprint:BoltedFace, tapped:Array<BoltedFace>):AxisBuilder {
      final builder = AxisBuilder();
      builder.place("cover", FaceBlock("COVER", [footprint], 6, 0), AssemblyFrames.translation(0, 0, 10));
      var index = 0;
      for (face in tapped) {
        builder.attach("host" + index, FaceBlock("HOST" + index, [face], 8, 2),
          AssemblyFrames.translation(index * 70, 0, 0), "cover");
        index++;
      }
      return builder;
    }
    function tappedAt(x:Float):BoltedFace
      return BoltedFace.tapped("top", frameAtTop(10), square(30), "M5", 8, 8, {through: true});
    // One 200 x 60 seat takes two blocks, each with its own four holes; the pattern comes from the blocks.
    final good = JointFasteners.derive(two(seat(200, 60), [tappedAt(0), tappedAt(70)]));
    good.require();
    check(good.joints.length == 2 && good.count() == 8,
      "a footprint pairs with both blocks: " + good.joints.length + " joints");
    final cuts = good.machining.get("cover");
    check(cuts != null && cuts.length == 8, "the seat is cut by the derivation");
    // A hole close to the footprint's edge, and a footprint with no block under it.
    check(JointFasteners.derive(two(seat(200, 34), [tappedAt(0), tappedAt(70)])).codes().contains("fasteners.edge"),
      "a hole 2 mm from the footprint's edge");
    check(JointFasteners.derive(two(seat(200, 60), [])).codes().contains("fasteners.unmatched"),
      "a footprint with no block under it");
    final both = AxisBuilder();
    both.place("cover", FaceBlock("COVER", [seat(60, 60)], 6, 0), AssemblyFrames.translation(0, 0, 10));
    both.place("host",
      FaceBlock("HOST", [BoltedFace.drilledToSuit("top", frameAtTop(10), 60, 60, 8, 8, {material: CastIron})],
      8, 2), AssemblyFrames.translation(0, 0, 0));
    check(JointFasteners.derive(both).codes().contains("fasteners.suit"),
      "two footprints: neither knows the pattern");
  }

  /** The derived fasteners fit: the holes exist in the solids, the heads stand clear and a driver reaches them. */
  static function fit():Void {
    // A cover (z 0..6 over the host top) bolted down with M5: the host is drilled, the cover's holes are drawn only if cut.
    function fitting(cap:Float, washer:Bool = false, lidAt:Null<Float> = null, lidFixed:Bool = true,
        drawn:Bool = false):AxisBuilder {
      final builder = AxisBuilder();
      builder.place("host", FaceBlock("HOST", [suitHost()], 21, -11), AssemblyFrames.translation(0, 0, 0));
      builder.attach("cover", FaceBlock("COVER", [cover(square(50), "M5", 6, 5.5, null, drawn, washer)], 6, 0),
        AssemblyFrames.translation(0, 0, 10), "host");
      if (lidAt != null) {
        final lid = FaceBlock("LID", [], 4, 0);
        if (lidFixed) builder.attach("lid", lid, AssemblyFrames.translation(0, 0, 10 + lidAt), "cover");
        else builder.place("lid", lid, AssemblyFrames.translation(0, 0, 10 + lidAt));
      }
      builder.deriveFasteners();
      return builder;
    }
    function codes(builder:AxisBuilder,
        ?fittedBefore:Array<materia.machine.assembly.AssemblyIntegrity.FastenerFitOrder>):Array<String> {
      final report = materia.machine.assembly.AssemblyIntegrity.check(builder,
        {fasteners: true, fittedBefore: fittedBefore});
      return [for (item in report.diagnostics.items) if (item.code.startsWith("fasteners.")) item.code];
    }
    check(codes(fitting(0)).length == 0, "bolted down with its holes cut, a clear cover fits: " + codes(fitting(0)));
    // The M5 head stands 5 mm proud of a 6 mm cover (z 6..11): a lid 8 mm above the cover (z 8) sits on it.
    check(codes(fitting(0, false, 8)).contains("fasteners.head-clearance"),
      "a lid on the heads is reported: " + codes(fitting(0, false, 8)));
    // A lid 40 mm up clears the head and the 25 mm driver reach (to z 36), and one fixed at 30 mm blocks the driver only.
    check(codes(fitting(0, false, 40)).length == 0, "a lid clear of head and driver: " + codes(fitting(0, false, 40)));
    check(codes(fitting(0, false, 30)).contains("fasteners.access")
      && !codes(fitting(0, false, 30)).contains("fasteners.head-clearance"),
      "a lid in the driver's way is an access finding: " + codes(fitting(0, false, 30)));
    // The same lid, not held with the cover (it could be moved away), is not in the way.
    check(codes(fitting(0, false, 30, false)).length == 0,
      "a separate body is no obstacle to the driver: " + codes(fitting(0, false, 30, false)));
    // The same lid fixed with the cover but installed after the cover's screws are fitted: the driver reaches them first. Per fastener: the lid still
    // counts for the holes and heads (a lid on the heads is an error whatever the order), and it cannot be installed after a joint it belongs to.
    check(codes(fitting(0, false, 30), [{member: "lid", fastened: ["cover"]}]).length == 0,
      "a lid installed after the screws is no obstacle: " + codes(fitting(0, false, 30), [{
        member: "lid",
        fastened: ["cover"]
      }]));
    check(codes(fitting(0, false, 30), [{member: "lid", fastened: ["host"]}]).length == 0,
      "the rule names either member of the joint");
    check(codes(fitting(0, false, 30), [{member: "lid", fastened: ["elsewhere"]}]).contains("fasteners.access"),
      "an order that does not name the joint's members changes nothing");
    check(codes(fitting(0, false, 8), [{member: "lid", fastened: ["cover"]}]).contains("fasteners.head-clearance"),
      "an installed lid still stands on the heads");
    check(codes(fitting(0), [{member: "cover", fastened: ["cover"]}]).contains("fasteners.order"),
      "a part cannot be installed after its own joint");
    check(codes(fitting(0, false, 30), [{member: "li", fastened: ["cover"]}]).contains("fasteners.access"),
      "a member name is exact");
    // A cover whose holes are declared drawn but are not: the shank meets its material.
    check(codes(fitting(0, false, null, true, true)).contains("fasteners.hole"),
      "undrawn holes in a cover are reported: " + codes(fitting(0, false, null, true, true)));
  }

  static function defects():Void {
    // Missing data.
    expect(stack(suitHost(), cover(square(50)), 2), "fasteners.unmatched", "a cover 2 mm off its host");
    expect(stack(BoltedFace.drilledToSuit("top", frameAtTop(10), 100, 100, 20, 21, {material: CastIron}),
      cover(square(50), null)),
      "fasteners.size", "no side names the size");
    expect(stack(suitHost(), cover(square(50), "M7")), "fasteners.size", "a size the catalogue lacks");
    final lonely = AxisBuilder();
    lonely.place("cover", FaceBlock("LONELY", [cover(square(50), "M5")]), AssemblyFrames.translation(0, 0, 0));
    expect(lonely, "fasteners.unmatched", "a clamped face with nothing to thread into");
    var threw = false;
    try BoltedFace.clamped("x", AssemblyFrames.identity(), [], 5.5, 6) catch (_:Exception) threw = true;
    check(threw, "a clamped face with no holes is refused");
    // Incompatible patterns.
    expect(stack(tappedHost(square(50)), cover(square(40))), "fasteners.pattern", "holes on a different pitch");
    expect(stack(tappedHost(square(50)), cover([
      {x: 25.0, y: 25.0},
      {x: -25.0, y: 25.0},
      {x: 25.0, y: -25.0},
      {x: -25.0, y: -20.0}
    ])), "fasteners.pattern", "one hole 5 mm off");
    expect(stack(tappedHost(square(50), "M6", 8, 8), cover(square(50), "M5")), "fasteners.thread",
      "M5 holes over an M6 thread");
    expect(stack(suitHost(60, 60), cover(square(50), "M5")), "fasteners.edge", "holes too near the edge of the seat");
    // A bore under part of the seat: the wall is checked where the holes are.
    final bored = BoltedFace.drilledToSuit("top", frameAtTop(10), 100, 100, 20, 21, {
      material: CastIron,
      thicknessAt: (u, _) -> u < 0 ? 8.0 : 21.0
    });
    expect(stack(bored, cover(square(50), "M5")), "fasteners.back-wall", "holes over a bore that leaves 8 mm");
    JointFasteners.derive(stack(bored, cover([{x: 25.0, y: 0.0}, {x: 40.0, y: 0.0}], "M5"))).require();
    // Grip and engagement.
    expect(stack(BoltedFace.tapped("top", frameAtTop(10), square(50), "M5", 3, 8), cover(square(50))),
      "fasteners.engagement", "a blind thread 3 mm deep");
    expect(stack(suitHost(100, 100, 12), cover(square(50), "M5")), "fasteners.back-wall",
      "a 12 mm wall tapped to suit");
    expect(stack(tappedHost(square(50)), cover(square(50), null, 400)), "fasteners.length",
      "a grip beyond every standard length");
    expect(stack(tappedHost(square(50)), cover(square(50), null, 6, 4.0)), "fasteners.clearance",
      "4 mm holes for an M5");
    // Head clearance.
    expect(stack(tappedHost(square(50)), cover(square(50), null, 6, 5.5, {diameter: 7.0, depth: 6.0})),
      "fasteners.head-clearance", "an M5 head (8.5) in a 7 mm recess");
    expect(stack(tappedHost(square(50)), cover(square(50), null, 6, 5.5, {diameter: 9.0, depth: 4.0})),
      "fasteners.head-clearance", "an M5 head (5) in a 4 mm deep recess");
    JointFasteners.derive(stack(tappedHost(square(50)),
      cover(square(50), null, 6, 5.5, {diameter: 9.0, depth: 5.0}))).require();
    // Held together by fixed mates.
    expect(stack(tappedHost(square(50)), cover(square(50)), 0, false), "fasteners.not-fixed",
      "members with no fixed mate");
    // Duplicate counting: two covers on the same tapped holes, and one declared twice.
    final twin = stack(tappedHost(square(50)), cover(square(50)));
    twin.attach("cover2", FaceBlock("COVER2", [cover(square(50))]), AssemblyFrames.translation(0, 0, 10), "host");
    expect(twin, "fasteners.duplicate", "two covers on the same tapped holes");
    final coincident = stack(suitHost(), cover(square(50), "M5"));
    coincident.attach("cover2", FaceBlock("COVER2", [cover(square(50), "M5")]),
      AssemblyFrames.translation(0, 0, 10), "host");
    expect(coincident, "fasteners.duplicate", "two covers deriving the same hole of a seat");
    final crowded = stack(suitHost(), cover(square(50), "M5"));
    crowded.attach("cover2", FaceBlock("COVER2", [cover([{x: 26.0, y: 25.0}], "M5")]),
      AssemblyFrames.translation(0, 0, 10), "host");
    expect(crowded, "fasteners.spacing", "a hole derived 1 mm from another");
    // Two receiving faces in one plane (an insert's M5 and M6 holes): the cover's pattern picks the one it lands on.
    final plane = AxisBuilder();
    plane.place("host", FaceBlock("HOST", [
      tappedHost(square(50)),
      BoltedFace.tapped("top6", frameAtTop(10), [{x: 0.0, y: 0.0}, {x: 30.0, y: 0.0}], "M6", 8, 8, {through: true})
    ]),
      AssemblyFrames.translation(0, 0, 0));
    plane.attach("cover", FaceBlock("COVER", [cover(square(50))]), AssemblyFrames.translation(0, 0, 10), "host");
    JointFasteners.derive(plane).require();
    // The close holes of one catalogue pattern (M6 holes 13 mm apart) are the part's, not a crowding by two joints.
    JointFasteners.derive(stack(suitHost(), cover([{x: 20.0, y: 0.0}, {x: 20.0, y: 13.0}], "M6", 6, 6.6))).require();
    final twice = stack(tappedHost(square(50)), cover(square(50)));
    twice.deriveFasteners();
    var again = false;
    try twice.deriveFasteners() catch (_:Exception) again = true;
    check(again, "deriving a second time must not count the screws twice");
  }

  static function mill():Void {
    final machine = BenchMill();
    final derivation = machine.derivedFasteners();
    if (derivation == null) throw "Joint fasteners: the bench mill derives its fasteners";
    var railHoles = 0;
    for (entry in machine.components()) {
      if ((entry.component is LinearRail)) {
        final rail = cast(entry.component, LinearRail);
        railHoles += rail.holePositions.length;
      }
    }
    // Every carriage block is bolted by its four top threads from the casting it carries, with the same M4 x 16.
    var blocks = 0;
    for (entry in machine.components()) {
      if ((entry.component is materia.machine.motion.LinearRailBlock)) blocks++;
    }
    check(blocks == 12, "the mill has twelve carriage blocks, got " + blocks);
    final count = Map<String, Int>();
    for (line in derivation.lines()) count.set(line.item.partNumber, line.quantity);
    check(count.get("ISO4762-M4x16") == railHoles + 4 * blocks && railHoles > 0,
      'M4x16 screws must be the rail holes $railHoles and four per block ($blocks), got ${count.get("ISO4762-M4x16")}');
    check(count.get("ISO4762-M5x12") == 24 && count.get("ISO4762-M6x12") == 4 && count.get("ISO4762-M5x10") == 56,
      'motor and cover flange screws: ${[for (k in count.keys()) k + "=" + count.get(k)]}');
    var total = 0;
    for (value in count) total += value;
    // The three ball nuts (six flange bolts each) are bolted through their adapter plates with a washer and a nut.
    check(count.get("ISO4762-M5x30") == 18 && count.get("ISO7089-M5") == 90 && count.get("ISO4032-M5") == 18,
      'nut flange bolts: ${[for (k in count.keys()) k + "=" + count.get(k)]}');
    final feet = [for (joint in derivation.joints) if (joint.clampedFace == "foot") joint];
    var footScrews = 0;
    for (joint in feet) footScrews += joint.count;
    // Every screw support is bolted down by its feet: the Y and X supports to their stands and bridges, the Z supports to the steel bosses cast into the column.
    check(feet.length == 6 && footScrews == 18, 'six supports are bolted: ${feet.length} joints, $footScrews screws');
    for (joint in feet) {
      check(joint.drilledToSuit && joint.size == "M5"
        && joint.engagement >= joint.minEngagement - 1e-9, 'support joint ${joint.id}: ${joint.size} x${joint.length}');
    }
    // The six covers add twelve flange joints: 72 screws and 72 head washers, measured before making them standard.
    final flangeJoints =
      [for (joint in derivation.joints) if (joint.clampedMember.startsWith("cover")) joint];
    var flangeScrews = 0;
    for (joint in flangeJoints) flangeScrews += joint.count;
    check(flangeJoints.length == 12 && flangeScrews == 72,
      'cover flange joints: ${flangeJoints.length}, screws: $flangeScrews');
    final mounts = [for (joint in derivation.joints) if (joint.clampedMember.startsWith("wall")
      || joint.clampedMember.startsWith("carrier")) joint];
    var mountScrews = 0;
    for (joint in mounts) mountScrews += joint.count;
    check(mounts.length == 9 && mountScrews == 16 && derivation.dowels.length == 8 && derivation.dowelCount() == 16,
      "all eight cover mounts have two derived screws and two dowels");
    check(count.get("ISO4762-M5x25") == 12 && count.get("ISO4762-M5x20") == 4 && count.get("ISO8734-4x8") == 16,
      "cover mount screws and dowels follow their actual grip and host material");
    check(total == railHoles + 4 * blocks + footScrews + 12 + 18 + 18 + 18 + 2 * flangeScrews + mountScrews
      + derivation.dowelCount(), 'derived screws, washers, nuts and dowels only: $total');
    final rails = [for (joint in derivation.joints) if (joint.drilledToSuit && joint.clampedFace == "base") joint];
    final blockJoints = [for (joint in derivation.joints) if (joint.clampedFace == "blockLeft"
      || joint.clampedFace == "blockRight") joint];
    check(blockJoints.length == blocks, "one joint per block, got " + blockJoints.length);
    for (joint in blockJoints) {
      check(joint.length == 16 && joint.grip == 12
        && joint.engagement >= joint.minEngagement - 1e-9
        && joint.count == 4 && !joint.drilledToSuit,
        'block joint ${joint.id}: x${joint.length}, grip ${joint.grip}, engagement ${joint.engagement}');
    }
    check(rails.length == 6, "six rails are bolted to cast pads, got " + rails.length);
    // The derived fasteners fit the mill's solids: holes cut, heads and drivers clear.
    final started = std.time.Clock.unixTime();
    final fit = materia.machine.assembly.AssemblyIntegrity.fasteners(machine, {
      fasteners: true,
      removable: machine.workholdingMembers(),
      fittedBefore: machine.coverInstallationOrder()
    });
    println('bench mill fastener fit: ${fit.errors().length} findings in ${Math.round(std.time.Clock.unixTime() - started)} s');
    for (item in fit.errors()) println("  " + item.code + ": " + item.message);
    // Lead ruling 2026-11-07: run the new made-part edge rule on every machine,
    // but report other examples without changing their hardware in this session.
    // Preserve the pre-existing holes/head/driver regression gate independently.
    final otherFitErrors = fit.errors().filter(item -> item.code != "fasteners.edge-support");
    final edgeFindings = fit.diagnostics.items.filter(item -> item.code == "fasteners.edge-support");
    println('unmodified bench-mill made-part edge findings (reported separately): ${edgeFindings.length}');
    check(otherFitErrors.length == 0,
      'the mill holes, heads and driver corridors fit: ${[for (item in otherFitErrors) item.message].join("; ")}');
    // The steel bosses cast into the column fill the pockets cut for them: no volume shared with the casting, and the support's foot on the boss.
    final poses = machine.solvedPoses();
    final posed = materia.machine.assembly.PosedParts();
    final parts = Map<String, MachineComponent>();
    for (entry in machine.components()) parts.set(entry.id, entry.component);
    for (end in 0...2) {
      final boss = 'screwZStand$end';
      final bossPart = parts.get(boss);
      final bossPose = poses.get(boss);
      final columnPart = parts.get("column");
      final columnPose = poses.get("column");
      if (bossPart == null || bossPose == null || columnPart == null || columnPose == null)
        throw 'missing $boss or column';
      final shared = posed.overlap(bossPart, bossPose, columnPart, columnPose);
      check(shared < 1e-3, 'the Z boss $end shares ${shared} mm3 with the column casting');
      check(machine.column.bosses.length == 2 && bossPart.fasteningFaces().length == 1,
        "each Z support has one boss with one tapped foot face");
    }
    posed.close();
    println('bench mill: ${derivation.joints.length} joints, ${derivation.count()} screws (${railHoles} rail, ${4 * blocks} block, ${footScrews} support, 12 motor, 18 nut flange, $flangeScrews cover flange, $mountScrews cover mount), ${derivation.dowelCount()} dowels, '
      + [for (k in count.keys()) k + " x" + count.get(k)].join(", "));
    // The drilled seats are in the castings' solids: one tap-drill hole per rail screw, none anywhere else.
    var cut = 0;
    for (entry in machine.components()) {
      final cuts = entry.component.machinedCuts();
      if (cuts.length > 0) {
        check((entry.component is materia.machine.milling.MillCasting)
          || entry.id.startsWith("screwXNearBridge") || entry.id.startsWith("screwXFarBridge")
          || entry.id.startsWith("screwYStand") || entry.id.startsWith("screwZStand")
          || (entry.component is materia.machine.enclosure.cover.WayCoverMount)
          || (entry.component is materia.machine.enclosure.cover.WayCoverSection),
          entry.id + " is machined but is not a casting, support stand or cover part");
      }
      for (hole in cuts) cut += hole.recess == null ? 1 : 2;
    }
    // Each block screw cuts its clearance hole and its counterbored pocket into the casting it is bolted through.
    check(cut
      == railHoles + 2 * 4 * blocks + footScrews + 2 * flangeScrews + 2 * mountScrews + 2 * derivation.dowelCount(),
      'every rail hole is tapped, every block screw has a hole and pocket, every cover flange/mount screw and dowel cuts both faces: $cut cuts');
    for (joint in rails) {
      check(joint.length == 16 && joint.engagement >= joint.minEngagement - 1e-9,
        'rail joint ${joint.id}: x${joint.length} engages ${joint.engagement} of ${joint.minEngagement}');
    }

    // Recipe-backed hosts and purchased flanges keep their actual machining when an enclosing assembly takes a snapshot.
    final nested = MachineAssembly();
    nested.include("mill", machine, AssemblyFrames.translation(73, -21, 41));
    for (saved in [{assembly: machine.snapshot(), prefix: ""}, {assembly: nested, prefix: "mill/"}]) {
      final copyParts = Map<String, MachineComponent>();
      for (entry in saved.assembly.components()) copyParts.set(entry.id, entry.component);
      for (entry in machine.components()) {
        if (entry.component.componentType() != null
          && entry.component.machinedCuts().length > 0) {
          final copiedEntry = copyParts.get(saved.prefix + entry.id);
          if (copiedEntry == null) throw 'missing copied entry ${saved.prefix + entry.id}';
          check(copiedEntry.machinedCuts().length == entry.component.machinedCuts().length,
            saved.prefix + entry.id + " preserves its derived hole table");
        }
      }
      for (id in ["base", "head", "coverYFront-fixed"]) {
        final original = parts.get(id);
        final copied = copyParts.get(saved.prefix + id);
        if (original == null || copied == null) throw 'missing $id';
        final originalBom = original.bom;
        final copiedBom = copied.bom;
        check(originalBom.fingerprint == copiedBom.fingerprint, saved.prefix + id + " preserves its machined revision");
        final sourceSolid = original.geometry();
        final copySolid = copied.geometry();
        final missing = sourceSolid.subtract(copySolid);
        final added = copySolid.subtract(sourceSolid);
        final difference = missing.shape.volume() + added.shape.volume();
        missing.close();
        added.close();
        sourceSolid.close();
        copySolid.close();
        check(difference < 0.01, saved.prefix + id + ' preserves the drilled solid: $difference mm3 difference');
      }
    }
  }
}
