package materia.machine.process.pressbrake;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.PressStationGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.sim.SimSession;
import materia.process.pressbrake.BendRunner;
import materia.process.pressbrake.BendRunner.BendRunnerSettings;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.PressBrakeDevice;
import materia.process.session.AssemblyRobot;
import materia.machine.process.pressbrake.MissionBending.BendOperation;
import materia.machine.process.pressbrake.MissionBending.MissionBendingAdapter;
import materia.process.session.MissionProcessSkill.MissionProcessHost;
import materia.process.session.MissionHandling;
import materia.process.skill.ClampRegrip;
import materia.process.skill.Regrip;
import materia.robot.autonomy.skill.HandlePart;
import materia.robot.manipulation.Manipulator;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.skill.Skill;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.Int64;

/** Binds physical sheet stocks, installed press stations, and wall grips to mission bend and regrip steps. */
class PressBrakeMissionAdapter implements MissionBendingAdapter {

  public function new(final session:SimSession, final sheetsById:Map<String, SimulatedSheet>) {}

  public function bendSkill(step:SceneArtifactMissionStep, host:MissionProcessHost):BendOperation {
    final job = SheetBendingArtifact.bend(step);
    final at = step.at;
    final motion = host.project.machineMotion();
    final configured = motion?.pressBrake;
    final binding = SheetBendingArtifact.pressBending(configured);
    final write = host.signals.valueWriter();
    if (job == null || at == null || configured == null || binding == null || write == null
      || !host.signals.hasWiredInput()) {
      throw "Bend mission lost its stock definition, mounted frame, installed press or typed wire bus";
    }
    final bendJob = job;
    final bendAt = at;
    final controller = configured.controllerId;
    final definition = host.project.assemblyDefinition();
    if (controller == null || definition == null || host.mission.controllerId == null)
      throw "Bend mission needs explicit robot and press controller owners";
    final wires = host.project.signals();
    for (channel in PressBrakeChannels.requestDeclarations()) {
      if ([
        for (wire in wires) if (wire.name == channel.id && wire.from.controller == host.mission.controllerId
          && wire.to.controller == controller) wire
      ].length != 1) {
        throw 'Bend mission has no unique robot-to-press wire "${channel.id}"';
      }
    }
    for (channel in PressBrakeChannels.declarations(configured.extraction != null)) {
      if ([
        for (wire in wires) if (wire.name == channel.id && wire.from.controller == controller
          && wire.to.controller == host.mission.controllerId) wire
      ].length != 1) {
        throw 'Bend mission has no unique press-to-robot wire "${channel.id}"';
      }
    }
    final pressId = AssemblyRobot.idFor(definition, controller);
    final presses = [for (candidate in host.cellRobots) if (candidate.robot.id() == pressId) candidate];
    if (presses.length != 1) throw "Bend mission has no unique runtime for its press controller";
    final press = presses[0];
    final ram = [for (joint in press.model.joints) if (joint.id == configured.ramJoint) joint];
    if (ram.length != 1) throw "Bend mission lost the bound ram joint";
    final ramLink = press.model.links.indexOf(ram[0].child);
    if (ramLink < 0) throw "Bend mission lost the ram's child body";
    final records = [for (record in SheetBendingArtifact.sheets(host.project.artifactExtensions()))
      if (record.occurrence == job.stock) record];
    final stock = sheetsById.get("project:" + job.stock);
    if (records.length != 1 || stock == null) throw "Bend mission lost its unique authored physical stock";
    final bendStock = stock;
    if (job.programStep < 0 || job.programStep >= configured.steps.length)
      throw "Bend mission has no configured program step";
    final selected = configured.steps[job.programStep];
    final stations = [for (station in binding.stations) if (station.id == selected.station) station];
    if (stations.length != 1) throw "Bend mission has no unique installed process station";
    final station = stations[0];
    final tooling = ProcessTooling.fromRecord(station.tooling);
    final source = SheetDefinitionCodec.restore(records[0].graph);
    final frame = host.robot.missionFrames.get(AssemblyRobot.missionFrameName(at));
    if (frame == null) throw "Bend mission lost its mounted sheet-grip frame";
    final arm = Manipulator(host.robot.model, host.robot.model.links[0].id, frame.id);
    final base = host.simulation.linkPose(host.robotIndex, 0);
    final baseFromWorld = Transform3.from(Vec3(base.position[0], base.position[1], base.position[2]),
      Quat(base.rotation[0], base.rotation[1], base.rotation[2], base.rotation[3])).inverse();
    final located = host.handling.liveConnectorFrame(binding.frame);
    final worldFromPress = Transform3.from(Vec3(located.x, located.y, located.z), frameRotation(located));
    final bed = press.part("project:" + binding.carrier);
    final carrier = PressCarrier(session, host.simulation.linkBody(bed.robotIndex, bed.linkIndex));
    final grip = SheetGrip(job.grip.wall, Vec2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    final mounted = host.handling.liveConnectorFrame(at);
    final worldFromTcp = Transform3.from(Vec3(mounted.x, mounted.y, mounted.z), frameRotation(mounted));
    final worldFromGrip = stock.wallFrame(grip.wall).compose(wallGripFrame(source, grip));
    final gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp);
    final control = job.control;
    final stroke = SimulatedSheetStroke(source, stock, {
      bend: job.bend,
      tooling: tooling,
      station: PressStationGeometry(station.id, station.dieTopHeightMm, station.punchLineYmm, station.openTipHeightMm),
      orientation: BendOrientation(job.orientation.faceAUp, job.orientation.reverse, job.orientation.bedCenterMm),
      worldFromPress: worldFromPress,
      baseFromWorld: baseFromWorld,
      carrier: carrier
    }, {
      grip: grip,
      gripFromTcp: gripFromTcp
    }, {
      distance: control.registrationDistanceMetres,
      angle: control.registrationAngleRadians
    });
    final channel = host.handling.channelFor(step);
    final tool = host.handling.tools.get(channel);
    if (tool == null) throw "Bend mission lost its selected handling tool";
    final bendTool = tool;
    final device = PressBrakeDevice(host.signals.read, write, configured.extraction != null);
    final baseFromPress = baseFromWorld.compose(worldFromPress);
    final registrationAxis = baseFromPress.rotation()
      .rotate(Vec3(job.registrationAxis[0], job.registrationAxis[1], job.registrationAxis[2]));
    final settings = BendRunnerSettings({
      registrationAxis: registrationAxis,
      creepSpeed: control.creepSpeedMetresPerSecond,
      maximumCreep: control.maximumCreepMetres,
      phaseTimeout: control.phaseTimeoutSeconds,
      period: host.timestep,
      gain: control.gain,
      maximumLinearSpeed: control.maximumLinearSpeed,
      maximumAngularSpeed: control.maximumAngularSpeed,
      maximumFollowDeviation: control.maximumFollowDeviationMetres,
      registrationDistance: control.registrationDistanceMetres,
      registrationAngle: control.registrationAngleRadians
    });
    final contactGrip = stroke.contactGripPose();
    final registrationEntry = Transform3.from(baseFromPress.transformPoint(job.registrationEntry[0],
      job.registrationEntry[1],
      job.registrationEntry[2]),
      contactGrip.rotation()).compose(gripFromTcp);
    var clampWork:Null<() -> Skill> = null;
    var clampObserved:Null<() -> Bool> = null;
    final nextGripRecord = job.clampRegrip;
    if (nextGripRecord != null) {
      final nextGrip = SheetGrip(nextGripRecord.wall,
        Vec2(nextGripRecord.xMm, nextGripRecord.yMm),
        nextGripRecord.faceA,
        nextGripRecord.rotation);
      final primary = host.handling.liveConnectorFrame(tool.contact);
      final primaryPose = Transform3.from(Vec3(primary.x, primary.y, primary.z), frameRotation(primary));
      final fixedGripFromPrimary = worldFromTcp.inverse().compose(primaryPose);
      final reference = host.handling.heldParts.get(channel);
      if (reference == null || reference.occurrence != bendJob.stock)
        throw "Clamped regrip lost its held stock identity";
      final heldRef = reference;
      function materialTarget(selectedGrip:SheetGrip):Transform3
        return baseFromWorld.compose(bendStock.wallFrame(selectedGrip.wall))
          .compose(wallGripFrame(source, selectedGrip))
          .compose(fixedGripFromPrimary);
      function materialAxis(selectedGrip:SheetGrip):Vec3 {
        final normal = selectedGrip.localFrame(source).plane.normal;
        return baseFromWorld.rotation()
          .multiply(bendStock.wallFrame(selectedGrip.wall).rotation())
          .rotate(Vec3(normal.x, normal.y, normal.z));
      }
      final ownership = () -> stroke.heldByPress() && device.feedback().clamping && !device.feedback().decompressed;
      clampObserved = ownership;
      final clampApproach = bendJob.clampApproach;
      clampWork = () -> {
        final handling = host.handling.runnerFor(step, channel);
        handling.configuration = host.configurationFor(step);
        return ClampRegrip(handling,
          {
            clamped: ownership,
            holding: () -> MissionHandling.sensorActive(host.robot.robot.snapshot(), bendTool)
          },
          {
            oldTarget: () -> materialTarget(grip),
            newTarget: () -> materialTarget(nextGrip),
            oldAxis: () -> materialAxis(grip),
            newAxis: () -> materialAxis(nextGrip)
          },
          {released: () -> host.handling.forgetHeld(channel),
          picked: () -> {
            final datum = host.handling.liveConnectorFrame(bendAt);
            final observed = Transform3.from(Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
            final material = bendStock.wallFrame(nextGrip.wall).compose(wallGripFrame(source, nextGrip));
            stroke.regrip(nextGrip, material.inverse().compose(observed));
            host.handling.heldParts.set(channel, heldRef);
            host.handling.carrying.set(channel, true);
            host.handling.captureHeldTransform(channel);
          },
            reposition: clampApproach == null ? null : () -> host.viaMove({
              kind: "moveVia",
              at: bendTool.contact,
              poses: [{joints: clampApproach}]
            })});
      };
    }
    final bendRunner = BendRunner(host.robot.robot, arm, device, {
      programStep: bendJob.programStep,
      target: stroke,
      plans: ServoPlanOptions(Int64.ofInt(host.robot.blueprint.revision),
        Int64.ofInt(host.robot.blueprint.calibrationRevision)),
      settings: settings,
      holding: () -> host.handling.carrying.get(channel) == true
        && MissionHandling.sensorActive(host.robot.robot.snapshot(), bendTool),
      releasedPose: stroke.releasedGripPose,
      registrationEntry: registrationEntry,
      withdrawalTranslation: baseFromPress.rotation()
        .rotate(Vec3(bendJob.withdrawalTranslation[0], bendJob.withdrawalTranslation[1],
        bendJob.withdrawalTranslation[2])),
      clampWork: clampWork,
      clamped: clampObserved
    });
    final length = source.bend(bendJob.bend).edgeA.span.length();
    final pressFromWorld = worldFromPress.inverse();
    return BendMissionSkill(bendRunner, stroke, device, () -> {
      for (contact in press.runtime.contacts()) {
        if (!contact.active || contact.distance > 0 || contact.linkIndex != ramLink
          || contact.otherKind != RobotContactOtherKind.Object) {
          continue;
        }
        final local = pressFromWorld.transformPointVec(contact.position);
        if (Math.abs(local.x * 1000 - bendJob.orientation.bedCenterMm) > length / 2 + source.thickness()
          || Math.abs(local.y * 1000 - station.punchLineYmm) > tooling.punchRadius + source.thickness()
          + records[0].maximumErrorMm) {
          continue;
        }
        for (part in bendStock.physicalParts()) {
          if (part.object.handle.rawValue == contact.otherObject) return true;
        }
      }
      return false;
    });
  }

  public function regripSkill(step:SceneArtifactMissionStep, host:MissionProcessHost):Regrip {
    final job = SheetBendingArtifact.regrip(step);
    final support = step.at;
    final channel = host.handling.channelFor(step);
    final tool = host.handling.tools.get(channel);
    final reference = host.handling.heldParts.get(channel);
    if (job == null || support == null || tool == null || reference == null || reference.occurrence != job.stock)
      throw "Regrip needs the held stock identity, selected tool and a physical support";
    final regripSupport = support;
    final regripTool = tool;
    final regripRef = reference;
    final records = [for (record in SheetBendingArtifact.sheets(host.project.artifactExtensions()))
      if (record.occurrence == job.stock) record];
    final stock = sheetsById.get("project:" + job.stock);
    if (records.length != 1 || stock == null) throw "Regrip has no unique authored physical stock";
    final regripStock = stock;
    final source = SheetDefinitionCodec.restore(records[0].graph);
    final grip = SheetGrip(job.grip.wall, Vec2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    final datum = host.handling.liveConnectorFrame(job.toolFrame);
    final contact = host.handling.liveConnectorFrame(regripTool.contact);
    final worldFromGrip = Transform3.from(Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
    final worldFromTcp = Transform3.from(Vec3(contact.x, contact.y, contact.z), frameRotation(contact));
    final gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp);
    final z = grip.localFrame(source).plane.normal;
    final wallFromGrip = wallGripFrame(source, grip);
    function observedTarget():Transform3 return regripStock.wallFrame(grip.wall).compose(wallFromGrip)
      .compose(gripFromTcp);
    final approach = job.approach;
    return Regrip(() -> {
      host.handling.captureHeldTransform(channel);
      final place = host.handling.runnerFor(step, channel);
      place.configuration = host.configurationFor(step);
      return HandlePart.place(place,
        host.localization,
        () -> host.handling.placeContact(regripSupport, step.yaw, channel, step.toolRotation),
        regripTool.sensor,
        MissionHandling.graspThreshold(regripTool),
        host.handling.orientation(step, channel),
        host.handling.approach(step, channel));
    }, () -> {
      // The reference identifies the stock; the new contact comes from its current material wall, not that old connector.
      host.handling.heldParts.set(channel, regripRef);
      final pick = host.handling.runnerFor(step, channel).withPickupLift(Vec3(0, 0, 1));
      // The internal joint transfer supersedes this runner's earlier placement setpoints.
      if (approach != null) pick.motion.reset();
      pick.configuration = host.configurationFor(step);
      return HandlePart.pick(pick,
        host.localization,
        () -> observedTarget().translation(),
        regripTool.sensor,
        MissionHandling.graspThreshold(regripTool),
        () -> observedTarget().rotation(),
        () -> regripStock.wallFrame(grip.wall).rotation().rotate(Vec3(z.x, z.y, z.z)).normalized());
    }, () -> {
      host.handling.forgetHeld(channel);
    }, () -> {
      host.handling.carrying.set(channel, true);
      host.handling.captureHeldTransform(channel);
    }, approach == null ? null : () -> host.viaMove({
      kind: "moveVia",
      at: regripTool.contact,
      poses: approach
    }));
  }

  static function frameRotation(frame:AssemblyFrame):Quat return Quat(frame.qx, frame.qy, frame.qz, frame.qw);

  static function wallGripFrame(source:Sheet, grip:SheetGrip):Transform3 {
    final plane = grip.localFrame(source).plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
