package app;

import PressBrake;
import RobotKitRuntime;
import cadkit.modeling.AssemblyState;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.process.ProcessBendRule;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.process.pressbrake.PressBrakeControllerPlayer;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.PressCarrier;
import machinekit.process.pressbrake.SimulatedSheet;
import processkit.pressbrake.PressBrakeAlarm;
import processkit.pressbrake.PressBrakeChannels;
import processkit.pressbrake.PressBrakePhase;
import processkit.pressbrake.PressBrakeRobotRequest;
import processkit.tool.PressBrakeDevice;
import robotkit.core.RobotSnapshot;
import robotkit.runtime.RobotRuntimeCylinderDriveBlueprint;
import robotkit.simulation.Simulation;
import robotkit.world.RobotWorld;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.time.Clock;

@:access(machinekit.process.pressbrake.PressBrakeControllerPlayer)
@:access(machinekit.process.pressbrake.AssemblyPressBrakeMachine)
@:access(app.ApplicationSimulation)
class PressBrakeSimulationChecks {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function pressTravelTime(start:Float,
      end:Float,
      velocity:Float,
      drive:RobotRuntimeCylinderDriveBlueprint,
      closing:Bool,
      dt:Float):Float {
    var rate = nativekit.sim.MujocoSimWorld.velocityResponseRate();
    var decay = Math.exp(-rate * dt);
    var position = start, elapsed = 0.0;
    while ((closing ? position < end : position > end) && elapsed < 30) {
      var target = closing ? (position < drive.changePoint ? drive.approachSpeed : drive.workingSpeed)
        : -drive.returnSpeed;
      position += target * dt + (velocity - target) * (1 - decay) / rate;
      velocity = target + (velocity - target) * decay;
      elapsed += dt;
    }
    if (elapsed >= 30) throw "Hydraulic timing reference did not converge";
    return elapsed;
  }

