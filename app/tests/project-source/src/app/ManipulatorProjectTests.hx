package app;

import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkLimitsFromDrives;
import app.ProjectSourceTestSupport.handlingRunner;
import app.ProjectSourceTestSupport.heldSnapshot;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.ProjectSourceTestSupport.rotateVector;
import app.ProjectSourceTestSupport.singleHandlingChannel;
import app.WelderProjectTests.checkWholeWeldment;
import app.project.ProjectDocumentSession;
import app.scene.EditorSceneTree;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.robotics.CobotClass;
import materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind;
import materia.process.session.MissionPlayer;
import materia.project.SceneArtifact;
import materia.project.scene.SceneObjectData;
import materia.robot.model.JointType;
import materia.robot.model.SteadyLoads;
import materia.robot.world.RobotWorld;
import materia.sim.runtime.AssemblyRobotBuilder;
import materia.sim.ui.ApplicationSimulation;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.sim.ui.ApplicationSimulation) @:access(materia.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class ManipulatorProjectTests {
  /**
   * The arm's hierarchy is its authored assembly: functional groups (the base, one group per joint, the tool, the cell's
   * workholding) rather than its 20-deep joint tree, and the derived sets beside it.
   */
  static function checkArmHierarchy(session:ProjectDocumentSession):Void {
    final tree = EditorSceneTree(session.scene, session.projectAssemblyDefinition);
    function children(key:String):Array<String> return [for (index in 0...tree.childCount(key)) tree.childKeyAt(key,
      index)];
    final top = children("scene");
    check(top.join(",") == "assembly:robot-arm,set:robot-arm:all",
      "the hierarchy starts at the arm's assembly and its sets (" + top.join(",") + ")");
    final group = "assembly:robot-arm:";
    final groups = [
      "Base and pedestal",
      "Joint 1",
      "Joint 2",
      "Joint 3",
      "Joint 4",
      "Joint 5",
      "Joint 6",
      "Tool interface",
      "Electrical",
      "Tool",
      "Workholding"
    ];
    check(children("assembly:robot-arm").join(",") == [for (name in groups) group + name].join(","),
      "the arm's functional groups, base to tool (" + children("assembly:robot-arm").join(",") + ")");
    function members(name:String,
        ids:Array<String>):Void check(children(group + name).join(",") == [for (id in ids) "project:" + id].join(","),
      '$name holds ${ids.join(", ")} (' + children(group + name).join(",") + ")");
    members("Base and pedestal", ["pedestal", "baseFlange"]);
    members("Joint 1", ["joint1", "turret", "gearbox1"]);
    members("Workholding", ["table", "padPick", "padPlace", "workpiece"]);
    final sets = children("set:robot-arm:all");
    for (name in ["kind:Electrical", "kind:Made", "kind:Purchased", "moves:j1", "moves:j6"]) {
      check(sets.contains("set:robot-arm:" + name),
        'the derived sets include $name (' + sets.join(",") + ")");
    }
    check(tree.isGroup(group + "Joint 1") && !tree.isGroup("project:turret"), "groups are not selectable objects");
    check(tree.initiallyExpanded(group + "Base and pedestal") && !tree.initiallyExpanded(group + "Joint 1"),
      "the base group starts open and the joint groups collapsed");
    session.scene.select("project:turret");
    check(tree.initiallyExpanded(group + "Joint 1"), "selecting a part opens the group that holds it");
    session.scene.select("project:pedestal");
    check(!tree.initiallyExpanded(group + "Joint 1"), "the tree derives expansion directly from the current selection");
  }

  /**
   * The IK drag the viewport starts when a jointed part is pressed: the suction cup follows a target
   * pulled 3 cm, the drag commits as one undoable edit, a far target is reported and cancelled, and a
   * part with no joint above it cannot be dragged.
   */
  static function checkArmDrag(session:ProjectDocumentSession, metresPerUnit:Float):Void {
    final definition = session.projectAssemblyDefinition;
    final before = session.projectAssemblyState;
    if (definition == null || before == null) throw "robot arm has no assembly state";
    final cup = AssemblyState(definition, before).worldPose("tool/cup");
    final start = [cup.x * metresPerUnit, cup.y * metresPerUnit, cup.z * metresPerUnit];
    final drag = session.beginAssemblyDrag("project:tool/cup", start);
    check(drag != null, "pressing the suction cup starts an IK drag");
    for (step in 1...16) {
      Present.of(drag).update(start[0] + 0.002 * step, start[1], start[2]);
      check(Present.of(drag).following(), 'the cup follows each small pull (${Present.of(drag).message()})');
    }
    final held = Present.of(drag).grabbedPoint();
    check(Math.abs(held[0] - (start[0] + 0.03)) < 1e-5
      && Math.abs(held[1] - start[1]) < 1e-5 && Math.abs(held[2] - start[2]) < 1e-5,
      'the cup ends 3 cm along x ($held)');
    check(Present.of(drag).commit(), "releasing records the dragged pose");
    final moved = AssemblyState(definition, session.projectAssemblyState).worldPose("tool/cup");
    check(Math.abs(moved.x * metresPerUnit - (start[0] + 0.03)) < 1e-5, "the committed state holds the dragged pose");
    session.document.undo();
    final restored = AssemblyState(definition, session.projectAssemblyState).worldPose("tool/cup");
    check(Math.abs(restored.x - cup.x) < 1e-9 && Math.abs(restored.z - cup.z) < 1e-9, "undo puts the cup back");

    final far = Present.of(session.beginAssemblyDrag("project:tool/cup", start));
    Present.of(far).update(start[0] + 5.0, start[1], start[2]);
    check(!Present.of(far).following() && Present.of(far).message().contains("reach"),
      'a target 5 m away is reported (${Present.of(far).message()})');
    far.cancel();
    final untouched = AssemblyState(definition, session.projectAssemblyState).worldPose("tool/cup");
    check(Math.abs(untouched.x - cup.x) < 1e-9, "cancelling leaves the state as it was");

    final driven = Map<String, Bool>();
    for (joint in definition.joints) {
      if (joint.role
        == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) {
        driven.set(joint.child,
          true);
      }
    }
    final root = [for (occurrence in definition.occurrences) if (!driven.exists(occurrence.id)) occurrence.id][0];
    check(session.beginAssemblyDrag("project:" + root, start) == null, 'the fixed root part "$root" cannot be dragged');
  }

  /** A free part leaves the assembly robot; a joined part cannot be freed. */
  static function checkFreeParts(definition:AssemblyDefinition, physical:AssemblyPhysicalData):Void {
    // A free part is not simulated as part of the assembly; a part that is joined cannot be freed.
    final whole = AssemblySimulationBridge.toRobotModel(definition, physical);
    final freed = AssemblySimulationBridge.toRobotModel(definition, physical, null, {freeOccurrences: ["workpiece"]});
    check(whole.partLinks.exists("workpiece") && !freed.partLinks.exists("workpiece") && freed.model.links[0].mass
      < whole.model.links[0].mass && freed.model.joints.length == whole.model.joints.length,
      "a free part leaves the assembly robot without its mass or its link");
    var message = "";
    try AssemblySimulationBridge.toRobotModel(definition,
      physical, null, {freeOccurrences: ["turret"]}) catch (error:Exception) message = '$error';
    check(message.contains("cannot be joined"), "a joined part cannot be freed: " + message);
  }

  /**
   * The arm example opens with its suction tool and its mission, and on MuJoCo the arm works it: picks
   * the workpiece off its pad, sets it on the other, and brings it back, each pick confirmed by the
   * tool's vacuum sensor, and a reset puts the workpiece back for the next run.
   */
  public static function checkCobotArms(root:String, ?sizes:Array<Int>):Void {
    _ = root;
    for (size in sizes ?? [500, 850, 900, 1300]) {
      final generated = CobotArmFixture.load(CobotArmFixture.sizeClass(size));
      check(generated.robotMotions == null || generated.robotMotions.length == 0,
        "the cobot runs its declared mission through the planner");
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final joints = ["j1", "j2", "j3", "j4", "j5", "j6"];
      checkLimitsFromDrives(session, joints, "the cobot");
      final world = RobotWorld();
      final simulation = ApplicationSimulation(world, plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "cobot builds: " + simulation.error);
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "The cobot preview has no looping mission";
      final indexes:Array<Int> = [];
      for (name in joints) {
        var found = -1;
        for (i in 0...mission.robot.model.joints.length) {
          if (mission.robot.model.joints[i].name == name) found = i;
        }
        check(found >= 0, 'the cobot has joint $name');
        indexes.push(found);
      }
      var worst = 0.0;
      var ticks = 0;
      final peak = [0.0, 0, 0, 0, 0, 0];
      while (mission.completed < 3 && Present.of(simulation.activeSession()).simulationTime() < 90) {
        simulation.step();
        ticks++;
        if (mission.failure != null) throw 'Cobot $size mission: ${mission.failure}';
        final seen = mission.robot.robot.snapshot();
        check(seen.faultCode == 0, "the cobot runtime stays healthy");
        for (i in 0...indexes.length) {
          final index = indexes[i];
          final error = Math.abs(seen.positions.get(index) - seen.setpointPositions.get(index));
          peak[i] = Math.max(peak[i], error);
          worst = Math.max(worst, error);
        }
        for (contact in mission.simulation.robotContacts(mission.robot.runtime)) {
          if (contact.active
            && contact.distance < -1e-5 && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.RobotLink) {
            throw 'Cobot $size self collision: links ${contact.linkIndex}, ${contact.otherLink}, ${contact.distance} m';
          }
        }
      }
      check(mission.completed >= 3, 'cobot $size completes its motion: ${mission.completed} steps');
      println('cobot $size peaks rad: $peak');
      check(worst < 0.001, 'cobot $size joint tracking below 1 mrad, got $worst rad');
      println('cobot $size: ${Present.of(simulation.activeSession()).simulationTime()} s, peak joint tracking ${worst * 1000} mrad, $ticks ticks');
      simulation.dispose();
      session.dispose();
    }
  }

  /** Cartesian displacement of the new stepper holds up to their holding torque, plus one emitted step (RF13b).
   * K_rotor = holdingTorque * fullSteps / 4, hence the holding-torque angle is 4 / fullSteps radians.
   * Parallel motors share an axis: its worst displacement is bounded by the largest motor displacement through its
   * transmission. Independent Cartesian axes combine in quadrature. The separate placement and no-stall checks remain.
   */
  static function stepperHoldDisplacement(model:materia.robot.model.RobotModel):Float {
    var squared = 0.0;
    for (load in materia.robot.model.DriveLoads.basic(model)) {
      if (load.sliding) {
        var error = 0.0;
        for (motor in load.motors) {
          final drive = motor.actuator.drive;
          final stepper = drive?.stepper();
          if (stepper == null || !stepper.hasTorqueData()) continue;
          final microsteps = motor.actuator.microsteps;
          if (microsteps == null || microsteps <= 0) throw "A stepper hold bound needs the driver microsteps";
          final phase = 4.0 / stepper.fullStepsPerRevolution;
          final step = 2.0 * Math.PI / (stepper.fullStepsPerRevolution * microsteps);
          error = Math.max(error, (phase + step) / Math.abs(motor.ratio));
        }
        squared += error * error;
      }
    }
    return Math.sqrt(squared);
  }

  /** Runs the actual Cartesian picker mission and measures its placement and drive budget. */
  public static function checkGantryPicker(_root:String,
      yaw:Bool = false, paced:Bool = false, startup:Null<String> = null):Void {
    final generated = GantryPickerSceneFixture.load(yaw);
    final definition:AssemblyDefinition = Present.of(generated.assemblyDefinition);
    if (startup == "far") {
      // A displaced authored pose retains known counter coordinates. Unknown-origin
      // cold starts outside the runtime search window are checked separately below.
      final displaced = AssemblyState(definition, generated.assemblyState);
      displaced.setJoint("x", 300);
      displaced.setJoint("y", 200);
      generated.assemblyState = displaced.record();
    } else if (startup == "unreferenced") {
      if (generated.missions == null) throw "Picker startup test needs a mission";
      generated.missions[0].powerUpOffsets = [{joint: "x", offset: 0.3}, {joint: "y", offset: 0.2}];
    }
    final placement = AssemblyState(definition, generated.assemblyState);
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    try {
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "gantry picker builds: " + simulation.error);
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "gantry picker has no mission";
      final handlingChannel = singleHandlingChannel(mission);
      final initialHandling = handlingRunner(mission, handlingChannel);
      final toolKinematics = mission.handling.kinematics.get(handlingChannel);
      if (toolKinematics == null) throw "gantry picker has no tool kinematics";
      final toolLink = toolKinematics.link;
      var motion = initialHandling.motion;
      final model = mission.robot.model;
      final holdDisplacement = stepperHoldDisplacement(model);
      check(motion.compiler.solver.jointCount() == (yaw ? 4 : 3), "picker plans XYZ and its selected C head");
      final restoredModel =
        materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(model));
      for (contact in model.switches) {
        if (contact.role == "home") {
          final restored = [for (candidate in restoredModel.switches) if (candidate.id == contact.id) candidate][0];
          check(restored.homeAfter.join("/") == contact.homeAfter.join("/"),
            "RobotModel codec preserves home dependencies");
          final name = contact.joint.split("/").pop();
          if (name == "x" || name == "y") {
            check(contact.homeAfter.length == 1
              && contact.homeAfter[0].split("/").pop() == "z",
              "picker retains machine-authored Z clearance dependencies through serialization and runtime compilation");
          }
        }
      }
      for (index in 0...motion.jointIndices.length) {
        final joint = model.joints[motion.jointIndices[index]];
        final coupled = model.coupledLimits(joint.id, SteadyLoads());
        check(motion.compiler.maxVelocity[index] <= coupled.requireVelocity() + 1e-9,
          "picker planner respects coupled speed on " + joint.id);
        if (coupled.maxAcceleration != null) {
          check(motion.compiler.maxAcceleration[index]
            <= coupled.requireAcceleration() + 1e-9,
            "picker planner respects coupled acceleration on " + joint.id);
        }
        else {
          check([for (assumption in motion.compiler.planningAssumptions)
            if (assumption.contains('joint "${joint.id}" acceleration')) assumption].length == 1,
            "picker states the assumed acceleration for a servo without a derived cap");
        }
      }
      function pose(id:String):materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual {
        final found = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id == id) entry];
        if (found.length != 1) throw "picker has no unique pose for " + id;
        return found[0];
      }
      check(mission.statusLabel() == "Waiting for home switches", "picker explains its startup wait");
      if (paced) simulation.start();
      var lastReport = std.time.Clock.unixTime();
      final homingPhases = Map<String, Float>();
      var lastDone = 0;
      var placed = 0;
      var bytes = 0.0;
      var measuredTicks = 0;
      var previousPlan:Null<materia.motion.trajectory.ExecutionPlan> = null;
      var planned = 0;
      final supports:Array<{object:Int, x:Float, y:Float, z:Float}> = [];
      for (index in 0...6) {
        final carton = simulation.environmentObject("project:box" + index);
        if (carton == null) throw "picker has no carton body";
        for (seatId in ["infeedSeat" + index, "slot" + index]) {
          final seat = placement.worldConnector(seatId, "top");
          supports.push({
            object: carton.handle.rawValue,
            x: seat.x * generated.metresPerUnit,
            y: seat.y * generated.metresPerUnit,
            z: seat.z * generated.metresPerUnit
          });
        }
      }
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < 600) {
        final homeView = @:privateAccess mission.homing;
        if (homeView != null && homeView.homingStatus() != "Complete") {
          final key = homeView.homingAxis() + ":" + homeView.homingStatus();
          homingPhases.set(key, (homingPhases.exists(key) ? homingPhases.get(key) : 0.0) + simulation.timestep);
        }
        final before = std.memory.Collector.allocatedBytes().toFloat();
        final priorPlan = motion.executor.plan;
        if (paced) {
          simulation.runTicks(1);
          std.time.Clock.sleep(simulation.timestep);
          if (std.time.Clock.unixTime() - lastReport >= 5) {
            lastReport = std.time.Clock.unixTime();
            println('picker realtime: t=${Present.of(simulation.activeSession()).simulationTime()} completed=${mission.completed} homing=${mission.homingSeconds} status=${mission.statusLabel(true)} failure=${mission.failure}');
          }
        } else {
          simulation.step();
        }
        final currentHandling = handlingRunner(mission, handlingChannel);
        motion = currentHandling.motion;
        final allocated = std.memory.Collector.allocatedBytes().toFloat() - before;
        if (mission.failure != null) {
          final failed = mission.robot.runtime.snapshot();
          if (startup == "unreferenced") {
            check(Present.of(mission.failure).contains("search reached its travel boundary without a switch"),
              "Unknown-origin startup outside the coordinate search window faults safely: " + mission.failure);
            simulation.clear();
            session.dispose();
            println("picker unreferenced startup: bounded search refusal passed");
            return;
          }
          throw 'gantry picker mission: ${mission.failure}; time=${Present.of(simulation.activeSession()).simulationTime()} names=${mission.robot.robot.description().joints} offsets=${[for (joint in 0...failed.q.length) mission.robot.runtime.referenceOffset(joint)]} q=${failed.q.toArray()} setpoint=${mission.robot.robot.snapshot().setpointPositions.toArray()}';
        }
        final plan = motion.executor.plan;
        // Planning happens on a worker. Measure ordinary execution ticks separately from plan admission.
        if (priorPlan != null && plan == priorPlan) {
          bytes += allocated;
          measuredTicks++;
        }
        if (plan != null && plan != previousPlan) {
          previousPlan = plan;
          planned++;
          check(plan.checked != null, "every picker plan has a drive check");
          for (sample in 0...101) {
            final state = plan.evaluate(plan.durationSeconds * sample / 100);
            for (axis in 0...state.velocities.length) {
              check(Math.abs(state.velocities[axis])
                <= motion.compiler.maxVelocity[axis] * 1.000001 + 1e-9,
                "picker planned speed remains within its coupled limit");
            }
          }
        }
        for (contact in mission.simulation.robotContacts(mission.robot.runtime)) {
          if (!contact.active || contact.distance >= -0.0005) continue;
          // Tables and seats belong to the fixed root. Cartons settle on their
          // own authored pads; allow only shallow, vertical support there. The
          // fixed root reports it against the carton, and a held carton reports
          // the same support as a payload load on its carrying link.
          var supported = false;
          // Reserve open-loop holding displacement in addition to the contact compliance.
          final supportDepth = currentHandling.pressDepth + 0.002 + holdDisplacement;
          final carton = if (contact.carriedObject != 0) contact.carriedObject else if (contact.linkIndex == 0
            && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object) contact.otherObject else 0;
          final onFixedRoot = contact.carriedObject == 0
            || (contact.otherKind == materia.robot.runtime.RobotContactOtherKind.RobotLink && contact.otherLink == 0);
          if (carton != 0 && onFixedRoot && contact.distance >= -supportDepth && Math.abs(contact.normal.z) >= 0.99) {
            for (seat in supports) {
              if (carton == seat.object
                && Math.abs(contact.position.x - seat.x) <= 0.0451 && Math.abs(contact.position.y - seat.y) <= 0.0451
                && Math.abs(contact.position.z - seat.z) <= supportDepth) {
                supported = true;
              }
            }
          }
          if (supported) continue;
          if (contact.linkIndex != toolLink) {
            final body = mission.simulation.linkPose(0, contact.linkIndex);
            for (hull in mission.robot.shapes) {
              if (hull.link == contact.linkIndex) {
                final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
                final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
                final points = hull.shape.convexVertices();
                for (vertex in 0...(points.length / 3).toInt()) {
                  final point = rotateVector(points[vertex * 3],
                    points[vertex * 3 + 1],
                    points[vertex * 3 + 2],
                    body.rotation);
                  for (axis in 0...3) {
                    lo[axis] = Math.min(lo[axis], point[axis] + body.position[axis]);
                    hi[axis] = Math.max(hi[axis], point[axis] + body.position[axis]);
                  }
                }
                final point = [contact.position.x, contact.position.y, contact.position.z];
                var near = true;
                for (axis in 0...3) {
                  if (point[axis] < lo[axis] - 0.002 || point[axis] > hi[axis] + 0.002) near = false;
                }
                if (near) {
                  println("picker contact candidate: "
                    + hull.shape.name + "; bounds=" + lo.join(",") + " / " + hi.join(","));
                }
              }
            }
          }
          // The compliant cup deliberately presses at most 3 mm into its intended grasp surface.
          check(contact.linkIndex == toolLink
            && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object && contact.distance >= -0.004,
            "picker has no unintended robot contact: link="
            + contact.linkIndex + " (" + model.links[contact.linkIndex].id + "), otherKind="
            + contact.otherKind + ", otherLink=" + contact.otherLink + ", object=" + contact.otherObject + ", distance="
            + contact.distance + ", point=" + contact.position.x + "," + contact.position.y + "," + contact.position.z
            + "; time=" + Present.of(simulation.activeSession()).simulationTime() + "; completed=" + mission.completed);
        }
        final held = materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation);
        check(held.length <= 1, "picker holds at most one carton");
        if (mission.completed == lastDone) continue;
        check(mission.completed == lastDone + 1, "picker completes each step individually");
        final step = mission.mission.steps[lastDone];
        if (step.kind == "pick") {
          final at = step.at;
          if (at == null) throw "picker pick has no carton";
          check(held.join(",") == "project:" + at.occurrence, "picker picks the intended carton");
        } else {
          check(held.length == 0, "picker releases each carton");
          for (_ in 0...50) {
            if (paced) {
              simulation.runTicks(1);
              std.time.Clock.sleep(simulation.timestep);
            } else {
              simulation.step();
            }
          }
          final at = step.at;
          if (at == null) throw "picker place has no slot";
          final seat = placement.worldConnector(at.occurrence, at.connector);
          final box = pose("project:box" + placed);
          final scale = generated.metresPerUnit;
          final error = Math.sqrt(Math.pow(box.position[0] - seat.x * scale,
            2) + Math.pow(box.position[1] - seat.y * scale,
            2) + Math.pow(box.position[2] - (seat.z * scale + 0.025),
            2));
          check(error <= 0.002, "picker carton is within 2 mm of its slot: " + error);
          final targetYaw:Float = step.yaw ?? 0.0;
          final angle = materia.spatial.Quat(box.rotation[0],
            box.rotation[1], box.rotation[2],
            box.rotation[3]).angularDistance(materia.spatial.Quat.fromAxisAngle(materia.spatial.Vec3(0, 0, 1),
            targetYaw));
          check(angle <= 2 * Math.PI / 180, "picker carton is within 2 degrees of its slot");
          placed++;
        }
        lastDone = mission.completed;
      }
      check(mission.finished && mission.completed == 12 && placed == 6,
        "picker places all six cartons: completed=" + mission.completed + ", placed=" + placed + ", plans="
        + planned + ", homing=" + mission.homingSeconds + ", time="
        + Present.of(simulation.activeSession()).simulationTime()
        + ", motion=" + motion.sessionState() + ", q=" + mission.robot.runtime.snapshot().q.toArray().join(","));
      check(mission.statusLabel() == "Mission complete", "picker reports mission completion");
      check(mission.homingSeconds > 0 && mission.homingSeconds < (startup == "far" ? 100 : 15),
        "picker homes within its startup simulation budget without long backoff overruns: " + mission.homingSeconds);
      check(planned > 0 && motion.checks.plans > 0, "picker executes physically checked plans");
      check(motion.checks.count(PlanDiagnosticKind.StepperStall) == 0, "picker drive checks report no stall");
      check(measuredTicks > 0 && bytes / measuredTicks < 200000,
        "picker allocates below its assumed 200 KB execution-tick budget");
      final phaseNames = [for (key in homingPhases.keys()) key];
      std.Comparison.sort(phaseNames);
      for (key in phaseNames) println("picker homing " + key + ": " + homingPhases.get(key) + " s");
      println((yaw ? "gantry C-head yaw picker mission: " : "gantry picker mission: ")
        + Present.of(simulation.activeSession()).simulationTime() + " s, six cartons; homing " + mission.homingSeconds
        + " s; " + Math.round(bytes / measuredTicks) + " bytes per execution tick; " + planned + " plans, no stalls");
      simulation.clear();
      session.dispose();
    } catch (error:Exception) {
      simulation.clear();
      session.dispose();
      throw error;
    }
  }

  /** PP1: model extraction and all legal branches on the authored gantry examples. */
  static function checkNativeCandidateSet(numeric:materia.motion.robot.ManipulatorKinematics,
      target:materia.spatial.Transform3,
      q:Array<Float>,
      policy:materia.motion.path.OrientationPolicy,
      candidates:Array<materia.motion.robot.CartesianCandidateSampler.LatticeCandidate>):Void {
    check(candidates.length > 0, 'authored native sampler returns candidates for $policy at q=$q');
    var found = false;
    for (candidate in candidates) {
      var same = true;
      for (joint in 0...q.length) {
        if (Math.abs(candidate.q[joint] - q[joint]) > 1e-5) same = false;
      }
      found = found || same;
      final actual = numeric.forward(candidate.q);
      check(materia.motion.path.PoseMath.distance(actual, target) < 1e-6,
        "authored native candidate preserves mounted TCP position");
      check(materia.motion.robot.ToolFreedom.orientationError(actual, target, policy) < 1e-6,
        "authored native candidate satisfies orientation freedom");
      for (joint in 0...q.length) {
        final bound = numeric.manipulator.group.limitsOf(joint);
        check(candidate.q[joint] >= bound.lower - 1e-9 && candidate.q[joint] <= bound.upper + 1e-9,
          "authored native candidate respects compiled bounds");
      }
    }
    switch policy {
      case Cone(_, _):
      default:
        check(found, "authored native candidate set retains original legal configuration");
    }
  }

  /** Use exactly the same mounted tool frame as execution, without a device world. */
  static function analyticTool(generated:MachineScene):materia.robot.manipulation.Manipulator {
    final tools = generated.robotTools;
    if (tools == null || tools.length != 1) throw "Analytic fixture requires one authored tool";
    final definition = generated.assemblyDefinition;
    final physical = generated.physical;
    if (definition == null || physical == null) throw "Analytic fixture requires assembly definition and physical data";
    final converted = AssemblySimulationBridge.toRobotModel(definition, physical, generated.assemblyState);
    final frame = AssemblyRobotBuilder.mountModelFrame(converted,
      definition,
      physical.metresPerUnit,
      "analytic mounted TCP",
      tools[0].contact);
    return materia.robot.manipulation.Manipulator(converted.model, converted.model.links[0].id, frame.id);
  }

  public static function checkCartesianAnalyticExamples(_root:String):Void {
    for (fixture in [
      {example: "gantry-picker", yaw: false},
      {example: "gantry-picker", yaw: true},
      {example: "gantry-welder", yaw: false}
    ]) {
      final generated = if (fixture.example == "gantry-welder") {
        GantryWelderSceneFixture.load();
      } else {
        GantryPickerSceneFixture.load(fixture.yaw);
      };
      final group = analyticTool(generated);
      final numeric = materia.motion.robot.ManipulatorKinematics(group);
      final analytic:materia.motion.robot.AnalyticIk = materia.motion.robot.CartesianAnalyticIk(group);
      final sampler = materia.motion.robot.CartesianCandidateSampler(group);
      final before = group.numericSolveCount();
      for (sample in 0...100) {
        final q = [for (joint in 0...analytic.jointCount()) {
          final bounds = group.group.limitsOf(joint);
          final fraction = 0.5 + 0.45 * Math.sin((sample + 1) * (joint + 1) * 1.61803398875);
          bounds.lower + fraction * (bounds.upper - bounds.lower);
        }];
        final target = numeric.forward(q);
        if (sample % 10 == 0) {
          final axis = group.tcpPose(q).transformVectorVec(materia.spatial.Vec3(0, 0, 1)).toArray();
          for (policy in [
            materia.motion.path.OrientationPolicy.Fixed,
            materia.motion.path.OrientationPolicy.FreeAboutTool,
            materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(axis), 0.1)
          ]) {
            checkNativeCandidateSet(numeric,
              target,
              q,
              policy,
              sampler.sample(target, q, policy, 4, 1, 4));
          }
        }

        for (freedom in [
          materia.motion.path.OrientationPolicy.Fixed,
          materia.motion.path.OrientationPolicy.FreeAboutTool
        ]) {
          var original = false;
          for (answer in analytic.branches(target, q, freedom)) {
            var same = true;
            for (joint in 0...q.length) same = same && Math.abs(answer.q[joint] - q[joint]) < 1e-6;
            original = original || same;
            final actual = numeric.forward(answer.q);
            check(materia.motion.path.PoseMath.distance(actual, target) < 1e-6,
              "authored gantry branch preserves the mounted TCP position");
            check(materia.motion.robot.ToolFreedom.orientationError(actual, target, freedom) < 1e-6,
              "authored gantry branch preserves the permitted tool orientation");
          }
          check(original, "authored gantry analytic branches contain the original configuration");
        }
      }
      check(group.numericSolveCount() == before, "Cartesian analytic branches use no numeric pose solves");
      println('Authored ${fixture.example}/${fixture.yaw ? "yaw" : "default"}: ${analytic.family()} 200 round trips and 30 combined native sets passed');
    }
  }

  /** PP1: analytic round trips on the authored MachineKit arm, including its mounted tool. */
  public static function checkCobotAnalytic(root:String):Void {
    _ = root;
    for (size in [500, 850, 900, 1300]) {
      final generated = CobotArmFixture.load(CobotArmFixture.sizeClass(size));
      // Analytic FK/IK is model evidence. Use the same canonical assembly
      // conversion and authored flange directly, without a runtime/device world.
      final converted = AssemblySimulationBridge.toRobotModel(Present.of(generated.assemblyDefinition),
        generated.physical,
        generated.assemblyState);
      final model = converted.model;
      var arm:Null<materia.robot.manipulation.Manipulator> = null;
      for (frame in model.frames) {
        if (frame.name == "toolFlange robot flange") {
          final candidate = materia.robot.manipulation.Manipulator(model, model.links[0].id, frame.id);
          if (candidate.group.count() == 6) {
            arm = candidate;
            break;
          }
        }
      }
      if (arm == null) throw "analytic cobot has no six-joint tool chain";
      final group = arm;
      final numeric = materia.motion.robot.ManipulatorKinematics(arm);
      final analytic = materia.motion.robot.EaikAnalyticIk(arm);
      final sampler = materia.motion.robot.SerialCandidateSampler(group);
      final before = group.numericSolveCount();
      for (sample in 0...200) {
        final q = [for (joint in 0...6) {
          final bounds = arm.group.limitsOf(joint);
          final fraction = 0.5 + 0.45 * Math.sin((sample + 1) * (joint + 1) * 1.61803398875);
          bounds.lower + fraction * (bounds.upper - bounds.lower);
        }];
        final target = numeric.forward(q);
        final predicted = analytic.forward(q);
        if (sample % 10 == 0) {
          final axis = group.tcpPose(q).transformVectorVec(materia.spatial.Vec3(0, 0, 1)).toArray();
          for (policy in [
            materia.motion.path.OrientationPolicy.Fixed,
            materia.motion.path.OrientationPolicy.FreeAboutTool,
            materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(axis), 0.1)
          ]) {
            checkNativeCandidateSet(numeric,
              target,
              q,
              policy,
              sampler.sample(target, q, policy, [], {rollCount: 4, tiltRings: 1, azimuthCount: 4}));
          }
        }

        check(Math.sqrt(Math.pow(target.x - predicted.x, 2) + Math.pow(target.y - predicted.y,
          2) + Math.pow(target.z - predicted.z,
          2)) < 1e-6,
          'authored Cobot $size analytic FK');
        var found = false;
        for (branch in analytic.branches(target, q)) {
          var same = true;
          for (joint in 0...6) {
            if (Math.abs(branch.q[joint] - q[joint]) > 1e-5) same = false;
          }
          found = found || same;
        }
        check(found, 'authored Cobot $size original branch at sample $sample');
      }
      check(group.numericSolveCount() == before, "authored Cobot analytic checks use no numeric IK");
      println('Authored Cobot $size: 200 analytic round trips and 60 combined native sets passed');
    }
  }

  public static function checkRobotArmAnalytic(_root:String):Void {
    final generated = RobotArmSceneFixture.load();
    final arm = analyticTool(generated);
    final numeric = materia.motion.robot.ManipulatorKinematics(arm);
    var at = materia.spatial.Transform3.identity();
    final geometry:Array<{id:String, origin:Array<Float>, axis:Array<Float>}> = [];
    for (joint in arm.pathJoints()) {
      final frame = at.compose(materia.spatial.Transform3.fromArrays(joint.parentFramePosition,
        joint.parentFrameRotation));
      if (joint.type != materia.robot.model.JointType.Fixed) {
        geometry.push({
          id: joint.id,
          origin: frame.translation().toArray(),
          axis: frame.transformVectorVec(materia.spatial.Vec3.fromArray(joint.axis)).toArray()
        });
      }
      at = frame.compose(materia.spatial.Transform3.fromArrays(joint.childFramePosition,
        joint.childFrameRotation).inverse());
    }
    println("Authored RobotArm joint geometry " + materia.project.CanonicalJson.write(geometry));
    final analytic = materia.motion.robot.EaikKinematics(arm);
    final tolerance = materia.motion.kinematics.IkTolerance(1e-6, 1e-6);
    for (sample in 0...100) {
      final q = [for (joint in 0...6) {
        final bounds = arm.group.limitsOf(joint);
        final fraction = 0.5 + 0.45 * Math.sin((sample + 1) * (joint + 1) * 1.61803398875);
        bounds.lower + fraction * (bounds.upper - bounds.lower);
      }];
      final target = numeric.forward(q);
      final solved = analytic.solvePose(target, q, tolerance);
      if (solved == null) throw 'authored RobotArm has no analytic branch at sample $sample';
      final answer:Array<Float> = solved;
      for (joint in 0...6) {
        check(Math.abs(answer[joint] - q[joint]) < 1e-5,
          'authored RobotArm analytic branch contains original joint $joint at sample $sample');
      }
      final predicted = analytic.forward(q);
      check(Math.sqrt(Math.pow(predicted.x - target.x, 2) + Math.pow(predicted.y - target.y,
        2) + Math.pow(predicted.z - target.z,
        2)) < 1e-6,
        "authored RobotArm analytic FK matches model FK");
    }
    println("Authored MachineKit RobotArm: 100 analytic round trips passed");
  }

  /** A scene prop outside controller ownership must block a joint plan before submission. */
  public static function checkJointSceneClearance(root:String):Void {
    _ = root;
    final generated = CobotArmFixture.load(CobotClass.Reach850);
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final placement = AssemblyState(definition, generated.assemblyState);
    final flange = placement.worldPose("toolFlange");
    generated.objects.push(SceneObjectData {
      id = "joint-plan-obstacle",
      label = "Independent scene obstacle",
      type = "rectangle",
      x = flange.x * 0.001,
      y = flange.y * 0.001,
      z = flange.z * 0.001,
      width = 0.08,
      height = 0.08,
      depth = 0.08,
      collisionEnabled = true,
      dynamicBody = false,
      mass = 0.0,
      red = 1.0,
      green = 0.0,
      blue = 0.0,
      visible = true
    });
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "scene-clearance fixture builds: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    if (mission == null) throw "Scene-clearance fixture needs its joint mission";
    var ticks = 0;
    while (mission.failure == null && ticks < 300) {
      simulation.step();
      ticks++;
    }
    final failure = mission.failure;
    check(failure != null && failure.contains("joint-plan-obstacle"),
      "an independently owned scene obstacle rejects the joint plan: " + failure);
    check(mission.completed == 0, "the blocked joint plan is never completed");
    simulation.dispose();
    session.dispose();
  }

  /** A held blank's swept path follows its carrier, rather than remaining a fixed scene obstacle. */
  public static function checkHeldJointSceneClearance(root:String, nested:Bool = false):Void {
    _ = root;
    final generated = CobotArmFixture.load(CobotClass.Reach850);
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final initial = AssemblyState(definition, generated.assemblyState);
    final ending = AssemblyState(definition, generated.assemblyState);
    final task = Present.of(generated.missions)[0];
    if (task == null) throw "Held-clearance fixture needs its joint mission";
    final targets = task.steps[0].joints;
    if (targets == null) throw "Held-clearance fixture needs joint targets";
    for (target in targets) ending.setJoint(target.joint, target.position);
    task.loop = false;
    task.steps = [task.steps[0]];
    final start = AssemblyFrames.compose(initial.worldPose("toolFlange"),
      AssemblyFrames.translation(0, 0, 150));
    final finish = AssemblyFrames.compose(ending.worldPose("toolFlange"),
      AssemblyFrames.translation(0, 0, 150));
    for (held in [true, false]) {
      final point = held ? start : finish;
      generated.objects.push(SceneObjectData {
        id = held ? "held-clearance-probe" : "held-plan-obstacle",
        label = "Held clearance fixture",
        type = "rectangle",
        x = point.x * 0.001,
        y = point.y * 0.001,
        z = point.z * 0.001,
        width = 0.01,
        height = 0.01,
        depth = 0.01,
        collisionEnabled = true,
        dynamicBody = held,
        mass = held ? 0.001 : 0.0,
        red = 1.0,
        green = 0.0,
        blue = 0.0,
        visible = true
      });
    }
    if (nested) {
      generated.objects.push(SceneObjectData {
        id = "held-clearance-carrier",
        label = "Retained assembly carrier",
        type = "rectangle",
        x = start.x * 0.001 - 0.08,
        y = start.y * 0.001,
        z = start.z * 0.001,
        width = 0.01,
        height = 0.01,
        depth = 0.01,
        collisionEnabled = true,
        dynamicBody = true,
        mass = 0.001,
        red = 0.0,
        green = 1.0,
        blue = 0.0,
        visible = true
      });
    }
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "held-clearance fixture builds: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    final object = simulation.environmentObject("held-clearance-probe");
    if (mission == null || object == null) throw "Held-clearance fixture needs its robot and loose object";
    final flange = [for (hull in mission.robot.shapes) if (hull.shape.name == "toolFlange") hull];
    if (flange.length != 1) throw "Held-clearance fixture needs one flange hull";
    final link = flange[0].link;
    final pose = mission.simulation.linkPose(mission.robotIndex, link);
    final carrier = materia.spatial.Transform3.from(materia.spatial.Vec3(pose.position[0], pose.position[1],
      pose.position[2]),
      materia.spatial.Quat(pose.rotation[0], pose.rotation[1], pose.rotation[2], pose.rotation[3]));
    final relative = carrier.inverse().compose(materia.spatial.Transform3.from(materia.spatial.Vec3(start.x * 0.001,
      start.y * 0.001, start.z * 0.001),
      materia.spatial.Quat.identity()));
    if (nested) {
      final parent = simulation.environmentObject("held-clearance-carrier");
      if (parent == null) throw "Retained clearance fixture lost its independent carrier";
      mission.simulation.holdObjectOnObject(object, parent, materia.spatial.Transform3(0.08, 0, 0));
      final forced = Map<String, String>();
      forced.set("held-clearance-carrier", mission.robot.model.links[link].id);
      function checkLeaf(snapshot:materia.cadbridge.CellCollisionSnapshot):Void {
        final leaf = [for (hull in snapshot.hulls) if (hull.member == "held-clearance-probe") hull];
        check(leaf.length > 0, "The retained child keeps its own clearance geometry");
        for (hull in leaf) {
          check(switch hull.owner {
            case Held(owner, body):
              owner == Present.of(mission).robotId() && body == Present.of(mission).robot.model.links[link].id;
            case _:
              false;
          }, "Retained child collision ownership reaches the plate's actual or planned robot link");
        }
      }
      checkLeaf(heldSnapshot(mission.cellCollisionSnapshot([], forced)));
      final parentRelative =
        carrier.inverse().compose(materia.spatial.Transform3.from(materia.spatial.Vec3(start.x * 0.001
        - 0.08, start.y * 0.001, start.z * 0.001),
        materia.spatial.Quat.identity()));
      mission.simulation.holdObjectOnLink(parent,
        mission.robotIndex,
        link,
        materia.spatial.Transform3(parentRelative.translation().x,
        parentRelative.translation().y,
        parentRelative.translation().z,
        parentRelative.rotation().x,
        parentRelative.rotation().y,
        parentRelative.rotation().z,
        parentRelative.rotation().w));
      check(mission.simulation.objectCarrier(object) == mission.simulation.objectBody(parent),
        "The child retains its physical parent instead of being rebound directly to the robot");
      checkLeaf(heldSnapshot(mission.cellCollisionSnapshot([])));
    } else {
      mission.simulation.holdObjectOnLink(object,
        mission.robotIndex,
        link,
        materia.spatial.Transform3(relative.translation().x,
        relative.translation().y,
        relative.translation().z,
        relative.rotation().x,
        relative.rotation().y,
        relative.rotation().z,
        relative.rotation().w));
      check(mission.simulation.objectCarrier(object) == mission.simulation.linkBody(mission.robotIndex, link),
        "the probe has its physical robot carrier");
    }
    var ticks = 0;
    while (mission.failure == null && ticks < 300) {
      simulation.step();
      ticks++;
    }
    final failure = mission.failure;
    check(failure != null && failure.contains("held-clearance-probe") && failure.contains("held-plan-obstacle"),
      "the carried object's future collision rejects the joint plan: " + failure);
    check(mission.completed == 0, "the blocked carried-object plan is never completed");
    simulation.dispose();
    session.dispose();
  }

  public static function checkRobotArm(_root:String):Void {
    final generated = RobotArmSceneFixture.load();
    final definition:AssemblyDefinition = cast(Present.of(generated.assemblyDefinition), AssemblyDefinition);
    final placement = AssemblyState(definition, generated.assemblyState);
    check(generated.robotMotions == null || generated.robotMotions.length == 0,
      "the arm project ships no joint tracks");
    final tools = generated.robotTools;
    check(tools != null && tools.length == 1 && tools[0].sensor != null,
      "the arm's suction tool reports on a vacuum sensor");
    final work:materia.project.SceneArtifact.SceneArtifactMission = Present.of(generated.missions)[0];
    check(work != null && work.loop == true
      && [for (step in work.steps) step.kind].join(",") == "pick,place,pick,place",
      "the arm project carries the workpiece to the other pad and back, on repeat");
    final steps = work.steps;
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    checkArmHierarchy(session);
    final armLimits = checkLimitsFromDrives(session, ["j1", "j2", "j3", "j4", "j5", "j6"], "the arm");
    final j1 = armLimits.get("j1");
    final j6 = armLimits.get("j6");
    // The 200 W servo (1.91 N m peak, 5000 rpm) through a 250:1 gearbox at 0.85; the 50 W one through 130:1.
    check(j1 != null && j6 != null && Math.abs(j1[0] - 2.094) < 0.001
      && Math.abs(j1[1] - 405.9) < 0.5 && Math.abs(j6[0] - 4.028) < 0.001 && Math.abs(j6[1] - 52.7) < 0.2,
      'the arm joints run to ${j1} and ${j6}');
    checkArmDrag(session, generated.metresPerUnit);
    checkFreeParts(definition, generated.physical);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "robot arm builds in the shared simulation: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    if (mission == null) throw "the robot arm has no mission";
    simulation.step();
    function pose(id:String):materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual {
      final found = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id == id) entry];
      check(found.length == 1, 'robot arm publishes a pose for $id');
      return found[0];
    }
    final startPoses = simulation.capturePresentationSnapshot().environment;
    check([for (entry in startPoses) if (entry.id.startsWith("project:")) entry].length
      == definition.occurrences.length,
      "robot arm publishes a pose for every part, tool and free workpiece included");
    final startWork = pose("project:workpiece").position.copy();
    var lift = 0.0;
    var lastDone = 0;
    final log:Array<String> = [];
    var previousPlanningSeconds = 0.0;
    var previousIkSolves = 0;
    while (mission.completed < steps.length && Present.of(simulation.activeSession()).simulationTime() < 120) {
      simulation.step();
      final failure = mission.failure;
      if (failure != null) throw 'the arm mission failed after ${mission.completed} steps: $failure';
      final held = materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation);
      check(held.length == 0 || held.join(",") == "project:workpiece",
        "only the workpiece is ever held (" + held.join(",") + ")");
      lift = Math.max(lift, pose("project:workpiece").position[2] - startWork[2]);
      if (mission.completed == lastDone) continue;
      final step = steps[lastDone];
      if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK") == "1") {
        final handling = handlingRunner(mission, singleHandlingChannel(mission));
        final metrics = handling.motion.planningMetrics();
        println("PROCESS_PATH_RUN " + materia.project.CanonicalJson.write({
          example: "handling",
          backend: ApplicationSimulation.MUJOCO,
          run: mission.completed,
          planningSeconds: metrics.seconds - previousPlanningSeconds,
          numericIkSolves: metrics.numericIkSolves - previousIkSolves
        }));
        previousPlanningSeconds = metrics.seconds;
        previousIkSolves = metrics.numericIkSolves;
      }
      if (step.kind == "pick") {
        check(held.join(",") == "project:workpiece", 'step $lastDone picks the workpiece up');
      } else {
        check(held.length == 0, 'step $lastDone lets the workpiece go');
        for (_ in 0...50) simulation.step();
        final at:materia.project.SceneArtifact.SceneArtifactPlace = Present.of(step.at);
        final seat = placement.worldConnector(at.occurrence, at.connector);
        final metres = generated.metresPerUnit;
        final piece = pose("project:workpiece").position;
        final off = Math.sqrt(Math.pow(piece[0] - seat.x * metres, 2) + Math.pow(piece[1] - seat.y * metres, 2));
        check(off < 0.01, 'step $lastDone sets the workpiece ${off} m from the centre of ${at.occurrence}');
        check(piece[2] > seat.z * metres && piece[2] < seat.z * metres + 0.05,
          'step $lastDone leaves the workpiece standing on ${at.occurrence} (centre at ${piece[2]} m)');
      }
      log.push('${step.kind} ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)}');
      lastDone = mission.completed;
    }
    check(mission.completed >= steps.length,
      'the arm runs its whole round in two minutes, finished ${mission.completed} steps');
    check(lift > 0.05, 'the workpiece is lifted off its pad (rose at most $lift m)');
    if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK") == "1") {
      println("PROCESS_PATH_QUALITY " + materia.project.CanonicalJson.write({
        example: "handling",
        backend: ApplicationSimulation.MUJOCO,
        completed: mission.completed,
        cycleSeconds: Present.of(simulation.activeSession()).simulationTime(),
        liftMetres: lift
      }));
    }
    // A reset puts the workpiece back and starts the mission over.
    check(simulation.reset(), "the arm simulation resets");
    check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0,
      "a reset holds nothing");
    simulation.step();
    final restored = pose("project:workpiece").position;
    check(Math.abs(restored[0] - startWork[0]) < 0.002 && Math.abs(restored[2] - startWork[2]) < 0.002,
      "a reset puts the workpiece back on its pad");
    var again = false;
    var until = Present.of(simulation.activeSession()).simulationTime() + 30;
    while (!again && Present.of(simulation.activeSession()).simulationTime() < until) {
      simulation.step();
      again = materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length > 0;
    }
    check(again, 'the mission picks again after a reset (${mission.failure})');
    // A reset in the middle of a step cancels that step through the robot's runtime, still answering, and the
    // mission starts over without a fault.
    check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length > 0,
      "the workpiece is held when the reset comes");
    check(simulation.reset(), "the arm simulation resets with a step running");
    check(mission.failure == null && mission.stepIndex == 0 && mission.completed == 0,
      'a reset mid-step starts the mission over without a failure (${mission.failure})');
    var thrice = false;
    until = Present.of(simulation.activeSession()).simulationTime() + 30;
    while (!thrice && Present.of(simulation.activeSession()).simulationTime() < until) {
      simulation.step();
      thrice = materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length > 0;
    }
    check(thrice && mission.failure == null, 'the mission picks again after a reset mid-step (${mission.failure})');
    session.dispose();
    println('robot arm mission: ${log.join(", ")} s');
  }

  /**
   * The welding cell opens with its torch and a mission that welds one T-joint fillet. On MuJoCo the arm welds it: the
   * simulated welder lights the arc at the seam's start, the torch follows the seam, and the bead the welder deposited
   * reaches the leg the weldment asked for along the seam's length. A second run loses the arc part-way: the weld is
   * interrupted, the torch re-approaches and restarts with an overlap, and the bead is continuous.
   */
  public static function checkTrackArm(root:String):Void {
    final generated = TrackArmSceneFixture.loadArm();
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.workbench.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    {
      defer {
        simulation.clear();
        session.dispose();
      }
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "track arm builds: " + simulation.error);
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "Track arm has no mission";
      final handlingChannel = singleHandlingChannel(mission);
      final indices = handlingRunner(mission, handlingChannel).motion.jointIndices;
      check(indices.length == 7 && mission.robot.model.joints[indices[0]].name == "track",
        "track leads six logical arm joints");
      var travel = 0.0;
      var lastDone = 0;
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < 180) {
        simulation.step();
        check(mission.failure == null, "track positioning mission: " + mission.failure);
        final positions = mission.robot.robot.snapshot().positions;
        travel = Math.max(travel, positions.get(indices[0]));
        if (mission.completed > lastDone) {
          println('track arm positioning step ${mission.completed}: ${Present.of(simulation.activeSession()).simulationTime()} s, track ${positions.get(indices[0])} m');
          lastDone = mission.completed;
        }
      }
      check(mission.finished && mission.completed == 6, "both track stations complete");
      check(travel >= 2.9, "track carries the arm between table stations");
      final work = [for (part in simulation.capturePresentationSnapshot().environment) if (part.id
        == "project:workpiece") part];
      check(work.length == 1 && Math.abs(work[0].position[0] - 2.85) < 0.005,
        'part reaches the far landing pad (${work.length == 1 ? "" + work[0].position : "missing"})');
      final make = mission.handling.makeRunner.get(handlingChannel);
      if (make == null) throw "Track arm cannot create coordinated motion";
      final runner = make();
      check(Math.abs(runner.home[0] - 3.0) < 0.001, "handling retains its current external station");
      checkTrackArmPath(simulation, mission, runner.motion);
    }
    checkWholeWeldment(root, ApplicationSimulation.MUJOCO, "track MuJoCo", "track-arm");
  }

  static function checkTrackArmPath(simulation:ApplicationSimulation,
      mission:MissionPlayer,
      motion:materia.motion.robot.ManipulatorMotion):Void {
    final handlingChannel = singleHandlingChannel(mission);
    final solver = motion.compiler.solver;
    final entry = [0.2, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    motion.run(materia.motion.program.MotionProgram([materia.motion
      .program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(entry),
      materia.motion.MotionOptions(),
      materia.motion.program.Blend.ExactStop)]));
    var limit = Present.of(simulation.activeSession()).simulationTime() + 60;
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < limit) {
      motion.update(simulation.timestep);
      simulation.step();
    }
    check(motion.completed && motion.failure == null, "track coordinated entry: " + motion.failure);
    final start = solver.forward(entry);
    final stop = materia.spatial.Transform3(start.x + 2.6, start.y, start.z, start.qx, start.qy, start.qz, start.qw);
    final path = materia.motion.path.PosePath(materia.motion.robot.HandlingPlanRunner.FRAME,
      [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(start, 0.002, 0.02),
      materia.motion.path.PoseWaypoint(stop, 0.002, 0.02),
      materia.motion.path.OrientationPolicy.FreeAboutTool,
      0.1,
      0.08)]);
    // 1.2 m conservatively bounds this arm's links, joint housings and tool reach.
    check(path.length() > 2 * 1.2, "coordinated path exceeds twice the arm's reach");
    final kinematics = cast(solver, materia.motion.robot.ManipulatorKinematics);
    kinematics.preferredPosture = entry;
    check(kinematics.manipulator.external[0] && kinematics.manipulator.swivel == null,
      "coordinated planning derives the track without inventing a swivel");
    // Coordinated travel explicitly searches the rail. The handling runner's
    // default holds station axes while it picks and places at each station.
    final rail = kinematics.manipulator.group.limitsOf(0);
    final cells = Math.ceil((rail.upper - rail.lower) / (motion.compiler.perJointMaxJump[0] * 0.5)) + 1;
    final sampling = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(8,
      3,
      8,
      true,
      {externalRanges: [materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(0, rail.lower, rail.upper, cells)]});
    final coordinated =
      motion.compiler.withJointPathPlanner(materia.motion.robot.StructuredJointPathPlanner(kinematics.manipulator,
      sampling,
      null,
      null,
      {preferenceSource: kinematics}));
    motion = materia.motion.robot.ManipulatorMotion(motion.robot,
      coordinated,
      _ -> null,
      () -> ({events: [], overflow: false}),
      motion.jointIndices);
    motion.run(materia.motion.program.MotionProgram([materia.motion.program.MotionOp.FollowPath(path,
      materia.motion.robot.HandlingPlanRunner.FRAME,
      0.08,
      [])]));
    var worst = 0.0;
    var margin = Math.POSITIVE_INFINITY;
    var jump = 0.0;
    var previous = entry.copy();
    var last = entry.copy();
    limit = Present.of(simulation.activeSession()).simulationTime() + 120;
    while (!motion.completed && motion.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < limit) {
      motion.update(simulation.timestep);
      simulation.step();
      final feedback = mission.robot.robot.snapshot().positions;
      last = [for (index in motion.jointIndices) feedback.get(index)];
      final tip = mission.toolContact(handlingChannel);
      final along = Math.max(0.0, Math.min(2.6, tip.x - start.x));
      worst = Math.max(worst,
        Math.sqrt(Math.pow(tip.x - start.x - along, 2) + Math.pow(tip.y - start.y, 2) + Math.pow(tip.z - start.z, 2)));
      for (index in 1...7) {
        final bound = kinematics.manipulator.group.limitsOf(index);
        margin = Math.min(margin, Math.min(last[index] - bound.lower, bound.upper - last[index]));
        jump = Math.max(jump, Math.abs(last[index] - previous[index]));
      }
      check(Math.PI / 2 - 1.4 + last[3] < Math.PI / 2 - 0.2, "coordinated path retains its elbow branch");
      check(Math.abs(last[6] - entry[6]) < 1.0, "coordinated path retains its wrist winding");
      previous = last.copy();
    }
    check(motion.completed && motion.failure == null, "track coordinated path: " + motion.failure);
    final end = mission.toolContact(handlingChannel);
    check(Math.sqrt(Math.pow(end.x - stop.x, 2) + Math.pow(end.y - stop.y, 2) + Math.pow(end.z - stop.z, 2)) < 0.002,
      "coordinated TCP reaches its endpoint within 2 mm");
    check(worst < 0.002, 'track path error stays within 2 mm ($worst m)');
    check(last[0] - entry[0] > 0.8 * 2.6, "track supplies most of the coordinated travel");
    check(margin > 0.15 && jump < 0.05,
      'arm retains 0.15 rad posture margin without branch jumps ($margin margin, $jump jump)');
    println('track arm coordinated: 2.6 m path, ${last[0] - entry[0]} m track travel, ${worst * 1000} mm error, $margin rad posture margin, $jump rad maximum joint step');
  }
}
