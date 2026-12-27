package machinekit.process.pressbrake;

import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDefinitionCodec;
import cadkit.sheetmetal.process.ProcessTooling;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.PressStationGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import nativekit.sim.SimSession;
import processkit.pressbrake.PressBrakeChannels;
import processkit.session.AssemblyRobot;
import processkit.session.MissionBending.BendOperation;
import processkit.session.MissionBending.MissionBendingAdapter;
import processkit.session.MissionBending.MissionBendingHost;
import processkit.session.MissionHandling;
import processkit.pressbrake.BendRunner;
import processkit.pressbrake.BendRunner.BendRunnerSettings;
import processkit.skill.ClampRegrip;
import processkit.skill.Regrip;
import processkit.pressbrake.PressBrakeDevice;
import robotkit.autonomy.skill.HandlePart;
import robotkit.manipulation.Manipulator;
import robotkit.runtime.RobotContactOtherKind;
import robotkit.skill.Skill;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;
import std.Int64;

/** Binds physical sheet stocks, installed press stations, and wall grips to mission bend and regrip steps. */
class PressBrakeMissionAdapter implements MissionBendingAdapter {
  final session:SimSession;
  final sheetsById:Map<String, SimulatedSheet>;

  public function new(session:SimSession, sheetsById:Map<String, SimulatedSheet>) {
    this.session = session;
    this.sheetsById = sheetsById;
  }