  /** A scripted robot request uses real registration switches and measured ram feedback. */
  public static function run(root:String, withSheet:Bool, extraction:Bool = false):Void {
    var manifest = root + "/manufacturing/machinekit/examples/press-brake/materia.controllers.project.toml";
    var generated = MateriaProjectRunner.loadProject(manifest);
    var definition = generated.assemblyDefinition;
    if (definition == null) throw "Controlled press lost its assembly";
    var initial = new AssemblyState(definition, generated.assemblyState);
    var contact = initial.worldConnector("press/fingerLeft", "contact");
    var stockHeight = contact.z * generated.metresPerUnit;
    var gaugeFace = contact.y * generated.metresPerUnit;
    // One scripted step registers the rigid fixture 150 mm behind the tool line, clear of the punch;
    // deforming stock is the cell's own program (SM12, SM13).
    var cellMotion = generated.machineMotion, cellPress = cellMotion == null ? null : cellMotion.pressBrake;
    if (cellPress == null) throw "Press cell lost its press program";
    var fixturePress = new PressBrake(), fixtureGeometry = PressGeometry.of(fixturePress);
    var fixtureStation = fixturePress.toolLayout.stations()[0], fixtureInstalled = fixtureGeometry.stations()[0];
    var fixtureStock = SheetDemoParts.materialA();
    var fixtureDepth = new cadkit.sheetmetal.process.AirBending().predict(fixtureStock,
      fixtureStation.processTooling(), Math.PI / 2, 100).depth;
    var fixtureGap = fixtureInstalled.openTipHeight - fixtureInstalled.dieTopHeight;
    cellPress.steps = [{
      station: fixtureStation.id,
      gaugeXmm: 150,
      gaugeRmm: 0,
      clampTravelMm: fixtureGap - fixtureStock.thickness,
      depthTravelMm: fixtureGap + fixtureDepth,
      withdrawalMm: 20,
      holdAfterDecompression: extraction
    }];
    generated.objects.push({
      id: "registration-sheet",
      label: "Rigid registration fixture",
      type: "rectangle",
      x: 0,
      y: -1,
      z: stockHeight + 0.00075,
      width: 0.7,
      height: 0.1,
      depth: 0.0015,
      collisionEnabled: true,
      dynamicBody: false,
      mass: 0.7 * 0.1 * 0.0015 * 7850,
      red: 0.3,
      green: 0.5,
      blue: 0.6,
      visible: true
    });
    var session = new ProjectDocumentSession(null, false);
    var world = new RobotWorld();
    var simulation = new ApplicationSimulation(world);
    try {
      session.openGeneratedProject(generated, manifest);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      check(simulation.rebuild(session.sensors, session.scene, session),
        'controlled press builds: ${simulation.error}');
      var player = PressBrakeSessionProvider.player(simulation);
      if (player == null) throw "Controlled press lost its controller";
      var robot = player.assemblyRobot();
      var jerkAxes = 0;
      for (load in robotkit.model.DriveLoads.of(robot.model, null, ["press/depth", "press/X", "press/R"])) {
        check(load.motors.length == 1, "Each press positioning axis retains its own physical drive");
        var motor = load.motors[0], servo = motor.actuator.drive == null ? null : motor.actuator.drive.servo();
        if (servo == null) throw "Press positioning axis lost its servo";
        var ratio = Math.abs(motor.ratio);
        var coefficient = motor.rotorInertia * ratio + motor.share * load.mass / (ratio * motor.efficiency);
        var expected = 2 * Math.PI * 1000 * 0.1 * servo.ratedTorque / coefficient;
        var joint = [for (entry in robot.model.joints) if (entry.id == load.axis) entry][0];
        check(Math.abs(joint.limits.requireJerk() - expected) <= expected * 1e-10,
          "Press jerk follows drive bandwidth, rated torque and the actual screw/load path");
        check(joint.limits.jerkSource.indexOf("engineering assumption, generic drive") >= 0,
          "Press jerk keeps the generic-drive provenance");
        jerkAxes++;
      }
      check(jerkAxes == 3, "Depth, X and R all carry a sourced jerk ceiling");
      var authoredMotion = session.machineMotion;
      var authoredPress = authoredMotion == null ? null : authoredMotion.pressBrake;
      if (authoredPress == null) throw "Press cell lost its press program";
      var gaugeX = -1, gaugeR = -1;
      for (i in 0...robot.model.joints.length) {
        if (robot.model.joints[i].id == "press/X") gaugeX = i;
        if (robot.model.joints[i].id == "press/R") gaugeR = i;
      }
      if (gaugeX < 0 || gaugeR < 0) throw "Controlled press lost its backgauge";
      // The idle robot cabinet reports its safety chain ready, as a robot does before any request.
      request(simulation, new PressBrakeRobotRequest());
      var ticks = 0;
      while ((player.outputs == null || !player.outputs.ready) && player.failure == null && ticks++ < 2000) {
        simulation.step();
        Clock.sleep(0.001);
      }
      check(player.failure == null && player.outputs != null && player.outputs.ready,
        'press positions before readiness: ${player.failure}; ${pressImage(player)}; ticks=$ticks');
      var stock = simulation.environmentObject("registration-sheet");
      if (stock == null) throw "Controlled press lost its registration fixture";
      for (advance in 0...20) {
        var measured = robot.robot.snapshot();
        var tip = gaugeFace + measured.positions.get(gaugeX) - 0.002 + 0.002 * (advance + 1) / 20;
        simulation.stop();
        stock.teleport(new Transform3(0, tip - 0.050, stockHeight + measured.positions.get(gaugeR) + 0.00075));
        for (_ in 0...2) simulation.step();
      }
      for (_ in 0...100) {
        var measured = robot.robot.snapshot();
        simulation.stop();
        stock.teleport(new Transform3(0, gaugeFace + measured.positions.get(gaugeX) - 0.050,
          stockHeight + measured.positions.get(gaugeR) + 0.00075));
        simulation.step();
      }
      var touching = robot.robot.snapshot();
      check(pressSignal(touching, "press/fingerLeft-contact") == 1
        && pressSignal(touching, "press/fingerRight-contact") == 1,
        'scripted fixture closes both measured registration switches: left=${pressSignal(touching, "press/fingerLeft-contact")} right=${pressSignal(touching, "press/fingerRight-contact")} X=${touching.positions.get(gaugeX)} R=${touching.positions.get(gaugeR)}');
      request(simulation, new PressBrakeRobotRequest(true, false, false, 0, false, true));
      var phases:Array<PressBrakePhase> = [];
      var phaseTimes:Array<Float> = [], phasePositions:Array<Float> = [], phaseVelocities:Array<Float> = [];
      var ramIndex = [for (i in 0...robot.model.joints.length) if (robot.model.joints[i].id == "press/Y1") i][0];
      var clock:nativekit.sim.SimSession = player.machine.session;
      var press = new PressBrake(), geometry = PressGeometry.of(press);
      var installed = geometry.stations()[0], tooling = geometry.installedStation(installed.id).processTooling();
      var referenceStock = SheetDemoParts.materialA();
      var stockMaterial = referenceStock.withProcess(new ProcessBendRule(tooling));
      var blank = SheetDemoParts.p1(stockMaterial), bend = blank.bends()[0];
      var part = withSheet ? SimulatedSheet.atContact(clock, blank, blank.flat(), bend.id, tooling, installed,
        new BendOrientation(true, false, 0), Transform3.identity(), 7850) : null;
      var nativeSimulation:Null<Simulation> = simulation.simulation;
      if (nativeSimulation == null) throw "Controlled press lost its simulation";
      var bedId = press.pressGeometryDatums().bed;
      var bed = robot.part("project:press/" + bedId);
      var carrierBody = nativeSimulation.linkBody(bed.robotIndex, bed.linkIndex);
      var activeSheet = false, physicalSamples = 0, switchesReleased = false;
      var gap = installed.openTipHeight - installed.dieTopHeight;
      var cylinders = robot.blueprint.cylinderDrives;
      if (cylinders.length == 0) throw "Controlled press lost its measured hydraulic drive";
      var hydraulic = cylinders[0];
      ticks = 0;
      while (player.failure == null && ticks++ < 3000) {
        var before = robot.robot.snapshot();
        var measuredDepth = before.positions.get(ramIndex) * 1000 - gap;
        var phase = player.outputs == null ? PressBrakePhase.Idle : player.outputs.phase;
        var closing = phase == PressBrakePhase.ClosingToClamp
          || phase == PressBrakePhase.Withdrawing
          || phase == PressBrakePhase.Working;
        if (part != null && closing && measuredDepth >= -blank.thickness()) {
          if (!activeSheet) {
            part.beginStroke(bend.id, tooling, installed, new BendOrientation(true, false, 0), Transform3.identity(),
              new PressCarrier(clock, carrierBody));
            activeSheet = true;
          }
          part.driveAtDepth(measuredDepth);
          physicalSamples++;
          if (physicalSamples % 100 == 0)
            println('Physical press sampled depth=$measuredDepth angle=${part.state().angle(bend.id)} phase=$phase');
        }
        simulation.step();
        Clock.sleep(0.001);
        if (part != null && activeSheet) {
          var contactPose = PressSheetPose.manufactured(blank, part.state(), bend.id, tooling, installed,
            new BendOrientation(true, false, 0));
          check(Math.abs(part.measuredAngle(bend.id) - contactPose.evaluation.bend(bend.id).angle) <= Math.PI / 1800,
            "Physical sheet follows the measured hydraulic depth within 0.1 degrees");
          var expected = contactPose.wall(bend.wallA).plane.origin;
          check(part.wallFrame(bend.wallA).translation().sub(new Vec3(expected.x * 0.001, expected.y * 0.001,
            expected.z * 0.001)).norm() < 0.00005, "Physical wall remains at its die contact placement");
        }
        var image = player.outputs;
        if (image == null) throw "Press lost its output image";
        if (phases.length == 0 || phases[phases.length - 1] != image.phase) {
          println('Physical press phase=${image.phase} ram=${image.ramPositionMm} samples=$physicalSamples');
          phases.push(image.phase);
          phaseTimes.push(clock.simulationTime() - clock.fixedTimestep());
          phasePositions.push(image.ramPositionMm * 0.001);
          phaseVelocities.push(before.velocities.get(ramIndex));
          if (image.phase == PressBrakePhase.Working) {
            var step = authoredPress.steps[0];
            check(Math.abs(before.positions.get(gaugeX) * 1000 - step.gaugeXmm - step.withdrawalMm) <= 0.05,
              "working waits for measured backgauge withdrawal");
          }
        }
        if (image.phase == PressBrakePhase.Working
          && pressSignal(before, "press/fingerLeft-contact") == 0
          && pressSignal(before, "press/fingerRight-contact") == 0) switchesReleased = true;
        switch robot.runtime.channelValue(PressBrakeChannels.RAM_POSITION_MM) {
          case Analog(value):
            check(Math.abs(value - image.ramPositionMm) < 1e-7, "analog ram output publishes measured millimetres");
          case _: throw "Press ram output lost its analog type";
        }
        check(image.alarm == PressBrakeAlarm.None,
          'working stroke has no interlock alarm: ${image.alarm}, phase=${image.phase}, ram=${image.ramPositionMm}; ${player.failure}');
        if (image.phase == PressBrakePhase.Withdrawing)
          request(simulation, new PressBrakeRobotRequest(true, false, false, 0, true, false));
        if (image.phase == PressBrakePhase.Bottom) break;
      }
      check(player.failure == null && player.outputs != null && player.outputs.phase == PressBrakePhase.Bottom,
        'working stroke reaches measured depth: ${player.failure}; phases=$phases');
      var atBottomSnapshot = robot.robot.snapshot();
      check(switchesReleased && pressSignal(atBottomSnapshot, "press/fingerLeft-contact") == 0
        && pressSignal(atBottomSnapshot, "press/fingerRight-contact") == 0,
        "physical withdrawal releases both registration switches");
      var bottom = player.outputs, motion = session.machineMotion;
      if (bottom == null || motion == null) throw "Controlled press lost its bottom image or authored motion";
      var pressMotion = motion.pressBrake;
      if (pressMotion == null) throw "Controlled press lost its authored loaded depth";
      check(bottom.ramPositionMm >= pressMotion.steps[0].depthTravelMm,
        "Bottom acknowledgement reaches the programmed loaded depth, without the axis positioning tolerance");
      check(phases.length == 4 && phases[0] == PressBrakePhase.ClosingToClamp
        && phases[1] == PressBrakePhase.Withdrawing
        && phases[2] == PressBrakePhase.Working
        && phases[3] == PressBrakePhase.Bottom, "measured closing signal sequence");
      var approachExpected = pressTravelTime(phasePositions[0], phasePositions[1], phaseVelocities[0], hydraulic, true,
        clock.fixedTimestep());
      var approachActual = phaseTimes[1] - phaseTimes[0];
      var workingExpected = pressTravelTime(phasePositions[2], phasePositions[3], phaseVelocities[2], hydraulic, true,
        clock.fixedTimestep());
      var workingActual = phaseTimes[3] - phaseTimes[2];
      check(Math.abs(approachActual / approachExpected - 1) <= 0.05,
        'approach timing agrees with hydraulic phases within 5%: measured=$approachActual reference=$approachExpected');
      check(Math.abs(workingActual / workingExpected - 1) <= 0.05,
        'working timing agrees with hydraulic speed within 5%: measured=$workingActual reference=$workingExpected');
      if (part != null) check(activeSheet && physicalSamples > 10,
        "Measured hydraulic working stroke must drive the physical sheet");
      if (part != null) for (_ in 0...16) {
        var settledDepth = robot.robot.snapshot().positions.get(ramIndex) * 1000 - gap;
        part.driveAtDepth(settledDepth);
        simulation.step();
      }
      var released:Null<Float> = null;
      var checkedReleased = false;
      request(simulation, new PressBrakeRobotRequest(false, false, true, 0, true, extraction));
      var returnStarted = clock.simulationTime();
      var returnSnapshot = robot.robot.snapshot();
      var returnPosition = returnSnapshot.positions.get(ramIndex);
      var returnTime:Null<Float> = null;
      var homeAcknowledgedAt:Null<Float> = null;
      var firstHomeSwitchAt:Null<Float> = null, firstUnloadedAt:Null<Float> = null;
      var minimumReturnMm = returnPosition * 1000;
      var holdEnteredAt:Null<Float> = null, holdFinishedAt:Null<Float> = null;
      var holdReadyTicks = 0, droppedEarlyClear = false, resumedExtraction = false;
      var firstHoldMm:Null<Float> = null, holdMinimumMm = Math.POSITIVE_INFINITY;
      var wiredBus = simulation.signalBus();
      if (wiredBus == null) throw "Press return lost its cabinet wiring";
      var wiredDevice = new PressBrakeDevice(wiredBus.inputFor("robotController"),
        wiredBus.valueOutputFor("robotController"), true);
      ticks = 0;
      while (player.failure == null && ticks++ < 3000) {
        simulation.step();
        Clock.sleep(0.001);
        var image = player.outputs;
        if (image == null) throw "Press lost its return output image";
        var returnElapsed = clock.simulationTime() - clock.fixedTimestep() - returnStarted;
        minimumReturnMm = Math.min(minimumReturnMm, image.ramPositionMm);
        if (firstHomeSwitchAt == null && image.atTop) firstHomeSwitchAt = returnElapsed;
        if (firstUnloadedAt == null && image.decompressed) firstUnloadedAt = returnElapsed;
        if (extraction && image.phase == PressBrakePhase.AwaitingExtraction) {
          if (holdEnteredAt == null) holdEnteredAt = clock.simulationTime();
          holdMinimumMm = Math.min(holdMinimumMm, image.ramPositionMm);
          if (wiredDevice.feedback().extractionReady) {
            var limits = authoredPress.extraction;
            if (limits == null) throw "Extraction fixture lost standstill limits";
            check(image.extractionReady && image.decompressed && !image.atTop && !image.clamping,
              "wired extraction readiness acknowledges unloaded hold independently of top");
            check(Math.abs(robot.robot.snapshot().velocities.get(ramIndex) * 1000) <= limits.stationarySpeedMmPerSecond,
              "the wired hold acknowledgement requires actual measured ram standstill");
            if (firstHoldMm == null) firstHoldMm = image.ramPositionMm;
            check(Math.abs(image.ramPositionMm - firstHoldMm) <= authoredPress.positionToleranceMm,
              "the neutral ram stays in its acknowledged hold band");
            holdReadyTicks++;
            if (holdReadyTicks >= 10 && !droppedEarlyClear) {
              request(simulation, new PressBrakeRobotRequest(false, false, false, 0, false, true));
              droppedEarlyClear = true;
            } else if (droppedEarlyClear && player.inputs != null && !player.inputs.clear && !resumedExtraction) {
              request(simulation, new PressBrakeRobotRequest(false, false, false, 0, true, false));
              resumedExtraction = true;
            }
          }
        }
        if (extraction && resumedExtraction && holdFinishedAt == null && image.phase == PressBrakePhase.Opening)
          holdFinishedAt = clock.simulationTime();
        if (part != null && released != null && !checkedReleased) {
          check(Math.abs(part.measuredAngle(bend.id) - released) <= Math.PI / 1800,
            "Native springback agrees with the released process angle");
          println('Physical hydraulic sheet: samples=$physicalSamples released=$released');
          part.dispose();
          checkedReleased = true;
        }
        if (part != null && released == null && image.decompressed) released = part.release();
        check(image.alarm == PressBrakeAlarm.None,
          'return has no alarm: ${image.alarm}; ram=${image.ramPositionMm}, top=${image.atTop}, unloaded=${image.decompressed}; ${player.failure}');
        if (returnTime == null && image.ramPositionMm <= 0)
          returnTime = clock.simulationTime() - clock.fixedTimestep() - returnStarted;
        if (homeAcknowledgedAt == null && image.atTop && image.phase == PressBrakePhase.Idle)
          homeAcknowledgedAt = clock.simulationTime() - clock.fixedTimestep() - returnStarted;
        if (image.ready) break;
      }
      if (part != null) check(checkedReleased, "The physical sheet releases after measured unloading");
      check(player.failure == null && player.outputs != null && player.outputs.ready && player.outputs.atTop,
        'press returns home and restores gauge readiness: ${player.failure}');
      if (extraction) {
        check(holdReadyTicks >= 10 && resumedExtraction && holdEnteredAt != null && holdFinishedAt != null,
          "stale clearance holds through standstill; fresh clearance resumes through the wired cabinets");
        if (holdEnteredAt == null || holdFinishedAt == null) throw "Extraction hold has no measured interval";
        var heldSeconds = holdFinishedAt - holdEnteredAt;
        println('Press extraction hold: opening travel=${returnPosition * 1000 - holdMinimumMm} mm, ready ticks=$holdReadyTicks, hold=$heldSeconds s');
        if (returnTime != null) returnTime -= heldSeconds;
      }
      var returnExpected = pressTravelTime(returnPosition, 0, returnSnapshot.velocities.get(ramIndex), hydraulic, false,
        clock.fixedTimestep());
      check(returnTime != null && Math.abs(returnTime / returnExpected - 1) <= 0.05,
        'decompression and return timing agrees with hydraulic speed within 5%: measured=$returnTime reference=$returnExpected');
      println('press return feedback: home switch=$firstHomeSwitchAt s, unloaded=$firstUnloadedAt s, minimum ram=$minimumReturnMm mm');
      robot.robot.stop(robotkit.core.StopMode.Emergency);
      simulation.step();
      simulation.step();
      check(player.failure != null && player.outputs != null
        && player.outputs.alarm == PressBrakeAlarm.RuntimeFailure && !player.outputs.ready,
        "native fault publishes a named press alarm and removes readiness");
      // Teleport establishes the object's reset pose as well as its current pose.
      // Return the scripted fixture off the gauge before resetting the machine.
      simulation.stop();
      stock.teleport(new Transform3(0, -1, stockHeight + 0.00075));
      check(simulation.reset() && player.failure == null, "reset clears the hosted press fault");
      request(simulation, new PressBrakeRobotRequest());
      ticks = 0;
      while ((player.outputs == null || !player.outputs.ready) && player.failure == null && ticks++ < 2000) {
        simulation.step();
        Clock.sleep(0.001);
      }
      check(player.outputs != null && player.outputs.ready,
        'reset repositions the press before a fresh request: ${player.failure}; image=${player.outputs == null ? "missing" : '${player.outputs.phase}'}, alarm=${player.outputs == null ? "missing" : '${player.outputs.alarm}'}; ticks=$ticks');
      request(simulation, new PressBrakeRobotRequest(true));
      simulation.step();
      check(player.outputs != null && player.outputs.alarm == PressBrakeAlarm.StrokeInterlock,
        "an unregistered request latches its interlock cause");
      robot.robot.stop(robotkit.core.StopMode.Emergency);
      simulation.step();
      check(player.failure != null && player.outputs != null
        && player.outputs.alarm == PressBrakeAlarm.StrokeInterlock,
        "native safety failure preserves the first PLC diagnosis");
      var code = 0, bits = PressBrakeChannels.alarmCodeBits();
      for (index in 0...bits.length) switch robot.runtime.channelValue(bits[index]) {
        case Digital(on): if (on) code |= 1 << index;
        case _: throw "Press alarm code bits lost their digital type";
      }
      check(code == PressBrakeChannels.alarmCode(PressBrakeAlarm.RuntimeFailure),
        "native fault forces the declared runtime-alarm wire image");
      println('press controller: measured registration, clamp, withdrawal, depth, return and fault passed; phases=$phases; approach=$approachActual/$approachExpected, working=$workingActual/$workingExpected, return=$returnTime/$returnExpected; home switch=$homeAcknowledgedAt s');
      simulation.dispose();
      session.dispose();
    } catch (error:Exception) {
      simulation.dispose();
      session.dispose();
      throw error;
    }
  }

