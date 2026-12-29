import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.standard.HexNut;
import materia.machine.standard.PropertyClass;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.tooling.ToolingFastenerFit as Fit;

class ToolingFastenerFitTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-7,
    message + ": " + actual + " vs " + expected);

  static function fixtureCounterbore():Void {
    final source = SinglePocketSetup.foundation().insertLocations()[0].part.insertSpec();
    final baseHole = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue(source.holes))[0];
    final hole:materia.casting.InsertHole = {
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
    final pose = F.compose(F.translation(0, 0, -18), F.turnY(Math.PI));
    final a = materia.machine.assembly.MachineAssembly();
    final minimum = materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
    rejects(() -> materia.machine.tooling.ToolingHardwareCad.fixtureScrew(a,
      "short-fixture",
      hole,
      18 + minimum,
      pose,
      F.identity()),
      "thread-engagement");
    check(a.components().length == 0, "invalid actual fixture screws add no partial assembly components");
    materia.machine.tooling.ToolingHardwareCad.fixtureScrew(a,
      "source-fixture",
      hole,
      18 + materia.tooling.casting.InsertFixturePlanner.minimumInsertion(hole),
      pose,
      F.identity());
    check(a.components().length == 2,
      "actual standard screw and washer include the source counterbore insertion depth");
    final baseUnresolved = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    final unresolved:materia.casting.InsertHole = {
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
    rejects(() -> materia.machine.tooling.ToolingHardwareCad.fixtureScrew(materia.machine.assembly.MachineAssembly(),
      "unresolved",
      unresolved,
      30,
      pose,
      F.identity()),
      "resolved source thread");
    final baseInvalid = F.identity();
    final invalid:AssemblyFrame = AssemblyFrame(baseInvalid.x, baseInvalid.y,
      baseInvalid.z, baseInvalid.qx, baseInvalid.qy, baseInvalid.qz, 0);
    rejects(() -> materia.machine.tooling.ToolingHardwareCad.fixtureScrew(materia.machine.assembly.MachineAssembly(),
      "invalid-frame",
      hole,
      30,
      pose,
      invalid),
      "finite position and unit rotation");
  }
  /** A fixing through a post taller than the longest standard screw is a cut stud; a shorter one stays a screw. */
  static function longFixture():Void {
    final longest = materia.tooling.casting.InsertFixturePlanner.LONGEST_FIXTURE_SCREW_MM;
    final hole = SinglePocketSetup.foundation().insertLocations()[0].part.insertSpec().holes[0];
    final thread = hole.thread;
    if (thread == null) throw "Fixture source has no thread";
    final insertion = materia.tooling.casting.InsertFixturePlanner.minimumInsertion(hole);
    check(materia.tooling.casting.InsertFixturePlanner.fixingKind(longest) == FixtureScrew
      && materia.machine.tooling.ToolingHardwareCad.purchasableFixtureLength(hole, longest) >= longest,
      "every fixing planned as a screw is one that can be bought");
    final grip = longest + 5;
    check(materia.tooling.casting.InsertFixturePlanner.fixingKind(grip + insertion) == FixtureStud,
      "a grip past the standard lengths is planned as a stud");
    final pose = F.compose(F.translation(0, 0, -grip), F.turnY(Math.PI));
    final a = materia.machine.assembly.MachineAssembly();
    materia.machine.tooling.ToolingHardwareCad.fixtureStud(a, "stud", hole, grip + insertion, pose, F.identity());
    final members = a.components();
    check([for (member in members) member.id].join(",")
      == materia.tooling.casting.ToolingHardwareMembers.of("stud", FixtureStud).join(","),
      "the stud set has the members the assembly plan declares");
    final poses = a.solvedPoses();
    final rodPose = poses.get("stud");
    final nutPose = poses.get("stud-nut");
    if (rodPose == null || nutPose == null) throw "Missing stud poses";
    final rod = cast(members[0].component, materia.machine.standard.ThreadedRod);
    final nut = cast(members[2].component, HexNut);
    near(F.transformPoint(rodPose, 0, 0, -rod.length).z, insertion, "the stud stops at the planned insertion");
    check(rodPose.z <= F.transformPoint(nutPose, 0, 0, nut.height).z - rod.thread.pitch + 1e-9,
      "the stud passes at least one pitch through the nut");
    rejects(() -> materia.machine.tooling.ToolingHardwareCad.fixtureStud(materia.machine.assembly.MachineAssembly(),
      "short-stud", hole, grip + 0.5, pose, F.identity()),
      "thread-engagement");
  }
  public static function run():Void {
    final screw = SocketHeadCapScrew.metric("M6", 50, Steel88);
    final nut = HexNut.metric("M6");
    final origin = F.identity();
    var pose = F.translation(0, 0, -40);
    near(screw.threadLength, 24, "actual catalogue threaded length is shorter than the long screw");
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height, "whole nut inside threaded interval");
    Fit.requireNut(screw, origin, nut, pose, "synthetic-nut");
    pose = AssemblyFrame(pose.x, pose.y, -28, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 2, "partial engagement at the smooth-shank transition");
    rejects(() -> Fit.requireNut(screw, origin, nut, pose, "partial-shank"), "partial-shank");
    pose = AssemblyFrame(pose.x, pose.y, -20, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 0, "smooth shank contributes no thread engagement");
    pose = AssemblyFrame(pose.x, pose.y, -52, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height - 2, "nut protruding beyond the tip loses engagement");
    rejects(() -> Fit.requireNut(screw, origin, nut, pose, "past-tip"), "not fully on screw thread");
    pose = AssemblyFrame(pose.x, pose.y, -60, pose.qx, pose.qy, pose.qz, pose.qw);
    near(Fit.nutOverlap(screw, origin, nut, pose), 0, "disjoint threaded intervals have zero overlap");
    pose = F.compose(F.translation(0, 0, -40 + nut.height), F.turnY(Math.PI));
    near(Fit.nutOverlap(screw, origin, nut, pose), nut.height, "reversed nut has the same finite overlap");
    final common = F.compose(F.translation(200, -100, 300), F.turnY(0.6));
    near(Fit.nutOverlap(screw, common, nut, F.compose(common, pose)),
      nut.height,
      "common rigid placement preserves engagement");
    pose = F.translation(0.01, 0, -40);
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "not coaxial");
    pose = F.compose(F.translation(0, 0, -40), F.turnY(0.001));
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "not coaxial");
    pose = F.translation(0, 0, -40);
    rejects(() -> Fit.nutOverlap(screw, origin, HexNut.metric("M8"), pose), "threads do not match");
    final fine = materia.cad.threads.ThreadSpec("M6x0.75",
      6,
      0.75,
      {
        starts: 1,
        hand: materia.project.ThreadSpecData.ThreadHand.RightHand,
        internal: true,
        toleranceClass: "6H",
        profile: materia.project.ThreadSpecData.ThreadProfile.Metric
      });
    final differentPitch = HexNut.custom(nut.spec, fine);
    rejects(() -> Fit.nutOverlap(screw, origin, differentPitch, pose), "threads do not match");
    final shortScrew = SocketHeadCapScrew.metric("M6", 12, Steel88);
    near(Fit.nutOverlap(shortScrew, origin, nut, F.translation(0, 0, -8)),
      nut.height,
      "short screws clip threaded length at actual screw length");
    final basePose = F.identity();
    pose = AssemblyFrame(basePose.x, basePose.y, basePose.z, basePose.qx, basePose.qy, basePose.qz, 0);
    rejects(() -> Fit.nutOverlap(screw, origin, nut, pose), "finite position and unit rotation");
    fixtureCounterbore();
    longFixture();
    println('ToolingFastenerFitTests: $assertions assertions passed');
  }
}