  public function bendSkill(step:SceneArtifactMissionStep, host:MissionBendingHost):BendOperation {
    var job = step.bend, at = step.at, motion = host.project.machineMotion();
    var configured = motion?.pressBrake;
    var binding = configured?.bending;
    var write = host.signals.valueWriter();
    if (job == null || at == null || configured == null || binding == null || write == null
      || !host.signals.hasWiredInput()) {
      throw "Bend mission lost its stock definition, mounted frame, installed press or typed wire bus";
    }
    final bendJob = job;
    final bendAt = at;
    var controller = configured.controllerId, definition = host.project.assemblyDefinition();
    if (controller == null || definition == null || host.mission.controllerId == null)
      throw "Bend mission needs explicit robot and press controller owners";
    var wires = host.project.signals();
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
    var pressId = AssemblyRobot.idFor(definition, controller);
    var presses = [for (candidate in host.cellRobots) if (candidate.robot.id() == pressId) candidate];
    if (presses.length != 1) throw "Bend mission has no unique runtime for its press controller";
    var press = presses[0], ram = [for (joint in press.model.joints) if (joint.id == configured.ramJoint) joint];
    if (ram.length != 1) throw "Bend mission lost the bound ram joint";
    var ramLink = press.model.links.indexOf(ram[0].child);
    if (ramLink < 0) throw "Bend mission lost the ram's child body";
    var records = [for (record in host.project.sheets()) if (record.occurrence == job.stock) record];
    var stock = sheetsById.get("project:" + job.stock);
    if (records.length != 1 || stock == null) throw "Bend mission lost its unique authored physical stock";
    final bendStock = stock;
    if (job.programStep < 0 || job.programStep >= configured.steps.length)
      throw "Bend mission has no configured program step";
    var selected = configured.steps[job.programStep];
    var stations = [for (station in binding.stations) if (station.id == selected.station) station];
    if (stations.length != 1) throw "Bend mission has no unique installed process station";
    var station = stations[0], tooling = ProcessTooling.fromRecord(station.tooling);
    var source = SheetDefinitionCodec.restore(records[0].graph);
    var frame = host.robot.missionFrames.get(AssemblyRobot.missionFrameName(at));
    if (frame == null) throw "Bend mission lost its mounted sheet-grip frame";
    var arm = new Manipulator(host.robot.model, host.robot.model.links[0].id, frame.id);
    var base = host.simulation.linkPose(host.robotIndex, 0);
    var baseFromWorld = Transform3.from(new Vec3(base.position[0], base.position[1], base.position[2]),
      new Quat(base.rotation[0], base.rotation[1], base.rotation[2], base.rotation[3])).inverse();
    var located = host.handling.liveConnectorFrame(binding.frame);
    var worldFromPress = Transform3.from(new Vec3(located.x, located.y, located.z), frameRotation(located));
    var bed = press.part("project:" + binding.carrier);
    var carrier = new PressCarrier(session, host.simulation.linkBody(bed.robotIndex, bed.linkIndex));
    var grip = new SheetGrip(job.grip.wall, new Vec2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    var mounted = host.handling.liveConnectorFrame(at);
    var worldFromTcp = Transform3.from(new Vec3(mounted.x, mounted.y, mounted.z), frameRotation(mounted));
    var worldFromGrip = stock.wallFrame(grip.wall).compose(wallGripFrame(source, grip));
    var gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp), control = job.control;
    var stroke = new SimulatedSheetStroke(source,
      stock,
      job.bend,
      tooling,
      new PressStationGeometry(station.id, station.dieTopHeightMm, station.punchLineYmm, station.openTipHeightMm),
      new BendOrientation(job.orientation.faceAUp, job.orientation.reverse, job.orientation.bedCenterMm),
      worldFromPress,
      baseFromWorld,
      carrier,
      grip,
      gripFromTcp,
      control.registrationDistanceMetres,
      control.registrationAngleRadians);
    var channel = host.handling.channelFor(step), tool = host.handling.tools.get(channel);
    if (tool == null) throw "Bend mission lost its selected handling tool";
    final bendTool = tool;
    var device = new PressBrakeDevice(host.signals.read, write, configured.extraction != null);
    var baseFromPress = baseFromWorld.compose(worldFromPress);
    var registrationAxis = baseFromPress.rotation()
      .rotate(new Vec3(job.registrationAxis[0], job.registrationAxis[1], job.registrationAxis[2]));
    var settings = new BendRunnerSettings(registrationAxis,
      control.creepSpeedMetresPerSecond,
      control.maximumCreepMetres,
      control.phaseTimeoutSeconds,
      host.timestep,
      control.gain,
      control.maximumLinearSpeed,
      control.maximumAngularSpeed,
      control.maximumFollowDeviationMetres,
      control.registrationDistanceMetres,
      control.registrationAngleRadians);
    var contactGrip = stroke.contactGripPose();
    var registrationEntry = Transform3.from(baseFromPress.transformPoint(job.registrationEntry[0],
      job.registrationEntry[1],
      job.registrationEntry[2]),
      contactGrip.rotation()).compose(gripFromTcp);
    var clampWork:Null<() -> Skill> = null;
    var clampObserved:Null<() -> Bool> = null;
    var nextGripRecord = job.clampRegrip;
    if (nextGripRecord != null) {
      var nextGrip = new SheetGrip(nextGripRecord.wall,
        new Vec2(nextGripRecord.xMm, nextGripRecord.yMm),
        nextGripRecord.faceA,
        nextGripRecord.rotation);
      var primary = host.handling.liveConnectorFrame(tool.contact);
      var primaryPose = Transform3.from(new Vec3(primary.x, primary.y, primary.z), frameRotation(primary));
      var fixedGripFromPrimary = worldFromTcp.inverse().compose(primaryPose);
      var reference = host.handling.heldParts.get(channel);
      if (reference == null || reference.occurrence != bendJob.stock)
        throw "Clamped regrip lost its held stock identity";
      final heldRef = reference;
      function materialTarget(selectedGrip:SheetGrip):Transform3
        return baseFromWorld.compose(bendStock.wallFrame(selectedGrip.wall))
          .compose(wallGripFrame(source, selectedGrip))
          .compose(fixedGripFromPrimary);
      function materialAxis(selectedGrip:SheetGrip):Vec3 {
        var normal = selectedGrip.localFrame(source).plane.normal;
        return baseFromWorld.rotation()
          .multiply(bendStock.wallFrame(selectedGrip.wall).rotation())
          .rotate(new Vec3(normal.x, normal.y, normal.z));
      }
      var ownership = () -> stroke.heldByPress() && device.feedback().clamping && !device.feedback().decompressed;
      clampObserved = ownership;
      var clampApproach = bendJob.clampApproach;
      clampWork = () -> {
        var handling = host.handling.runnerFor(step, channel);
        handling.configuration = host.configurationFor(step);
        return new ClampRegrip(handling,
          ownership,
          () -> MissionHandling.sensorActive(host.robot.robot.snapshot(), bendTool),
          () -> materialTarget(grip),
          () -> materialTarget(nextGrip),
          () -> materialAxis(grip),
          () -> materialAxis(nextGrip),
          () -> host.handling.forgetHeld(channel),
          () -> {
            var datum = host.handling.liveConnectorFrame(bendAt);
            var observed = Transform3.from(new Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
            var material = bendStock.wallFrame(nextGrip.wall).compose(wallGripFrame(source, nextGrip));
            stroke.regrip(nextGrip, material.inverse().compose(observed));
            host.handling.heldParts.set(channel, heldRef);
            host.handling.carrying.set(channel, true);
            host.handling.captureHeldTransform(channel);
          },
            clampApproach == null ? null : () -> host.viaMove({
              kind: "moveVia",
              at: bendTool.contact,
              poses: [{joints: clampApproach}]
            }));
      };
    }
    var bendRunner = new BendRunner(host.robot.robot,
      arm,
      device,
      bendJob.programStep,
      stroke,
      new ServoPlanOptions(Int64.ofInt(host.robot.blueprint.revision),
      Int64.ofInt(host.robot.blueprint.calibrationRevision)),
      settings,
      () -> host.handling.carrying.get(channel) == true && MissionHandling.sensorActive(host.robot.robot.snapshot(),
      bendTool),
      stroke.releasedGripPose,
      registrationEntry,
      baseFromPress.rotation()
      .rotate(new Vec3(bendJob.withdrawalTranslation[0], bendJob.withdrawalTranslation[1],
      bendJob.withdrawalTranslation[2])),
      clampWork,
      clampObserved);
    var length = source.bend(bendJob.bend).edgeA.span.length(), pressFromWorld = worldFromPress.inverse();
    return new BendMissionSkill(bendRunner, stroke, device, () -> {
      for (contact in press.runtime.contacts()) {
        if (!contact.active || contact.distance > 0 || contact.linkIndex != ramLink
          || contact.otherKind != RobotContactOtherKind.Object) {
          continue;
        }
        var local = pressFromWorld.transformPointVec(contact.position);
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

  public function regripSkill(step:SceneArtifactMissionStep, host:MissionBendingHost):Regrip {
    var job = step.regrip, support = step.at, channel = host.handling.channelFor(step);
    var tool = host.handling.tools.get(channel), reference = host.handling.heldParts.get(channel);
    if (job == null || support == null || tool == null || reference == null || reference.occurrence != job.stock)
      throw "Regrip needs the held stock identity, selected tool and a physical support";
    final regripSupport = support;
    final regripTool = tool;
    final regripRef = reference;
    var records = [for (record in host.project.sheets()) if (record.occurrence == job.stock) record];
    var stock = sheetsById.get("project:" + job.stock);
    if (records.length != 1 || stock == null) throw "Regrip has no unique authored physical stock";
    final regripStock = stock;
    var source = SheetDefinitionCodec.restore(records[0].graph);
    var grip = new SheetGrip(job.grip.wall, new Vec2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    var datum = host.handling.liveConnectorFrame(job.toolFrame),
      contact = host.handling.liveConnectorFrame(regripTool.contact);
    var worldFromGrip = Transform3.from(new Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
    var worldFromTcp = Transform3.from(new Vec3(contact.x, contact.y, contact.z), frameRotation(contact));
    var gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp);
    var z = grip.localFrame(source).plane.normal, wallFromGrip = wallGripFrame(source, grip);
    function observedTarget():Transform3 return regripStock.wallFrame(grip.wall).compose(wallFromGrip)
      .compose(gripFromTcp);
    var approach = job.approach;
    return new Regrip(() -> {
      host.handling.captureHeldTransform(channel);
      var place = host.handling.runnerFor(step, channel);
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
      var pick = host.handling.runnerFor(step, channel).withPickupLift(new Vec3(0, 0, 1));
      // The internal joint transfer supersedes this runner's earlier placement setpoints.
      if (approach != null) pick.motion.reset();
      pick.configuration = host.configurationFor(step);
      return HandlePart.pick(pick,
        host.localization,
        () -> observedTarget().translation(),
        regripTool.sensor,
        MissionHandling.graspThreshold(regripTool),
        () -> observedTarget().rotation(),
        () -> regripStock.wallFrame(grip.wall).rotation().rotate(new Vec3(z.x, z.y, z.z)).normalized());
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

  static function frameRotation(frame:AssemblyFrame):Quat return new Quat(frame.qx, frame.qy, frame.qz, frame.qw);

  static function wallGripFrame(source:Sheet, grip:SheetGrip):Transform3 {
    var plane = grip.localFrame(source).plane,
      p = plane.origin,
      x = plane.xDirection,
      y = plane.yDirection,
      z = plane.normal;
    return Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
