import machinekit.standard.HexNut;
import machinekit.standard.PropertyClass;
import machinekit.standard.SocketHeadCapScrew;
import machinekit.tooling.ToolingFastenerFit as Fit;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

class ToolingFastenerFitTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-7,
    message + ": " + actual + " vs " + expected);

  static function fixtureCounterbore():Void {
    var source = SinglePocketSetup.foundation().insertLocations()[0].part.insertSpec();
    var baseHole = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue(source.holes))[0];
    var hole:materia.casting.InsertHole = {
      id: baseHole.id,
      frame: baseHole.frame,
      diameter: baseHole.diameter,
      depth: baseHole.depth,
      extent: baseHole.extent,
      thread: baseHole.thread,
      tapDrill: baseHole.tapDrill,
      threadDepth: baseHole.threadDepth,
      clearanceDiameter: baseHole.clearanceDiameter,
      counterbore: {diameter: 9, depth: 2},
      relief: baseHole.relief,
      limits: baseHole.limits
    };
    var pose = F.compose(F.translation(0, 0, -18), F.turnY(Math.PI));
    var a = new machinekit.assembly.MachineAssembly();
    var minimum = materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
    rejects(() -> machinekit.tooling.ToolingHardwareCad.fixtureScrew(a,
      "short-fixture",
      hole,
      18 + minimum,
      pose,
      F.identity()),
      "thread-engagement");
    check(a.components().length == 0, "invalid actual fixture screws add no partial assembly components");
    machinekit.tooling.ToolingHardwareCad.fixtureScrew(a,
      "source-fixture",
      hole,
      18 + materia.tooling.casting.InsertFixturePlanner.minimumInsertion(hole),
      pose,
      F.identity());
    check(a.components().length == 2,
      "actual standard screw and washer include the source counterbore insertion depth");
    var baseUnresolved = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    var unresolved:materia.casting.InsertHole = {
      id: baseUnresolved.id,
      frame: baseUnresolved.frame,
      diameter: baseUnresolved.diameter,
      depth: baseUnresolved.depth,
      extent: baseUnresolved.extent,
      thread: baseUnresolved.thread,
      tapDrill: baseUnresolved.tapDrill,
      threadDepth: null,
      clearanceDiameter: baseUnresolved.clearanceDiameter,
      counterbore: baseUnresolved.counterbore,
      relief: baseUnresolved.relief,
      limits: baseUnresolved.limits
    };
    rejects(() -> machinekit.tooling.ToolingHardwareCad.fixtureScrew(new machinekit.assembly.MachineAssembly(),
      "unresolved",
      unresolved,
      30,
      pose,
      F.identity()),
      "resolved source thread");
    var baseInvalid = F.identity();
    var invalid:materia.assembly.AssemblyRecord.AssemblyFrame = new AssemblyFrame(baseInvalid.x, baseInvalid.y,
      baseInvalid.z, baseInvalid.qx, baseInvalid.qy, baseInvalid.qz, 0);
    rejects(() -> machinekit.tooling.ToolingHardwareCad.fixtureScrew(new machinekit.assembly.MachineAssembly(),
      "invalid-frame",
      hole,
      30,
      pose,
      invalid),
      "finite position and unit rotation");
  }
  /** A fixing through a post taller than the longest standard screw is a cut stud; a shorter one stays a screw. */
  static function longFixture():Void {
    var longest = materia.tooling.casting.InsertFixturePlanner.LONGEST_FIXTURE_SCREW_MM;
    var hole = SinglePocketSetup.foundation().insertLocations()[0].part.insertSpec().holes[0], thread = hole.thread;
    if (thread == null) throw "Fixture source has no thread";
    var insertion = materia.tooling.casting.InsertFixturePlanner.minimumInsertion(hole);
    check(materia.tooling.casting.InsertFixturePlanner.fixingKind(longest) == FixtureScrew
      && machinekit.tooling.ToolingHardwareCad.purchasableFixtureLength(hole, longest) >= longest,
      "every fixing planned as a screw is one that can be bought");
    var grip = longest + 5;
    check(materia.tooling.casting.InsertFixturePlanner.fixingKind(grip + insertion) == FixtureStud,
      "a grip past the standard lengths is planned as a stud");
    var pose = F.compose(F.translation(0, 0, -grip), F.turnY(Math.PI));
    var a = new machinekit.assembly.MachineAssembly();
    machinekit.tooling.ToolingHardwareCad.fixtureStud(a, "stud", hole, grip + insertion, pose, F.identity());
    var members = a.components();
    check([for (member in members) member.id].join(",")
      == materia.tooling.casting.ToolingHardwareMembers.of("stud", FixtureStud).join(","),
      "the stud set has the members the assembly plan declares");
    var poses = a.solvedPoses(), rodPose = poses.get("stud"), nutPose = poses.get("stud-nut");
    if (rodPose == null || nutPose == null) throw "Missing stud poses";
    var rod = cast(members[0].component, machinekit.standard.ThreadedRod),
      nut = cast(members[2].component, HexNut);
    near(F.transformPoint(rodPose, 0, 0, -rod.length).z, insertion, "the stud stops at the planned insertion");
    check(rodPose.z <= F.transformPoint(nutPose, 0, 0, nut.height).z - rod.thread.pitch + 1e-9,
      "the stud passes at least one pitch through the nut");
    rejects(() -> machinekit.tooling.ToolingHardwareCad.fixtureStud(new machinekit.assembly.MachineAssembly(),
      "short-stud", hole, grip + 0.5, pose, F.identity()),
      "thread-engagement");
  }
  public static function run():Void {
    var screw = SocketHeadCapScrew.metric("M6", 50, Steel88), nut = HexNut.metric("M6");
    var origin = F.identity(), pose = F.translation(0, 0, -40);
    near(screw.threadLength, 24, "actual catalogue threaded length is shorter than the long screw");
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height, "whole nut inside threaded interval");
    Fit.requireNut(screw, origin, nut, pose, "synthetic-nut");
    pose = new AssemblyFrame(pose.x, pose.y, -28, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 2, "partial engagement at the smooth-shank transition");
    rejects(() -> Fit.requireNut(screw, origin, nut, pose, "partial-shank"), "partial-shank");
    pose = new AssemblyFrame(pose.x, pose.y, -20, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 0, "smooth shank contributes no thread engagement");
    pose = new AssemblyFrame(pose.x, pose.y, -52, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height - 2, "nut protruding beyond the tip loses engagement");
    rejects(() -> Fit.requireNut(screw, origin, nut, pose, "past-tip"), "not fully on screw thread");
    pose = new AssemblyFrame(pose.x, pose.y, -60, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 0, "disjoint threaded intervals have zero overlap");
    pose = F.compose(F.translation(0, 0, -40 + nut.height), F.turnY(Math.PI));
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height, "reversed nut has the same finite overlap");
    var common = F.compose(F.translation(200, -100, 300), F.turnY(0.6));
    near(Fit.nutOverlap(screw, common, nut, F.compose(common, pose)),
      nut.height,
      "common rigid placement preserves engagement");
    pose = F.translation(0.01, 0, -40);
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "not coaxial");
    pose = F.compose(F.translation(0, 0, -40), F.turnY(0.001));
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "not coaxial");
    pose = F.translation(0, 0, -40);
    rejects(() -> Fit.nutOverlap(screw, origin, HexNut.metric("M8"), pose), "threads do not match");
    var fine = new cadkit.threads.ThreadSpec("M6x0.75",
      6,
      0.75,
      1,
      materia.project.ThreadSpecData.ThreadHand.RightHand,
      true,
      "6H",
      materia.project.ThreadSpecData.ThreadProfile.Metric);
    var differentPitch = HexNut.custom(nut.spec, fine);
    rejects(() -> Fit.nutOverlap(screw, origin, differentPitch, pose), "threads do not match");
    var shortScrew = SocketHeadCapScrew.metric("M6", 12, Steel88);
    near(Fit.nutOverlap(shortScrew, origin, nut, F.translation(0, 0, -8)),
      nut.height,
      "short screws clip threaded length at actual screw length");
    var basePose = F.identity();
    pose = new AssemblyFrame(basePose.x, basePose.y, basePose.z, basePose.qx, basePose.qy, basePose.qz, 0);
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "finite position and unit rotation");
    fixtureCounterbore();
    longFixture();
    println('ToolingFastenerFitTests: $assertions assertions passed');
  }
}
