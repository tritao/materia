import materia.cad.modeling.Part;
import materia.cad.modeling.Polygon;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;
import materia.machine.standard.FastenerThreads;
import materia.machine.structural.LevelingFoot;
import materia.machine.structural.LevelingFootSpec;
import materia.machine.structural.LevelingFootSpec.LevelingFootCodec;

/** Migration controls use the retired solids independently of the new recipe builder. */
class LevelingFootTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:() -> Void, message:String):Void {
    var caught = "";
    try fn() catch (error:Exception) caught = '$error';
    check(caught.contains(message), 'Expected "$message", got "$caught"');
  }
  static function equivalent(label:String, spec:LevelingFootSpec, expected:Part):Void {
    final part = LevelingFoot.of(spec);
    final actual = part.geometry();
    defer {
      actual.close();
      expected.close();
    }
    check(actual.valid(), label + " valid");
    check(actual.solidCount() == 1, label + " one connected nominal body");
    final threads = materia.cad.threads.Threads.of(actual);
    switch spec {
      case Foot(_, _, thread, _, top, mount, _, _):
        check(threads.length > 0, label + " source thread reaches CAD");
        for (t in threads) {
          check(t.attribute.spec.matches(thread) && !t.attribute.spec.internal,
            label + " external thread matches source");
        }
        check(part.connector("mount").frame.z == mount && part.connector("top").frame.z == top,
          label + " mounting datum distinct from stem top");
      case Screw(thread, _, _):
        check(threads.length == 1 && threads[0].attribute.spec.matches(thread) && !threads[0].attribute.spec.internal,
          label + " screw thread identity");
      case Nut(_, _, thread):
        check(threads.length == 1 && threads[0].attribute.spec.matches(thread) && threads[0].attribute.spec.internal,
          label + " internal nut thread identity");
      case Pad(_, _), Plate(_, _, _, _):
        check(threads.length == 0, label + " clearance hardware unthreaded");
    }
    final missing = expected.subtract(actual);
    final extra = actual.subtract(expected);
    final difference = missing.volume() + extra.volume();
    missing.close();
    extra.close();
    check(difference < 1e-5, label + " zero symmetric difference: " + difference);
    final saved = LevelingFootCodec.encode(spec);
    check(LevelingFootCodec.encode(LevelingFootCodec.decode(saved)) == saved, label + " strict round trip");
    final assembly = MachineAssembly();
    assembly.addComponent("part", part);
    final copy = MachineAssembly.decode(assembly.encode(), materia.machine.structural.StructuralComponents.registry());
    check(copy.components()[0].component.values().token("part") == saved, label + " assembly source preserved");
    check(part.ratingsBasis == Assumed, label + " no supplier qualification inferred");
  }
  static function installedMillFeet():Void {
    final layout = materia.machine.milling.MillFrameLayout({
      yRailSpacing: 220,
      yRailStart: -270,
      yRailLength: 410,
      columnFront: 180,
      columnHeight: 600,
      zRailSpacing: 180,
      zRailStart: 40,
      zRailLength: 400
    },
      {footPockets: true, columnFootWidth: 440});
    final frame = BenchMillFrame.create(layout);
    frame.validate();
    final poses = frame.solvedPoses();
    final feet = frame.components().filter(row -> row.id.startsWith("levelingFoot"));
    check(feet.length == 4, "mill installs four shared feet");
    final cache = PosedParts();
    defer cache.close();
    for (row in feet) {
      final pose = poses.get(row.id);
      if (pose == null) throw 'Missing pose for ${row.id}';
      final footPose = pose;
      final floor = materia.assembly.AssemblyFrames.compose(footPose, row.component.connector("floor").frame);
      final mount = materia.assembly.AssemblyFrames.compose(footPose, row.component.connector("mount").frame);
      check(Math.abs(floor.z + 50) < 1e-6, "installed mill floor remains -50 mm");
      // The complete foot hangs from the removable roof plate's underside, which is the source steel seat.
      final seat = frame.casting.footRoof - frame.casting.footPlateThickness;
      check(Math.abs(mount.z - seat) < 1e-6, "foot mount follows its source steel seat: " + mount.z + " vs " + seat);
      final actual = cache.posed(row.component, footPose);
      // Pad on the floor, threaded stem to the roof less its end clearance, no collar.
      final casting = frame.casting;
      final padTop = -casting.footGroundClearance + casting.levelingPadHeight;
      final stemTop = casting.footRoof - casting.footStemEndClearance;
      final old = PartRecordings.evaluate(b -> b.unionAll([
        b.cylinderZ(casting.levelingPadDiameter / 2, -casting.footGroundClearance, padTop, footPose.x, footPose.y),
        b.cylinderZ(casting.levelingThread.majorDiameter / 2, padTop, stemTop, footPose.x, footPose.y)
      ]));
      defer {
        actual.close();
        old.close();
      }
      final a = actual.subtract(old);
      final b = old.subtract(actual);
      final difference = a.volume() + b.volume();
      a.close();
      b.close();
      check(difference < 1e-5, "installed foot zero symmetric difference " + row.id);
    }
  }
  public static function main():Void {
    final m16 = FastenerThreads.metric(16, 2);
    final m24 = FastenerThreads.metric(24, 3);
    equivalent("mill foot in floor frame",
      Foot(70, 20, m16, 20, 115, 90, Nominal, RoundCollar(28, 10, 90)),
      PartRecordings.evaluate(b -> b.unionAll([
        b.cylinderZ(35, 0, 20),
        b.cylinderZ(8, 20, 115),
        b.cylinderZ(14, 90, 100)
      ])));
    equivalent("hobber foot",
      Foot(100, 15, m24, 15, 232, 207, Nominal, NoCollar),
      PartRecordings.evaluate(b -> b.unionAll([
        b.cylinderZ(50, 0, 15),
        b.cylinderZ(12, 15, 232),
        b.cylinderZ(12, 39, 47)
      ])));
    equivalent("router foot",
      Foot(100, 20, FastenerThreads.metric(20, 2.5), 20, 120, 100, Nominal, NoCollar),
      PartRecordings.evaluate(b -> b.unionAll([b.cylinderZ(50, 0, 20), b.cylinderZ(10, 20, 120)])));
    for (s in [
      materia.machine.structural.TSlotExtrusion.forProfile("HFS5-2020"),
      materia.machine.structural.TSlotExtrusion.forProfile("HFS5-4040")
    ]) {
      final hardware = materia.machine.structural.TSlotTableHardware.forProfile(s);
      final thread = hardware.footSpec();
      final t = FastenerThreads.metric(thread.diameter, thread.pitch);
      equivalent("table foot " + s.designation,
        Foot(s.size, 8, t, 7, 40 + hardware.footEngagement, 40, ThreadRoot, NoCollar),
        PartRecordings.evaluate(b -> b.unionAll([
          b.cylinderZ(s.size / 2, 0, 8),
          b.cylinderZ(t.externalMinorDiameter() / 2, 7, 40 + hardware.footEngagement)
        ])));
    }
    equivalent("removable plate",
      Plate(110, 110, 15, 26),
      PartRecordings.evaluate(b -> b.cutAll(b.block(110, 110, 15), [b.cylinderZ(13, -1, 16)])));
    equivalent("support nut",
      Nut(Hexagon(36), 19, m24),
      PartRecordings.evaluate(b -> b.cutAll(b.extrude(b.polygon(Polygon.regular(6, 36)), 19),
      [b.cylinderZ(12, -1, 20)])));
    equivalent("round nut",
      Nut(Round(28), 10, m16),
      PartRecordings.evaluate(b -> b.cutAll(b.cylinderZ(14, 0, 10), [b.cylinderZ(8, -1, 11)])));
    equivalent("separate pad", Pad(70, 20), PartRecordings.evaluate(b -> b.cylinderZ(35, 0, 20)));
    equivalent("separate nominal screw", Screw(m16, 95, Nominal), PartRecordings.evaluate(b -> b.cylinderZ(8, 0, 95)));
    equivalent("separate root screw",
      Screw(m16, 95, ThreadRoot),
      PartRecordings.evaluate(b -> b.cylinderZ(m16.externalMinorDiameter() / 2, 0, 95)));
    rejects(() -> LevelingFootCodec.decode('{"version":0,"part":{}}'), "schema version");
    rejects(() -> LevelingFootCodec.decode('{"version":1,"part":{"kind":"pad","diameter":70,"height":20,"extra":1}}'),
      "fields");
    rejects(() -> LevelingFootCodec.decode('{"version":1,"part":{"kind":"pad","diameter":"70","height":20}}'),
      "finite number");
    rejects(() -> LevelingFootCodec.encode(Plate(20, 20, 5, 21)), "bearing land");
    rejects(() -> LevelingFootCodec.encode(Foot(70, 20, m16, 21, 115, 90, Nominal, NoCollar)), "meet the pad");
    rejects(() -> LevelingFootCodec.encode(Foot(70, 20, m16, 20, 115, 116, Nominal, NoCollar)), "mounting datum");
    rejects(() -> LevelingFootCodec.encode(Screw(m16.mating(), 95, Nominal)), "external thread");
    rejects(() -> LevelingFootCodec.encode(Nut(Hexagon(12), 19, m24)), "around its thread");
    rejects(() -> LevelingFootCodec.decode('{"version":"1","part":{}}'), "finite number");
    rejects(() -> LevelingFootCodec.encode(Screw(FastenerThreads.metric(1, 2), 95, Nominal)), "root diameter");
    rejects(() -> LevelingFoot(materia.machine.component.ComponentValues().setNumber("recessDepth", 160)),
      "Unknown component input");
    final registry = materia.machine.structural.StructuralComponents.registry();
    check(!registry.has("machinekit.structural.levelling-foot"), "old router recipe removed");
    check(!registry.has("machinekit.structural.leveling-seat"), "old seat recipe removed");
    check(!registry.has("machinekit.milling.leveling-foot"), "old mill recipe removed");
    installedMillFeet();
    println('LevelingFootTests: $assertions assertions passed');
  }
}