  static function pressImage(player:PressBrakeControllerPlayer):String {
    var image = player.outputs, seen = player.inputs;
    var alarm = image == null ? "no output image" : 'alarm ${image.alarm}, phase ${image.phase}';
    return seen == null ? alarm
      : '$alarm; stroke ${seen.requestStroke}, safety ${seen.safetyReady}, top ${seen.atTop}, step ${seen.programStep}';
  }

  /** Writes a robot request image on the robot cabinet's wired outputs; the press reads it a tick later. */
  static function request(simulation:ApplicationSimulation, image:PressBrakeRobotRequest):Void {
    var bus = simulation.signalBus();
    if (bus == null) throw "Press cell lost its cabinet wiring";
    new PressBrakeDevice(bus.inputFor("robotController"), bus.valueOutputFor("robotController")).request(image);
  }

  static function pressSignal(snapshot:RobotSnapshot, id:String):Float {
    if (snapshot.faultCode != 0 || snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
      throw 'Press runtime failed while observing "$id": fault ${snapshot.faultCode}, safety ${snapshot.safety}';
    for (index in 0...snapshot.sensors.length) {
      var sensor = snapshot.sensors.get(index);
      if (sensor.sensorId == id) return sensor.values.get(0);
    }
    var observed = [for (index in 0...snapshot.sensors.length) snapshot.sensors.get(index).sensorId];
    throw 'Press simulation lost measured switch "$id"; observed ${observed.join(", ")}; fault ${snapshot.faultCode}, safety ${snapshot.safety}, positions ${snapshot.positions.toArray()}';
  }
}
