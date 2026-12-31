package app;

import app.Present;
import app.ProjectSourceTestSupport.check;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.WeldingArtifact;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionWelding;
import materia.process.session.WeldBeads;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class WelderProjectTests {
  public static function checkRobotWelder(root:String):Void {
    checkWholeWeldment(root, ApplicationSimulation.MUJOCO, "MuJoCo");
    checkWholeWeldment(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    checkRobotWelderOn(root, ApplicationSimulation.MUJOCO, "MuJoCo");
    checkRobotWelderOn(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    checkWeldInTheAir(root);
    checkWeldCraterFault(root);
    checkWeldFollowsWorkpiece(root);
    checkWeldPost(root);
    checkWeldQualities(root);
  }

  static function checkWeldQuality(root:String, legMm:Float, backend:Int, label:String):Void {
    final cell = openWelder(root,
      legMm == 7 ? "materia.weave.project.hxon" : "materia.multipass.project.hxon",
      null,
      backend);
    final mission = cell.mission;
    final welder = cell.welder;
    final simulation = cell.simulation;
    final bead = cell.beads.beadOf(0).beads[0];
    var strikes = 0;
    var previousArc = false;
    var tick = 0;
    final limit = Present.of(simulation.activeSession()).simulationTime() + 300;
    while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      if (mission.failure != null) throw '$legMm mm weld: ${mission.failure}';
      final arc = welder.reading().arc;
      if (arc && !previousArc) {
        strikes++;
        if (strikes > 1) {
          final previousLeg = bead.meanLeg(0.3, 0.7);
          check(previousLeg > (strikes == 2 ? 0.0045 : 0.0074), "later pass starts after preceding bead is deposited");
          final deposited = materia.process.tool.WeldBeadWork(bead, () -> cell.beads.referenceOf(0));
          final tip = welder.tip();
          check(deposited.distance(tip[0], tip[1], tip[2]) < 0.0006, "later pass strikes on earlier bead metal");
          check(mission.depositedWeldHulls().length > 0, "later pass has deposited clearance geometry");
        }
      }
      previousArc = arc;
      tick++;
      if (tick % 5 == 0) {
        final local = cell.beads.toFrame(0, welder.tip());
        var along = 0.0;
        for (axis in 0...3) along += (local[axis] - bead.start[axis]) * bead.tangent[axis];
        final nearest = bead.pointAt(Math.max(0, Math.min(bead.length, along)));
        var distance = 0.0;
        for (axis in 0...3) distance += Math.pow(local[axis] - nearest[axis], 2);
        final violation =
          mission.clearanceViolation(Math.sqrt(distance) <= materia.process.WeldPathPlanner.CONTACT_ZONE);
        check(violation == null,
          violation == null ? "weld remains clear" : '$legMm mm clearance: ${violation.a}/${violation.b}');
      }
    }
    check(mission.finished && mission.completed == 1, "quality weld finishes");
    check(strikes == (legMm == 7 ? 1 : 3), "recipe executes the requested pass count without restarts");
    final achieved = bead.meanLeg(0.15, 0.85);
    check(Math.abs(achieved - legMm * 0.001) <= 0.0005, '$legMm mm target: measured ${achieved * 1000} mm');
    check(bead.gaps() == 0 && Math.abs(bead.extent() - bead.length) <= 0.002, "all passes cover the CAD seam");
    check(!welder.reading().arc, "quality weld finishes with arc off");
    println('robot welder ($label): $legMm mm target, ${strikes} strikes, leg ${achieved * 1000} mm, '
      + '${Present.of(simulation.activeSession()).simulationTime()} s, ' + mission.planReport());
    simulation.clear();
    cell.session.dispose();
  }

  public static function checkWeldQualities(root:String):Void {
    for (leg in [7.0, 10.0]) {
      checkWeldQuality(root, leg, ApplicationSimulation.MUJOCO, "MuJoCo");
      checkWeldQuality(root, leg, ApplicationSimulation.DETERMINISTIC, "test backend");
    }
  }

  /** The plate fillet on the side away from the arm: its nearest endpoint can have no reachable approach. */
  public static function checkFarPlateWeld(root:String):Void {
    final cell = openWelder(root, "materia.project.hxon", generated -> {
      final mission = cast(Present.of(generated.missions)[0], materia.project.SceneArtifact.SceneArtifactMission);
      final singles:Array<{step:SceneArtifactMissionStep, y:Float}> = [];
      for (step in mission.steps) {
        final weld = WeldingArtifact.weld(step);
        if (step.kind == "weld" && weld != null && weld.path.length == 1) {
          singles.push({
            step: step,
            y: weld.path[0].start.position[1]
          });
        }
      }
      check(singles.length == 2, "the CAD weldment has two plate fillets");
      singles.sort((a, b) -> std.Comparison.compare(a.y, b.y));
      mission.steps = [singles[0].step];
    }, ApplicationSimulation.MUJOCO);
    final simulation = cell.simulation;
    final mission = cell.mission;
    while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < 120) {
      simulation.step();
      if (mission.failure != null) throw 'far plate seam: ${mission.failure}';
    }
    check(mission.finished && mission.completed == 1, "the far plate seam finishes");
    final bead = cell.beads.beadOf(0);
    check(bead.gaps() == 0, "the far plate seam has no bead gap");
    final leg = bead.beads[0].meanLeg(0.3, 0.7);
    check(Math.abs(leg - 0.005) <= 0.0005, 'the far plate seam leg is within 0.5 mm of 5 mm: ${leg * 1000} mm');
    check(Math.abs(bead.beads[0].extent() - bead.beads[0].length) <= 0.002,
      "the far plate bead covers its CAD seam within 2 mm");
    println('robot welder: far plate seam, ${Present.of(simulation.activeSession()).simulationTime()} s, leg ${leg * 1000} mm, '
      + mission.planReport());
    simulation.clear();
    cell.session.dispose();
  }

  /**
   * The cell's default mission welds the whole weldment: one step per run of seams (the plate's two sides, each tube post's
   * four as a closed run), planned reachable and clear. Every seam gets a bead as long as the seam with the leg the weldment
   * asked for, the wire tip stays on the seams, the arm and torch never come closer to the cell than the planner's margins
   * (measured on the simulated arm's real joints), and no arc is lost. The cycle time is reported.
   */
  public static function checkWholeWeldment(root:String, backend:Int, label:String,
      example:String = "robot-welder"):Void {
    final onlyStep = example == "gantry-welder" ? std.process.Environment.variable("GANTRY_WELD_ONLY_STEP") : null;
    final cell = openWelder(root, example == "track-arm" ? "materia.welder.project.hxon" : "materia.project.hxon",
      onlyStep == null ? null : generated -> {
        final mission:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
        final index = (switch Int.parse(Present.of(onlyStep).trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (index == null || index < 0 || index >= mission.steps.length) throw "Invalid gantry weld step filter";
        mission.steps = [mission.steps[index]];
      }, backend, example);
    final simulation = cell.simulation;
    final mission = cell.mission;
    final welder = cell.welder;
    final beads = cell.beads;
    final steps = mission.mission.steps;
    final expectedRuns = onlyStep == null && example != "track-arm" ? 4 : 1;
    check(steps.length == expectedRuns, 'the weld mission has $expectedRuns runs, got ${steps.length}');
    var seams = 0;
    for (step in steps) {
      seams += cast(Present.of(WeldingArtifact.weld(step)),
        SceneArtifactWeld).path.length;
    }
    check(seams == (onlyStep == null && example != "track-arm" ? 10 : cast(Present.of(WeldingArtifact.weld(steps[0])),
      SceneArtifactWeld).path.length),
      'the runs hold the requested CAD seams, got $seams');
    var strayed = 0.0;
    var nearest = 1e9;
    var wireError = 0.0;
    var violation:Null<String> = null;
    var trackStart:Null<Float> = null;
    var trackLast = 0.0;
    var armMargin = Math.POSITIVE_INFINITY;
    var armJump = 0.0;
    var previousArm:Null<Array<Float>> = null;
    var restarts = 0;
    var done = 0;
    var tick = 0;
    final finished:Array<Float> = [];
    final limit = Present.of(simulation.activeSession()).simulationTime() + 600;
    while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      tick++;
      if (mission.failure
        != null) {
        throw '$label: the weldment weld failed after ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}; reading=${materia.project.CanonicalJson.write(welder.reading())}, tip=${welder.tip()}, max seam error=$strayed, wire angle=$wireError';
      }
      if (mission.completed > done) {
        // The runner's restarts still belong to the weld that just finished.
        restarts += mission.weldRestarts();
        done = mission.completed;
        println('welder ($label): run $done planned in ' + mission.planReport());
        if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK") == "1") {
          final planning = cast(Present.of(mission.welding).runner, materia.process.WeldingPlanRunner);
          final chosen:materia.process.WeldPathPlanner.PlannedWeld = Present.of(planning.lastPlan());
          println("PROCESS_PATH_RUN " + materia.project.CanonicalJson.write({
            example: example,
            backend: backend,
            run: done,
            planningSeconds: planning.planningSeconds,
            checkedPoses: chosen.checked,
            numericIkSolves: planning.planningIkSolves
          }));
        }
        finished.push(Present.of(simulation.activeSession()).simulationTime().roundTo(1));
      }
      final step = mission.weldingStep();
      if (step >= 0) {
        final tip = beads.toFrame(step, welder.tip());
        // How far the tip is from the seams of the step being welded: the torch is working there if close.
        var best = 1e9;
        for (bead in beads.beadOf(step).beads) {
          final relative = [for (axis in 0...3) tip[axis] - bead.start[axis]];
          final along = relative[0] * bead.tangent[0] + relative[1] * bead.tangent[1] + relative[2] * bead.tangent[2];
          final clamped = Math.min(bead.length, Math.max(0.0, along));
          best = Math.min(best,
            Math.sqrt(Math.pow(relative[0] - bead.tangent[0] * clamped,
            2) + Math.pow(relative[1] - bead.tangent[1] * clamped,
            2) + Math.pow(relative[2] - bead.tangent[2] * clamped,
            2)));
        }
        nearest = Math.min(nearest, best);
        if (welder.reading().arc) {
          strayed = Math.max(strayed, best);
          if (example == "gantry-welder" || example == "track-arm") {
            final welding = cast(Present.of(mission.welding).runner, materia.process.WeldingPlanRunner);
            final motion = welding.motion;
            final observed = mission.robot.robot.snapshot();
            if (example == "track-arm") {
              final solver = cast(motion.compiler.solver, materia.motion.robot.ManipulatorKinematics);
              check(solver.manipulator.external[0] && solver.manipulator.swivel == null,
                "track welding derives one external axis without a swivel");
              final q = [for (index in motion.jointIndices) observed.positions.get(index)];
              if (trackStart == null) trackStart = q[0];
              trackLast = q[0];
              for (index in 1...7) {
                final bound = solver.manipulator.group.limitsOf(index);
                armMargin = Math.min(armMargin, Math.min(q[index] - bound.lower, bound.upper - q[index]));
                if (previousArm != null) armJump = Math.max(armJump, Math.abs(q[index] - previousArm[index]));
              }
              previousArm = q;
            }
            final seam:materia.motion.path.PosePath = Present.of(welding.seam);
            final desired = seam.poseAt(welding.travelled());
            final actual =
              motion.compiler.solver.forward([for (index in motion.jointIndices) observed.positions.get(index)]);
            final axis = materia.spatial.Vec3(0, 0, 1);
            final wanted = materia.spatial.Quat(desired.qx, desired.qy, desired.qz, desired.qw).rotate(axis);
            final seen = materia.spatial.Quat(actual.qx, actual.qy, actual.qz, actual.qw).rotate(axis);
            wireError = Math.max(wireError, Math.acos(Math.max(-1.0, Math.min(1.0, wanted.dot(seen)))));
          }
        }
        if (tick % 5 == 0 && violation == null) {
          final found = mission.clearanceViolation(best <= materia.process.WeldPathPlanner.CONTACT_ZONE);
          if (found != null) {
            violation =
              '${found.a} is ${Math.fround(found.distance * 10000) / 10} mm from ${found.b} (needs ${Math.fround(found.required * 10000) / 10}) at ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s';
          }
        }
      }
    }
    final time = Present.of(simulation.activeSession()).simulationTime().roundTo(1);
    check(mission.finished && mission.failure == null,
      '$label: the whole weldment is welded within $time s: ${mission.failure}');
    check(done == expectedRuns, '$label: $expectedRuns welds finished, got $done');
    check(violation == null, '$label: no clearance violation along the way: $violation');
    if (example == "gantry-welder" || example == "track-arm") {
      check(wireError <= 2 * Math.PI / 180,
        '$label: work/travel directions stay within 2 degrees of the authored process wire axis ($wireError rad)');
    }
    check(restarts == 0, '$label: the weldment is welded without losing the arc ($restarts restarts)');
    println('$example seam tracking: ${strayed*1000} mm');
    check(strayed < 0.0015,
      '$label: the wire tip stayed within ${strayed * 1000} mm of the seams while the arc burned');
    if (example == "track-arm") {
      println('track weld: ${Math.abs(trackLast - (trackStart ?? 0.0))} m track travel, $armMargin rad posture margin, $armJump rad maximum joint step');
      check(trackStart != null && Math.abs(trackLast - (trackStart ?? 0.0)) > 0.7 * 2.6,
        'track carries at least 70% of the 2.6 m weld ($trackStart to $trackLast m)');
      check(armMargin > 0.15 && armJump < 0.05,
        'track welding keeps 0.15 rad arm margin without IK branch jumps ($armMargin margin, $armJump jump)');
      check(beads.beads.length == 1 && beads.beads[0].bead.length > 2 * 1.2,
        "CAD weld seam exceeds twice the conservative 1.2 m arm reach");
    }
    final legs:Array<String> = [];
    final lengths:Array<String> = [];
    for (entry in beads.beads) {
      final weld = entry.weld;
      final bead = entry.bead;
      final leg = bead.meanLeg(0.3, 0.7);
      legs.push('${Math.fround(leg * 10000) / 10}');
      lengths.push('${Math.fround(bead.extent() * 10000) / 10}');
      check(Math.abs(leg - weld.legSize) <= 0.0005,
        '$label: step ${entry.step} segment ${entry.segment}: the bead leg ${leg * 1000} mm is within 0.5 mm of the ${weld.legSize * 1000} mm asked for');
      check(Math.abs(bead.extent() - bead.length) <= 0.002,
        '$label: step ${entry.step} segment ${entry.segment}: the bead is as long as the seam (${bead.extent() * 1000} mm of ${bead.length * 1000})');
    }
    for (step in 0...steps.length) {
      final path = beads.beadOf(step);
      check(path.gaps() == 0 && path.stray < 0.1 * path.deposited,
        '$label: step $step: the bead has no gap and little missed the seams');
    }
    println('welder ($label): whole weldment, ${steps.length} runs and $seams seams, cycle ${time} s (runs done at ${finished.join(", ")} s), '
      + 'tip within ${Math.fround(strayed * 10000) / 10} mm of the seams, legs ${legs.join("/")} mm, bead lengths ${lengths.join("/")} mm, no clearance violation');
    if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK") == "1") {
      println("PROCESS_PATH_QUALITY " + materia.project.CanonicalJson.write({
        example: example,
        backend: backend,
        runs: done,
        seams: seams,
        cycleSeconds: time,
        clearanceViolation: violation,
        trackTravelMetres: example == "track-arm"
          ? Math.abs(trackLast - (trackStart ?? 0.0)) : null,
        armMarginRadians: example == "track-arm" ? armMargin : null,
        maxArmStepRadians: example == "track-arm" ? armJump : null,
        seamErrorMetres: strayed,
        wireErrorRadians: wireError,
        legsMillimetres: [for (entry in beads.beads) entry.bead.meanLeg(0.3, 0.7) * 1000],
        lengthsMillimetres: [for (entry in beads.beads) entry.bead.extent() * 1000]
      }));
    }
    simulation.clear();
    cell.session.dispose();
  }

  public static function checkGantryWelder(root:String):Void checkWholeWeldment(root,
    ApplicationSimulation.MUJOCO,
    "gantry MuJoCo",
    "gantry-welder");

  /** A welder cell open in the simulation on MuJoCo, from one of the example's manifests. */
  static function openWelder(_root:String,
      manifestName:String,
      ?adjust:(MachineScene) -> Void,
      ?backend:Int,
      example:String = "robot-welder"):{
        session:ProjectDocumentSession,
        simulation:ApplicationSimulation,
        mission:MissionPlayer,
        welder:materia.process.simulation.SimulatedWelder,
        beads:WeldBeads
      } {
    final generated = if (example == "gantry-welder") {
      GantryWelderSceneFixture.load();
    } else if (example == "track-arm") {
      TrackArmSceneFixture.loadWelder();
    } else {
      switch manifestName {
        case "materia.project.hxon": RobotWelderSceneFixture.loadCell();
        case "materia.seam.project.hxon": RobotWelderSceneFixture.loadSeam();
        case "materia.post.project.hxon": RobotWelderSceneFixture.loadPost();
        case "materia.weave.project.hxon": RobotWelderSceneFixture.loadWeave();
        case "materia.multipass.project.hxon": RobotWelderSceneFixture.loadMultipass();
        default: throw 'Unknown robot welder fixture "$manifestName"';
      }
    };
    if (adjust != null) adjust(generated);
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend ?? ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the welding cell builds: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation),
      welder = materia.process.session.SimulatedToolsSessionProvider.welder(simulation),
      beads = materia.process.session.MissionSessionProvider.beads(simulation);
    if (mission == null
      || welder == null || beads == null) {
      throw "the welding cell has no mission, welder or weld metal";
    }
    if (example == "gantry-welder") {
      final welding = cast(Present.of(mission.welding).runner, materia.process.WeldingPlanRunner);
      final motion = welding.motion;
      check(motion.compiler.solver.jointCount() == 5, "the gantry welds with XYZ and CA");
      final solver = cast(motion.compiler.solver, materia.motion.robot.ManipulatorKinematics);
      check(materia.process.WeldingPlanRunner.wristJointIndices(solver.manipulator).length == 2,
        "the gantry welding wrist derives its two rotary limits");
    }
    return {session: session, simulation: simulation, mission: mission, welder: welder, beads: beads};
  }

  /**
   * A dropout of the supply while the crater is being filled, after the torch has travelled the whole seam, does not make
   * the torch travel the seam again: the arc ends as the program ends it, the weld is finished, with no restart and no
   * stretch welded twice.
   */
  static function checkWeldCraterFault(root:String):Void {
    final cell = openWelder(root, "materia.seam.project.hxon");
    final simulation = cell.simulation;
    final mission = cell.mission;
    final welder = cell.welder;
    final path = cell.beads.beadOf(0);
    final bead = path.beads[0];
    var dropped = false;
    final limit = Present.of(simulation.activeSession()).simulationTime() + 90;
    while (mission.completed < 1 && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      if (mission.failure
        != null) {
        throw 'the weld failed after ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}';
      }
      // Once the torch is filling the crater the supply drops out for a moment.
      final welding = cast(Present.of(mission.welding).runner, materia.process.WeldingPlanRunner);
      final reached = welding.progress();
      if (!dropped && reached != null
        && reached.phase == materia.process.WeldPathProgram.WeldExecutionPhase.FillingCrater) {
        welder.supplyReady = false;
        simulation.step();
        welder.supplyReady = true;
        dropped = true;
      }
    }
    check(dropped, "the crater fill was reached");
    check(mission.completed >= 1 && mission.failure == null,
      "the weld finishes in spite of the dropout in the crater: " + mission.failure);
    var overlap = 0;
    for (station in 0...bead.count) {
      if (bead.runs(station) >= 2) overlap++;
    }
    check(mission.weldRestarts() == 0 && overlap == 0,
      'a fault after the seam is travelled does not weld it again (${mission.weldRestarts()} restarts, $overlap mm overlap)');
    check(Math.abs(bead.extent() - bead.length) <= 0.004 && bead.gaps() == 0,
      "and the bead is the seam's length, whole");
    for (_ in 0...15) simulation.step();
    check(!welder.reading().arc && welder.reading().fault == 0, "the arc is out and the welder clear afterwards");
    println('robot welder: a dropout in the crater: finished in ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s, no restart');
    simulation.clear();
    cell.session.dispose();
  }

  /**
   * The workpiece is not where it was designed: its table stands a few millimetres and degrees off. The weld step is
   * given relative to the workpiece's reference member, so the weld finds the seam where the workpiece is: the wire tip
   * follows the seam in its real place, and the bead is as good as for the workpiece as designed.
   */
  static function checkWeldFollowsWorkpiece(root:String):Void {
    final shiftX = 6.0;
    final shiftY = -4.0;
    final turn = 3.0 * Math.PI / 180.0;
    final cell = openWelder(root, "materia.seam.project.hxon", generated -> {
      final definition = generated.assemblyDefinition;
      if (definition == null) throw "the welding cell has an assembly";
      final table = [for (occurrence in definition.occurrences) if (occurrence.id == "table") occurrence];
      if (table.length != 1) throw "the welding cell has a table";
      final pose = table[0].initialPose;
      // The table's own origin is its centre; its pose is turned about it and moved (millimetres).
      final q = [pose.qx, pose.qy, pose.qz, pose.qw], r = [0.0, 0.0, Math.sin(turn / 2), Math.cos(turn / 2)];
      table[0].initialPose = AssemblyFrame(pose.x + shiftX,
        pose.y + shiftY,
        pose.z,
        r[3] * q[0] + r[0] * q[3] + r[1] * q[2] - r[2] * q[1],
        r[3] * q[1] - r[0] * q[2] + r[1] * q[3] + r[2] * q[0],
        r[3] * q[2] + r[0] * q[1] - r[1] * q[0] + r[2] * q[3],
        r[3] * q[3] - r[0] * q[0] - r[1] * q[1] - r[2] * q[2]);
    });
    final simulation = cell.simulation;
    final mission = cell.mission;
    final welder = cell.welder;
    final beads = cell.beads;
    final generated = RobotWelderSceneFixture.loadSeam();
    final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(cast(Present.of(generated.missions)[0],
      materia.project.SceneArtifact.SceneArtifactMission).steps[0]));
    final live = beads.referenceOf(0);
    // Where the plate stood as designed: the seam's start in the world is the start in the plate's frame placed by the plate's pose.
    final designed = AssemblyState(Present.of(generated.assemblyDefinition),
      generated.assemblyState).worldPose("work/basePlate");
    final moved = Math.sqrt(Math.pow(live.x - designed.x * 0.001,
      2) + Math.pow(live.y - designed.y * 0.001,
      2));
    check(moved > 0.005, 'the workpiece stands ${moved * 1000} mm from where it was designed');
    // The seam in the world as the plate really stands: the path's ends turned and placed by the plate's live pose.
    function world(point:Array<Float>):Array<Float> return live.transformPoint(point[0], point[1], point[2]).toArray();
    final segment = weld.path[0];
    final from = world(segment.start.position);
    final to = world(segment.stop.position);
    final along = [for (axis in 0...3) to[axis] - from[axis]];
    final length = Math.sqrt(along[0] * along[0] + along[1] * along[1] + along[2] * along[2]);
    final unit = [for (axis in 0...3) along[axis] / length];
    var strayed = 0.0;
    final limit = Present.of(simulation.activeSession()).simulationTime() + 90;
    while (mission.completed < 1 && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      if (mission.failure
        != null) {
        throw 'the weld failed after ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}';
      }
      if (welder.reading().arc) {
        final tip = welder.tip();
        final relative = [for (axis in 0...3) tip[axis] - from[axis]];
        final s = relative[0] * unit[0] + relative[1] * unit[1] + relative[2] * unit[2];
        final off = Math.sqrt(Math.max(0.0,
          relative[0] * relative[0] + relative[1] * relative[1] + relative[2] * relative[2] - s * s));
        strayed = Math.max(strayed, off);
      }
    }
    check(mission.completed >= 1, "the weld of the displaced workpiece finishes");
    final bead = beads.beadOf(0).beads[0];
    check(strayed < 0.0008,
      'the wire tip stayed within ${strayed * 1000} mm of the seam where the workpiece really is');
    final achieved = bead.meanLeg(0.15, 0.85);
    check(Math.abs(achieved - weld.legSize) <= 0.0005,
      'the bead leg ${achieved * 1000} mm is within 0.5 mm of the ${weld.legSize * 1000} mm asked for');
    check(Math.abs(bead.extent() - bead.length) <= 0.004
      && bead.gaps() == 0 && beads.beadOf(0).stray < 0.1 * beads.beadOf(0).deposited,
      "the bead is the seam's length, whole, and on the seam");
    println('robot welder: workpiece ${Math.fround(moved * 10000) / 10} mm off its design: tip within ${Math.fround(strayed * 10000) / 10} mm of the seam, leg ${Math.fround(achieved * 10000) / 10} mm');
    simulation.clear();
    cell.session.dispose();
  }

  /**
   * One tube post's perimeter welds as a single step: four sides, the torch turning at each corner. The wire tip follows
   * the four sides, and each side gets a bead of the leg asked for between its corners.
   */
  static function checkWeldPost(root:String):Void {
    final cell = openWelder(root, "materia.post.project.hxon");
    final simulation = cell.simulation;
    final mission = cell.mission;
    final welder = cell.welder;
    final beads = cell.beads;
    final generated = RobotWelderSceneFixture.loadPost();
    final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(cast(Present.of(generated.missions)[0],
      materia.project.SceneArtifact.SceneArtifactMission).steps[0]));
    check(weld.path.length == 4, "the post's step is a path of four sides");
    final path = beads.beadOf(0);
    var strayed = 0.0;
    var restarts = 0;
    final limit = Present.of(simulation.activeSession()).simulationTime() + 120;
    while (mission.completed < 1 && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      if (mission.failure
        != null) {
        throw 'the post weld failed after ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}';
      }
      if (welder.reading().arc) {
        // The tip is over some side (the bead decides which); how far from its line is the smallest distance to any side.
        final tip = beads.toFrame(0, welder.tip());
        var best = 1e9;
        for (bead in path.beads) {
          final relative = [for (axis in 0...3) tip[axis] - bead.start[axis]];
          final along = relative[0] * bead.tangent[0] + relative[1] * bead.tangent[1] + relative[2] * bead.tangent[2];
          final clamped = Math.min(bead.length, Math.max(0.0, along));
          final off = Math.sqrt(Math.pow(relative[0] - bead.tangent[0] * clamped,
            2) + Math.pow(relative[1] - bead.tangent[1] * clamped,
            2) + Math.pow(relative[2] - bead.tangent[2] * clamped,
            2));
          best = Math.min(best, off);
        }
        strayed = Math.max(strayed, best);
      }
    }
    check(mission.completed >= 1,
      'the post weld finishes within ${Present.of(simulation.activeSession()).simulationTime()} s');
    restarts = mission.weldRestarts();
    check(restarts == 0, 'the post is welded without losing the arc ($restarts restarts)');
    check(strayed < 0.0015, 'the wire tip stayed within ${strayed * 1000} mm of the post\'s seams');
    final legs:Array<Float> = [];
    for (bead in path.beads) {
      final leg = bead.meanLeg(0.3, 0.7);
      legs.push(Math.fround(leg * 10000) / 10);
      check(Math.abs(leg - weld.legSize) <= 0.0006,
        'a side\'s bead leg ${leg * 1000} mm is within 0.6 mm of the ${weld.legSize * 1000} mm asked for');
      check(bead.extent() > bead.length - 0.004,
        'a side is welded from corner to corner (${bead.extent() * 1000} mm of ${bead.length * 1000})');
    }
    check(path.gaps() == 0 && path.stray < 0.1 * path.deposited,
      "the post's bead has no gap and little missed the seams");
    println('robot welder: post of four sides in one step: ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s, tip within ${Math.fround(strayed * 10000) / 10} mm, legs ${legs.join("/")} mm');
    simulation.clear();
    cell.session.dispose();
  }

  /**
   * A seam the torch holds the wire clear of the work never strikes: the supply faults for want of an arc, the weld retries
   * its limited restarts, and then the mission stops with the reason, the arc out and no metal laid.
   */
  public static function checkWeldInTheAir(_root:String):Void {
    final generated = RobotWelderSceneFixture.loadSeam();
    final work:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    final seam:SceneArtifactWeld = Present.of(WeldingArtifact.weld(work.steps[0]));
    // Move the seam off the work, 30 mm out of the corner on its open side: the torch follows it 30 mm above the plate and
    // 30 mm from the upright.
    for (end in [seam.path[0].start, seam.path[0].stop]) {
      end.position[1] += 0.03;
      end.position[2] += 0.03;
    }
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the welding cell builds: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    final welder = materia.process.session.SimulatedToolsSessionProvider.welder(simulation);
    final beads = materia.process.session.MissionSessionProvider.beads(simulation);
    if (mission == null
      || welder == null || beads == null) {
      throw "the welding cell has no mission, welder or weld metal";
    }
    var faults = 0;
    var previous = 0;
    final limit = Present.of(simulation.activeSession()).simulationTime() + 120;
    while (mission.failure == null && Present.of(simulation.activeSession()).simulationTime() < limit) {
      simulation.step();
      final fault = welder.reading().fault;
      if (fault != 0 && previous == 0) faults++;
      previous = fault;
    }
    final failure = mission.failure;
    check(failure != null && failure.contains("restarts"),
      "a weld in the air gives up after its restarts: " + failure);
    check(faults >= 3, "the supply faulted for want of an arc each time ($faults)");
    check(!welder.reading().arc && beads.beadOf(0).deposited == 0.0, "no arc burned and no metal was laid");
    println('robot welder: a seam in the air: ${failure} after ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s, $faults no-arc faults');
    simulation.clear();
    session.dispose();
  }

  public static function checkRobotWelderOn(_root:String, backend:Int, label:String):Void {
    final generated = RobotWelderSceneFixture.loadSeam();
    final tools = generated.robotTools;
    check(tools != null && tools.length == 1 && tools[0].kind == "torch" && WeldingArtifact.torch(tools[0]) != null,
      "the cell carries a torch tool");
    final work:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    check(work != null && work.steps.length == 1 && work.steps[0].kind == "weld", "the cell's mission welds one seam");
    final seam:SceneArtifactWeld = Present.of(WeldingArtifact.weld(work.steps[0]));
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the welding cell builds in the simulation: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    final welder = materia.process.session.SimulatedToolsSessionProvider.welder(simulation);
    final beads = materia.process.session.MissionSessionProvider.beads(simulation);
    if (mission == null
      || welder == null || beads == null) {
      throw "the welding cell has no mission, welder or weld metal";
    }
    simulation.step();
    final restPose = welder.reading();
    check(!restPose.arc && restPose.fault == 0 && !restPose.touch,
      "the torch rests with its arc out, no fault and no touch");
    final path = beads.beadOf(0);
    final bead = path.beads[0];
    final target = seam.legSize;
    final log:Array<String> = [];
    for (run in 0...2) {
      if (run == 1) {
        check(simulation.reset(), "the welding cell resets");
        check(path.covered() == 0 && path.deposited == 0, "a reset leaves the workpiece bare");
        check(session.scene.runtimePartNodes("project:" + seam.metal).length == 0,
          "a reset takes the bead off the weld metal part");
        simulation.step();
      }
      var lost = false;
      var established = 0;
      var current = 0.0;
      var peak = 0.0;
      var lowest = 1e9;
      var previousArc = false;
      var ignited = 0.0;
      var strayed = 0.0;
      var startDwellTicks = 0;
      var craterDwellTicks = 0;
      final limit = Present.of(simulation.activeSession()).simulationTime() + 90;
      while (mission.completed < 1 && Present.of(simulation.activeSession()).simulationTime() < limit) {
        simulation.step();
        final failure = mission.failure;
        if (failure
          != null) {
          throw 'run $run: the weld failed after ${Present.of(simulation.activeSession()).simulationTime()} s: $failure';
        }
        final reading = welder.reading();
        // Observe the actual host barriers, after their native plans finish, rather than inferring dwell from cycle time.
        final torch = mission.welding;
        final active:Null<materia.process.WeldingPlanRunner> = torch == null ? null : cast(torch.runner,
          materia.process.WeldingPlanRunner);
        if (active != null) {
          if (active.motion.progress().barrier is Dwell(seconds)) {
            check(Math.abs(seconds - 0.15) < 1e-8, "executed weld dwell preserves recipe duration");
            if (bead.extent() < bead.length / 2) startDwellTicks++;
            else craterDwellTicks++;
          }
        }
        if (reading.arc) {
          // How far the wire tip strays from the seam line while the arc burns.
          final tip = beads.toFrame(0, welder.tip());
          final relative = [for (axis in 0...3) tip[axis] - bead.start[axis]];
          final along = relative[0] * bead.tangent[0] + relative[1] * bead.tangent[1] + relative[2] * bead.tangent[2];
          final off = Math.sqrt(Math.max(0.0,
            relative[0] * relative[0] + relative[1] * relative[1] + relative[2] * relative[2] - along * along));
          strayed = Math.max(strayed, off);
          established++;
          current = reading.currentA;
          peak = Math.max(peak, current);
          lowest = Math.min(lowest, current);
          if (!previousArc && ignited == 0.0) ignited = Present.of(simulation.activeSession()).simulationTime();
        }
        previousArc = reading.arc;
        // The second run loses the arc once, half way along the seam: the supply drops out for a moment.
        if (run == 1 && !lost && bead.extent() > bead.length / 2) {
          welder.supplyReady = false;
          simulation.step();
          welder.supplyReady = true;
          lost = true;
        }
      }
      check(mission.completed >= 1,
        'run $run: the weld finishes within 90 s (${mission.stepIndex}, ${Present.of(simulation.activeSession()).simulationTime()} s)');
      // The bead is shown on the weld metal part, one mesh chunk per 20 mm of seam, once the last growth is meshed.
      for (_ in 0...15) simulation.step();
      final shown = session.scene.runtimePartNodes("project:" + seam.metal).length;
      check(shown == Math.ceil(bead.count / WeldBeads.CHUNK), 'run $run: the weld metal shows as $shown mesh chunks');
      final reading = welder.reading();
      check(!reading.arc && reading.fault == 0, 'run $run: the arc is out and the welder is clear afterwards');
      check(established > 100, 'run $run: the arc was established for ${established} ticks');
      check(peak > 200 && peak < 300, 'run $run: the arc ran near 250 A, peaking at $peak A');
      check(strayed < 0.002,
        'run $run: the wire tip stayed within ${strayed * 1000} mm of the seam while the arc burned');
      // The bead: the leg reached is a result, compared with the leg asked for; the bead runs the seam's length.
      final achieved = bead.meanLeg(0.15, 0.85);
      final range = bead.legRange(0.15, 0.85);
      check(Math.abs(achieved - target) <= 0.0005,
        'run $run: the bead leg ${achieved * 1000} mm is within 0.5 mm of the ${target * 1000} mm asked for');
      check(bead.gaps() == 0, 'run $run: the bead has no gap (${bead.gaps()} stations bare)');
      check(Math.abs(bead.extent() - bead.length) <= 0.004,
        'run $run: the bead is ${bead.extent() * 1000} mm long on a ${bead.length * 1000} mm seam');
      check(path.stray < 0.1 * path.deposited,
        'run $run: little metal missed the seam (${path.stray / path.deposited})');
      var overlap = 0;
      for (station in 0...bead.count) {
        if (bead.runs(station) >= 2) overlap++;
      }
      if (run == 0) {
        check(overlap == 0 && mission.weldRestarts() == 0,
          'run 0: an undisturbed weld has no restart and no overlap');
      }
      else {
        check(mission.weldRestarts() == 1, 'run 1: the weld restarted once (${mission.weldRestarts()})');
        check(overlap >= 1 && overlap <= 5, 'run 1: the restart overlaps the bead by $overlap mm');
        check(range.max <= target + 0.001,
          'run 1: restart peak ${range.max * 1000} mm stays within 1 mm of the target');
      }
      if (run == 0) {
        check(startDwellTicks >= 14 && craterDwellTicks >= 14,
          'both 0.15 s dwells execute: start $startDwellTicks ticks, crater $craterDwellTicks ticks');
      }
      log.push('run $run: ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s, leg ${Math.fround(achieved * 10000) / 10} mm '
        + '(${Math.fround(range.min * 10000) / 10}..${Math.fround(range.max * 10000) / 10}), bead ${Math.round(bead.extent() * 1000)} mm, '
        + '${established} ticks of arc up to ${Math.round(peak)} A, tip within ${Math.fround(strayed * 10000) / 10} mm of the seam, ${overlap} mm overlap, ${mission.weldRestarts()} restarts, stray '
        + '${Math.round(100 * path.stray / path.deposited)}%, dwells $startDwellTicks/$craterDwellTicks ticks');
    }
    simulation.clear();
    session.dispose();
    for (line in log) println('robot welder ($label): ' + line);
  }
}
