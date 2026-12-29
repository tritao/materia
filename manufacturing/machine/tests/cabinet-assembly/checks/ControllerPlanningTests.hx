import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.CadKinematicCell;
import materia.collision.native.NativeCollisionWorld;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Uses production cabinet CAD solids; no BRep rendering or physics engine. */
class ControllerPlanningTests {
  static function point(x:Float, y:Float, z:Float):Transform3 return Transform3.from(Vec3(x, y, z),
    Quat.identity());
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }
  static function box(r:Float):Array<Array<Float>> return [[for (a in [-1, 1]) for (b in [-1, 1]) for (c in [-1, 1])
    for (v in [
      a * r,
      b * r,
      c * r
    ]) v]];
  public static function runCore():Void {
    final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12);
    final previewMass = screw.massProperties(materia.machine.component.ComponentDetail.Preview).mass;
    final envelopeMass = screw.massProperties(materia.machine.component.ComponentDetail.Envelope).mass;
    check(envelopeMass > previewMass && screw.massProperties().mass == previewMass,
      "Requesting an outer envelope must not poison the default hollow/socket mass cache");
    final product = CabinetProduct();
    final assembly = product.controllerMountingAssembly([]);
    final definition = assembly.definition();
    final cell = CadKinematicCell.build(definition, 0.001, NativeCollisionWorld(), [], 0);
    {
      defer cell.dispose();
      cell.add("gauge", point(-0.13, 0.065, 0.04), box(0.0005));
      cell.translate("gauge", point(-0.13, 0.065, 0.01), 1, 0.00025);
      check(Math.abs(cell.pose("gauge").translation().z - 0.01) < 1e-12,
        "Actual CAD holes must remain open in the planning scene");
    }
    final blocked = CadKinematicCell.build(definition, 0.001, NativeCollisionWorld(), [], 0);
    {
      defer blocked.dispose();
      blocked.add("gauge", point(-0.127, 0.065, 0.04), box(0.0005));
      rejects(() -> blocked.translate("gauge", point(-0.127, 0.065, 0.01), 1, 0.00025),
        "An offset gauge must hit actual flange/support material");
      check(blocked.pose("gauge").translation().z > 0.01, "Blocked geometry must stop before the target");
    }
    final moving = CadKinematicCell.build(definition, 0.001, NativeCollisionWorld(), ["controller"], 0);
    {
      defer moving.dispose();
      moving.allowInterface("controller", "controller-support1");
      moving.allowInterface("controller", "controller-support2");
      final before = moving.pose("controller");
      moving.translate("controller", Transform3.from(before.translation().add(Vec3(0, 0, 0.05)), before.rotation()),
        1, 0.001);
      check(moving.timeSeconds > 0.99 && Math.abs(moving.pose("controller-support1").translation().z - 0.015) < 1e-12,
        "Moving module must preserve the actual prepared supports and continuous clock");
    }
    checkDriverReach(product);
    ToolSetPlanningTests.run();
    println("Cabinet planning CAD: through-hole passage, surrounding material refusal, module motion and actual arm/socket reach passed.");
    checkPaths();
  }
  public static function checkSequence():Void {
    final scene = CabinetScrewdrivingCell.scene(false, true, null, false, true);
    final assets = CabinetToolExchange.prepare(scene);
    final owner = CabinetToolExchange(assets);
    owner.run();
    owner.approachFastening();
    final sequence = CabinetControllerSequence(owner);
    {
      defer {
        sequence.dispose();
        owner.dispose();
      }
      sequence.run();
      check(sequence.results.length == 2 && sequence.modeledSeconds > 0,
        "Both actual screws must complete their shared runner and clocked process");
      final missions = scene.missions;
      if (missions == null || missions.length == 0) throw "Sequence lost its mission";
      for (step in missions[0].steps) {
        final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          missions[0].steps);
        if (job == null) throw "Sequence lost its screw packet";
        final work = owner.worldPose(job.frame);
        final seat = work.compose(materia.process.screwdriving.ScrewScenePlan.frame(job.seat));
        final socket =
          owner.worldPose(job.screw).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.socket));
        check(socket.translation().sub(seat.translation()).norm() < 0.0005,
          "Accepted screw must remain at its actual CAD seat");
        check(sequence.attached(job),
          "Accepted actual screw body must remain attached in the persistent contact scene");

      }
      println('Controller continuous shared runner: both screws attached; ${sequence.planner.timeSeconds} planning seconds, ${sequence.modeledSeconds} modeled seconds.');
    }
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Fault sequence lost its mission";
    final first = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(missions[0].steps[0]), missions[0].steps);
    final second = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(missions[0].steps[1]), missions[0].steps);
    if (first == null || second == null) throw "Fault sequence lost its real screw identities";
    final faultOwner = CabinetToolExchange(assets);
    faultOwner.run();
    faultOwner.approachFastening();
    final missing = CabinetControllerSequence(faultOwner, second.screw);
    defer {
      missing.dispose();
      faultOwner.dispose();
    }
    var message:Null<String> = null;
    try missing.run() catch (error:Exception) message = '${error}';
    check(message != null && message.contains("no screw"),
      'An absent second screw must fail through the shared runner presence gate: $message');
    check(missing.results.length == 1 && missing.attached(first) && !missing.present(second.screw),
      "Missing second screw must preserve the completed first attachment in the same scene");
    println("Controller continuous fault: absent second screw refused, first attachment preserved.");
  }
  static function checkDriverReach(product:CabinetProduct):Void {
    final robot = CabinetPlanningRobot();
    final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12);
    final work = product.controllerMountingAssembly();
    final poses = work.solvedPoses();
    final origin = materia.assembly.AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 12);
    for (i in 1...3) {
      final body = poses.get('controller-screw$i');
      if (body == null) throw "Planning fastening lost the actual CAD seat";
      final socket = materia.assembly.AssemblyFrames.compose(origin,
        materia.assembly.AssemblyFrames.compose(body, screw.driveFrame()));
      final master = materia.assembly.AssemblyFrames.compose(socket,
        materia.assembly.AssemblyFrames.inverse(robot.toolMountTtcp));
      final solved = robot.solveToolFrame(socket);
      check(solved, 'Controller screw $i socket must be reachable with the actual driver TCP and arm limits');
      final actual = robot.flange();
      final error = Math.sqrt(Math.pow(actual.x - master.x, 2) + Math.pow(actual.y - master.y,
        2) + Math.pow(actual.z - master.z, 2));
      check(error < 0.005, "Independent FK must agree with the requested flange pose within 5 micrometres");
      check(Quat(actual.qx, actual.qy, actual.qz,
        actual.qw).angularDistance(Quat(master.qx, master.qy, master.qz, master.qw)) < 0.00005,
        "Independent FK must preserve full socket orientation");
    }
    final impossible = materia.assembly.AssemblyFrames.translation(5000, 0, 5000);
    final before = robot.coordinates();
    check(!robot.solveFlange(impossible),
      "An unreachable cabinet target must be refused");
    final nonfinite:AssemblyFrame = AssemblyFrame(Math.NaN, impossible.y,
      impossible.z, impossible.qx, impossible.qy, impossible.qz, impossible.qw);
    check(!robot.solveFlange(nonfinite), "A nonfinite target must be refused");
    for (i in 0...before.length) {
      check(robot.coordinates()[i] == before[i],
        "A failed IK solve must preserve the last accepted arm state");
    }
  }

  public static function checkPaths():Void {
    final scene = CabinetScrewdrivingCell.scene(false, false, null, false, true);
    final planner = CabinetPathPlanner(scene);
    final def = scene.assemblyDefinition;
    if (def == null) throw "Cabinet path test lost its assembly definition";
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Cabinet path test lost its mission";
    final state = materia.cad.modeling.AssemblyState(def, scene.assemblyState);
    final start = [for (i in 1...7) state.joint('arm/j$i')];
    check(planner.certify(start, start), 'Initial robot clearance: ${planner.failure}');
    final foundJob = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(missions[0].steps[0]), missions[0].steps);
    if (foundJob == null) throw "Cabinet path test lost its actual job";
    final job = foundJob;
    final pick = job.pickup;
    if (pick == null) throw "Cabinet path test lost its actual pickup frame";
    final presenterId = job.presenter;
    if (presenterId == null) throw "Cabinet path test lost its actual presenter";
    var active:Null<String> = job.screw;
    var motion = planner.motion([for (_ in 0...6) 1.0], () -> active);
    function play(frame:AssemblyFrame):Void {
      motion.move(metric(frame), false);
      for (_ in 0...100000) {
        if (motion.completed() || motion.failure() != null) break;
        motion.update(0.02);
      }
      check(motion.completed(), 'Actual certified joint playback: ${motion.failure()}');
      final tcp = planner.state.worldConnector("arm/tool/driver/carrier", "tcp");
      check(metric(tcp).translation().sub(metric(frame).translation()).norm() < 0.000005
        && metric(tcp).rotation().angularDistance(metric(frame).rotation()) < 0.00005,
        "Actual full-cell FK must reach the requested socket after joint playback");
    }
    final presenter = state.worldPose(presenterId);
    final screwPose = state.worldPose(job.screw);
    final pickup = materia.assembly.AssemblyFrames.compose(presenter,
      AssemblyFrame(pick.x * 1000, pick.y * 1000, pick.z * 1000, pick.qx, pick.qy, pick.qz, pick.qw));
    final robot = CabinetPlanningRobot();
    check(robot.solveToolFrame(pickup), "Actual first presenter must be reachable");
    final contact = robot.coordinates();
    check(planner.certify(start, contact, job.screw), 'Pickup path clearance: ${planner.failure}');
    final initialTcp = state.worldConnector("arm/tool/driver/carrier", "tcp");
    play(pickup);
    play(initialTcp);
    // The contact pickup/retract section remains the physical primitive.
    // This declares its nominal post-retract planning boundary; it is not a
    // substitute for measured seal/engagement evidence from that owner.
    final handoff = Transform3.from(Vec3((screwPose.x + initialTcp.x - pickup.x) * 0.001,
      (screwPose.y + initialTcp.y - pickup.y) * 0.001, (screwPose.z + initialTcp.z - pickup.z) * 0.001),
      Quat(screwPose.qx, screwPose.qy, screwPose.qz, screwPose.qw));
    final stale = planner.coordinates();
    stale[0] += 0.001;
    rejects(() -> planner.carry(job.screw, handoff, stale), "Pickup handoff must match the current robot state");
    planner.carry(job.screw, handoff, planner.coordinates());
    final work = state.worldPose(job.frame);
    final entryBase = materia.assembly.AssemblyFrames.compose(work, AssemblyFrame(job.entry.x * 1000,
      job.entry.y * 1000, job.entry.z * 1000, job.entry.qx, job.entry.qy, job.entry.qz, job.entry.qw));
    final axis = materia.assembly.AssemblyFrames.transformVector(entryBase, 0, 0, 1);
    final entry:AssemblyFrame = AssemblyFrame(entryBase.x - axis.x * 40,
      entryBase.y - axis.y * 40, entryBase.z - axis.z * 40, entryBase.qx, entryBase.qy, entryBase.qz, entryBase.qw);
    check(robot.solveToolFrame(entry), "Actual work approach must be reachable");
    play(entry);
    final atWork = planner.coordinates();
    check(metric(planner.state.worldPose(job.screw)).translation().sub(handoff.translation()).norm() > 0.1,
      "Carried CAD screw must follow the robot during continuous joint playback");
    final socket = metric(work).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.seat));
    planner.observeScrew(job.screw,
      socket.compose(materia.process.screwdriving.ScrewScenePlan.frame(job.socket).inverse()));
    active = null;
    final completedPose = planner.state.worldPose(job.screw);
    final firstClock = planner.timeSeconds;
    check(planner.certify(atWork, atWork), "Updated first-screw geometry must preserve work-approach clearance");
    final second = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(missions[0].steps[1]), missions[0].steps);
    if (second == null) throw "Cabinet path lost the second actual screw";
    final pick2 = second.pickup;
    if (pick2 == null) throw "Second screw lost its pickup frame";
    final presenter2 = second.presenter;
    if (presenter2 == null) throw "Second screw lost its presenter";
    final pickup2 = materia.assembly.AssemblyFrames.compose(state.worldPose(presenter2), scaled(pick2));
    final pickAxis = materia.assembly.AssemblyFrames.transformVector(pickup2, 0, 0, 1);
    final approach2Base = materia.assembly.AssemblyFrames.compose(pickup2, materia.assembly.AssemblyFrames.identity());
    final approach2:AssemblyFrame = AssemblyFrame(approach2Base.x - pickAxis.x * 40,
      approach2Base.y - pickAxis.y * 40, approach2Base.z - pickAxis.z * 40, approach2Base.qx, approach2Base.qy,
      approach2Base.qz, approach2Base.qw);
    check(robot.solveToolFrame(approach2), "Second pickup approach must be reachable");
    play(approach2);
    var atSecond = planner.coordinates();
    check(robot.solveToolFrame(pickup2), "Second actual pickup must be reachable");
    active = second.screw;
    play(pickup2);
    play(approach2);
    atSecond = planner.coordinates();
    final body2 = state.worldPose(second.screw);
    planner.carry(second.screw, Transform3.from(Vec3((body2.x + approach2.x - pickup2.x) * 0.001,
      (body2.y + approach2.y - pickup2.y) * 0.001, (body2.z + approach2.z - pickup2.z) * 0.001),
      Quat(body2.qx, body2.qy, body2.qz, body2.qw)), atSecond);
    final work2 = state.worldPose(second.frame);
    final entry2Base = materia.assembly.AssemblyFrames.compose(work2, scaled(second.entry));
    final axis2 = materia.assembly.AssemblyFrames.transformVector(entry2Base, 0, 0, 1);
    final entry2:AssemblyFrame = AssemblyFrame(entry2Base.x - axis2.x * 40,
      entry2Base.y - axis2.y * 40, entry2Base.z - axis2.z * 40, entry2Base.qx, entry2Base.qy, entry2Base.qz,
      entry2Base.qw);
    check(robot.solveToolFrame(entry2), "Second actual work approach must be reachable");
    play(entry2);
    check(planner.timeSeconds > firstClock && metric(planner.state.worldPose(job.screw)).translation()
      .sub(metric(completedPose).translation()).norm() < 1e-12,
      "Second-screw playback must preserve the same clock and completed first-screw geometry");
    motion.move(metric(approach2), false);
    final certified = planner.coordinates();
    final certifiedClock = planner.timeSeconds;
    planner.obstacle("new-remote-fixture", box(0.001)[0], point(5, 5, 5));
    motion.update(0.02);
    check(motion.failure() != null && planner.timeSeconds == certifiedClock,
      "A newly observed scene must invalidate an outstanding path before its next sample");
    for (i in 0...6) {
      check(planner.coordinates()[i] == certified[i],
        "An invalidated certificate must preserve the last accepted joint state");
    }
    motion = planner.motion([for (_ in 0...6) 1.0], () -> active);
    final bad = start.copy();
    bad[0] = 1e6;
    check(!planner.certify(bad, atSecond, second.screw),
      "A geometrically convenient but out-of-limits path must be refused");
    bad[0] = Math.NaN;
    check(!planner.certify(bad, atSecond, second.screw), "Nonfinite joint paths must be refused");
    planner.withCollisionChecks(() -> {
      check(planner.certify(atSecond, atSecond, second.screw),
        "A clear chord must certify before a new obstruction is observed");
      final obstruction = approach2;
      planner.obstacle("new-fixture", box(0.001)[0],
        point(obstruction.x * 0.001, obstruction.y * 0.001, obstruction.z * 0.001));
      check(!planner.certify(atSecond, atSecond, second.screw),
        "A new fixture must invalidate clearance even after a held-body snapshot was created");
      check(planner.failure != null && planner.failure.contains("new-fixture"),
        "Refusal must identify the newly observed obstacle");
      return true;
    });
    final before = planner.coordinates();
    final clock = planner.timeSeconds;
    rejects(() -> motion.move(metric(approach2), false),
      "A blocked joint playback request must be refused before movement");
    check(planner.timeSeconds == clock, "A blocked request must not advance the planning clock");
    for (i in 0...6) {
      check(planner.coordinates()[i] == before[i],
        "A blocked request must preserve the actual robot state");
    }
    rejects(() -> motion.move(metric(entry2), true), "Air certificates cannot qualify a physical contact primitive");
    println('Cabinet actual robot joint playback, carried air paths and obstacle/limit refusals passed; ${planner.timeSeconds} planning seconds.');
  }

  static function metric(p:AssemblyFrame):Transform3
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001), Quat(p.qx, p.qy, p.qz, p.qw));
  static function scaled(p:AssemblyFrame):AssemblyFrame
    return AssemblyFrame(p.x * 1000, p.y * 1000, p.z * 1000, p.qx, p.qy, p.qz, p.qw);

}
