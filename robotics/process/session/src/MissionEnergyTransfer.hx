package materia.process.session;

import materia.process.SceneArtifactWelding.SceneArtifactTorch;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.WeldingArtifact;
import materia.process.session.MissionCellServices.MissionPower;
import materia.process.tool.WeldArcModel;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactMobileEnergy;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.localization.LocalizationQuality;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.navigation.Path;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.sim.runtime.SessionBuildContext;
import materia.spatial.Pose2;
import std.Int64;

private enum EnergyTransferStage {
  NoEnergyTransfer;
  StowingForDock;
  ToChargingDock;
  SettlingAtDock;
  ChargingAtDock;
  ReturningFromDock;
  SettlingAtStation;
}

/** Robot, navigation and localization context for `MissionEnergyTransfer`. */
typedef MissionEnergyTransferContext = {
  project:SessionBuildContext,
  ownTools:Array<SceneArtifactRobotTool>,
  robot:AssemblyRobot,
  navigator:Null<Navigator>,
  localization:Localization,
  wheels:Null<WheelOdometryLocalization>,
  timestep:Float
};

/** Mission callbacks used during a dock energy-transfer trip. */
typedef MissionEnergyTransferHooks = {
  stow:() -> Skill,
  observe:(RobotSnapshot) -> PerceptionSnapshot,
  registered:(String) -> Bool
};

/**
 * A mobile welder's trips to its charging dock. Before a weld it reserves the seam's energy and both navigation legs;
 * when the pack cannot cover them it stows the torch, drives to the CAD dock, charges to that reserve and returns to
 * the station, re-anchoring odometry to the map before the weld resumes. The weld step itself is left to the mission.
 */
class MissionEnergyTransfer {
  final project:SessionBuildContext;
  final ownTools:Array<SceneArtifactRobotTool>;
  final robot:AssemblyRobot;
  final navigator:Null<Navigator>;
  final localization:Localization;
  final wheels:Null<WheelOdometryLocalization>;
  final timestep:Float;
  final stow:() -> Skill;
  final observe:(RobotSnapshot) -> PerceptionSnapshot;
  final registered:(String) -> Bool;

  var stage:EnergyTransferStage = NoEnergyTransfer;
  var runner:Null<SkillRunner> = null;
  var returnPose:Null<Pose2> = null;
  var handoffAt:Int64 = Int64.ofInt(0);
  var targetWattHours:Float = 0.0;
  var chargeStartWattHours:Float = 0.0;
  /** The weld step that has its energy, after a trip, so it is not reserved again. */
  var readyStep:Int = -1;
  public private(set) var dockTrips:Int = 0;
  public private(set) var chargedWattHours:Float = 0.0;
  public private(set) var chargeSeconds:Float = 0.0;

  /** `hooks.stow` plans the torch's clearance-checked stow; `hooks.registered` says whether a work frame was contact-registered. */
  public function new(final power:MissionPower,
      context:MissionEnergyTransferContext,
      hooks:MissionEnergyTransferHooks) {
    this.project = context.project;
    this.ownTools = context.ownTools.copy();
    this.robot = context.robot;
    this.navigator = context.navigator;
    this.localization = context.localization;
    this.wheels = context.wheels;
    this.timestep = context.timestep;
    this.stow = hooks.stow;
    this.observe = hooks.observe;
    this.registered = hooks.registered;
  }

  /** Whether a trip is under way. */
  public function active():Bool return stage != NoEnergyTransfer;

  public function phase():String return switch stage {
    case NoEnergyTransfer: "idle";
    case StowingForDock: "stowing-for-dock";
    case ToChargingDock: "to-dock";
    case SettlingAtDock: "settling-at-dock";
    case ChargingAtDock: "charging";
    case ReturningFromDock: "returning-from-dock";
    case SettlingAtStation: "settling-at-station";
  };

  /** Stops a trip through the runtime, which still answers until the session resets. */
  public function cancel():Void {
    final active = runner;
    active?.cancel();
    power.requestCharging(false);
  }

  public function reset():Void {
    finish();
    chargeStartWattHours = 0.0;
    readyStep = -1;
    dockTrips = 0;
    chargedWattHours = 0.0;
    chargeSeconds = 0.0;
  }

  /**
   * Before weld step `stepIndex`, reserves its energy and both legs, and starts a trip when the pack cannot cover them.
   * Returns true when it started a trip or failed (`fail` names why); false when the weld may run.
   */
  public function begin(mission:SceneArtifactMission, stepIndex:Int, fail:(String) -> Void):Bool {
    final mobile = project.mobileBase();
    final energyProfile = mobile?.energy;
    if (mobile == null || energyProfile == null || mission.steps[stepIndex].kind != "weld") return false;
    if (readyStep == stepIndex) return false;
    final state = localization.state();
    final planner = navigator;
    if (state == null || planner == null) {
      fail("Energy reserve needs a localized mobile base and dock route planner");
      return true;
    }
    final dock = energyProfile.dockPose;
    final dockPose = Pose2(dock.x, dock.y, dock.yaw);
    final resumePose = resumePoseFor(mission, stepIndex, state.pose);
    var outbound:Null<Path> = null;
    var inbound:Null<Path> = null;
    try {
      outbound = planner.planner.plan(state.pose, dockPose);
    } catch (error:Exception) {
      fail('Energy reserve route planning to dock (${poseText(dockPose)}) failed: ${error}');
      return true;
    }
    try {
      inbound = planner.planner.plan(dockPose, resumePose);
    } catch (error:Exception) {
      fail('Energy reserve return route to station (${poseText(resumePose)}) failed: ${error}');
      return true;
    }
    if (outbound == null || inbound == null) {
      fail("Energy reserve cannot plan a route between the seam station and charging dock");
      return true;
    }
    final outboundWh = routeEnergyWh(outbound.length, state.pose.yaw, dockPose.yaw, mobile);
    final inboundWh = routeEnergyWh(inbound.length, dockPose.yaw, resumePose.yaw, mobile);
    final weldStep = WeldingArtifact.weld(mission.steps[stepIndex]);
    if (weldStep == null) {
      fail('Energy reserve could not estimate seam $stepIndex: missing weld definition');
      return true;
    }
    var weldWh:Float;
    try weldWh = weldEnergyWh(weldStep, energyProfile) catch (error:Exception) {
      fail('Energy reserve could not estimate seam $stepIndex: ${error}');
      return true;
    }
    final reserveWh = Math.max(5.0, energyProfile.capacityWh * 0.03);
    final voltageSupportWh = minimumVoltageSupportWh(weldStep, energyProfile);
    targetWattHours = inboundWh + weldWh + outboundWh + reserveWh + voltageSupportWh;
    final beforeDockWh = outboundWh + targetWattHours;
    final remaining = power.batteryState();
    if (remaining == null) {
      fail("Energy reserve has no battery observation");
      return true;
    }
    final remainingWh = remaining.remainingEnergyWattHours ?? 0.0;
    if (targetWattHours > energyProfile.capacityWh) {
      fail('Seam ${stepIndex} requires ${roundWh(targetWattHours)} Wh after docking, beyond pack capacity');
      return true;
    }
    if (remainingWh >= beforeDockWh) return false;
    if (remainingWh <= outboundWh + reserveWh) {
      fail('Pack has ${roundWh(remainingWh)} Wh and cannot reserve ${roundWh(outboundWh + reserveWh)} Wh to reach the dock');
      return true;
    }
    returnPose = Pose2(resumePose.x, resumePose.y, resumePose.yaw);
    dockTrips++;
    power.requestCharging(false);
    stage = StowingForDock;
    final stowing = SkillRunner();
    stowing.start(stow());
    runner = stowing;
    return true;
  }

  /** Advances the trip one tick; `stepIndex` is the weld it serves. */
  public function advance(snapshot:RobotSnapshot,
      mission:SceneArtifactMission,
      stepIndex:Int,
      fail:(String) -> Void):Void {
    function abort(message:String):Void {
      fail(message);
      stage = NoEnergyTransfer;
    }
    if (stage == StowingForDock) {
      final stowing = runner;
      if (stowing == null) return abort("Energy transfer lost the clearance-checked torch stow");
      if (isRunning(stowing.status())) stowing.update(snapshot, timestep);
      switch stowing.status() {
        case Running:
          return;
        case Succeeded:
          runner = null;
          final mobile = project.mobileBase();
          final energy = mobile?.energy;
          if (energy == null) return abort("Energy transfer lost the CAD charging dock profile after stow");
          final dock = energy.dockPose;
          stage = ToChargingDock;
          startNavigation(Pose2(dock.x, dock.y, dock.yaw), mission, stepIndex);
        case Failed(message):
          runner = null;
          abort('Energy reserve could not clearance-check the torch stow: $message');
        case Cancelled:
          runner = null;
          abort("Energy reserve torch stow was cancelled");
        case Idle:
          runner = null;
          abort("Energy reserve torch stow returned to idle");
      }
      return;
    }
    if (stage == SettlingAtDock || stage == SettlingAtStation) {
      if (snapshot.sourceTimestampNs <= handoffAt) return;
      if (snapshot.sourceTimestampNs - handoffAt > Int64.fromFloat(5e9)) {
        return abort(stage == SettlingAtDock ? "Mobile drive did not settle at the CAD charging dock"
          : "Mobile drive did not settle at the welding station after charging");
      }
      if (!driveStopped(snapshot)) return;
      handoffAt = Int64.ofInt(0);
      if (stage == SettlingAtDock) {
        if (!power.atDock()) return abort("Mobile drive left the CAD charging dock while settling");
        final mobile = project.mobileBase();
        if (mobile == null || mobile.energy == null) return abort("CAD charging dock lost its mobile energy profile");
        final state = power.batteryState();
        final remainingEnergy = state?.remainingEnergyWattHours;
        chargeStartWattHours = remainingEnergy ?? 0.0;
        stage = ChargingAtDock;
        power.requestCharging(true);
      } else {
        finishReturn(snapshot, mission, stepIndex, abort);
      }
      return;
    }
    if (stage == ChargingAtDock) {
      if (!power.atDock()) {
        power.requestCharging(false);
        return abort("Charging stopped because the robot left its CAD dock pose");
      }
      power.requestCharging(true);
      chargeSeconds += timestep;
      final state = power.batteryState();
      final remainingEnergy = state?.remainingEnergyWattHours;
      final remaining:Float = remainingEnergy ?? 0.0;
      if (remaining + 1e-6 >= targetWattHours) {
        chargedWattHours += Math.max(0.0, remaining - chargeStartWattHours);
        power.requestCharging(false);
        stage = ReturningFromDock;
        final pose = returnPose;
        if (pose == null) return abort("Energy transfer lost the saved seam station pose");
        startNavigation(pose, mission, stepIndex);
      }
      return;
    }
    final active = runner;
    if (active == null) return abort("Energy transfer has no navigation runner");
    if (isRunning(active.status())) active.update(snapshot, timestep);
    switch active.status() {
      case Running:
        return;
      case Succeeded:
        if (stage == ToChargingDock) {
          if (!power.atDock()) return abort("Navigation reported success outside the CAD charging dock tolerance");
          stage = SettlingAtDock;
          handoffAt = snapshot.sourceTimestampNs;
        } else if (stage == ReturningFromDock) {
          power.requestCharging(false);
          stage = SettlingAtStation;
          handoffAt = snapshot.sourceTimestampNs;
        }
      case Failed(message):
        power.requestCharging(false);
        abort('Energy dock navigation failed: $message');
      case Cancelled:
        power.requestCharging(false);
        abort("Energy dock navigation was cancelled");
      case Idle:
        power.requestCharging(false);
        abort("Energy dock navigation returned to idle");
    }
  }

  static function isRunning(status:SkillStatus):Bool return switch status {
    case Running: true;
    case _: false;
  };

  function driveStopped(snapshot:RobotSnapshot):Bool {
    final mobile = project.mobileBase();
    if (mobile == null) return false;
    final names = robot.robot.description().joints;
    final left = names.indexOf(mobile.leftWheel);
    final right = names.indexOf(mobile.rightWheel);
    return left >= 0 && right >= 0 && Math.abs(snapshot.velocities.get(left)) <= 1e-5
      && Math.abs(snapshot.velocities.get(right)) <= 1e-5;
  }

  function finishReturn(snapshot:RobotSnapshot,
      mission:SceneArtifactMission,
      stepIndex:Int,
      abort:(String) -> Void):Void {
    final job = contactWorkFor(mission, stepIndex);
    final odometry = wheels;
    final localized = localization.state();
    if (odometry == null || localized == null || localized.referenceFrame != MissionPlayer.FRAME
      || localized.bodyFrame != robot.rootLink || localized.sequence != snapshot.sourceSequence) {
      return abort("Energy return needs a fresh map pose before resuming the saved work frame");
    }
    if (switch localized.quality {
      case LocalizationQuality.Invalid: true;
      case _: false;
    }) {
      return abort("Energy return localization is invalid");
    }
    if (job != null && !registered(job.frame))
      return abort("Energy return lost the map-anchored contact registration for the clamped workpiece");
    if (job != null) {
      final covariance = localized.covariance;
      final planarTrace = covariance.xx + covariance.yy;
      final planarSpread = Math.sqrt(Math.max(0.0,
        (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
      final positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
      final headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
      final positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
      final headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
      if (positionThreeSigma > positionEnvelope || headingThreeSigma > headingEnvelope) {
        return abort('Energy return localization uncertainty exceeds the saved contact envelope: '
          + '3σ position=${positionThreeSigma} m / ${positionEnvelope} m, '
          + 'heading=${headingThreeSigma} rad / ${headingEnvelope} rad');
      }
    }
    // The clamped workpiece stays fixed in the map while the robot charges. Dock
    // alignment is only an energy connection; fresh map localization re-anchors
    // wheel odometry, while the accepted contact frame remains map-anchored.
    odometry.rebase(localized, snapshot);
    readyStep = stepIndex;
    finish();
  }

  /** The contact registration that located weld step `weldStep`'s work, or null. */
  static function contactWorkFor(mission:SceneArtifactMission, weldStep:Int):Null<SceneContactWork> {
    if (weldStep < 0 || weldStep >= mission.steps.length || mission.steps[weldStep].kind != "weld") return null;
    final weld = WeldingArtifact.weld(mission.steps[weldStep]);
    if (weld == null) return null;
    var index = weldStep - 1;
    while (index >= 0) {
      final step = mission.steps[index];
      final job = step.contactWork;
      if (step.kind == "findWork" && job != null && job.frame == weld.frame) return job;
      index--;
    }
    return null;
  }

  function finish():Void {
    stage = NoEnergyTransfer;
    runner = null;
    returnPose = null;
    targetWattHours = 0.0;
    handoffAt = Int64.ofInt(0);
  }

  function startNavigation(pose:Pose2, mission:SceneArtifactMission, stepIndex:Int):Void {
    final activeNavigator = navigator;
    if (activeNavigator == null) throw "Energy docking requires a Navigator";
    final mobile = project.mobileBase();
    final energy = mobile?.energy;
    if (energy == null) throw "Energy docking requires the CAD dock alignment profile";
    final tolerances = stage == ToChargingDock
      ? [energy.dockPositionToleranceMeters, energy.dockHeadingToleranceRadians]
      : MissionPlayer.contactNavigationTolerances(contactWorkFor(mission, stepIndex));
    final navigation = SkillRunner();
    navigation.start(GoTo(activeNavigator,
      NavigationGoal(pose, MissionPlayer.FRAME, tolerances[0], tolerances[1]), observe));
    runner = navigation;
  }

  /** Return to the authored station goal; measured arrival can sit in a blocked neighboring costmap cell. */
  static function resumePoseFor(mission:SceneArtifactMission, stepIndex:Int, fallback:Pose2):Pose2 {
    var index = stepIndex - 1;
    while (index >= 0) {
      final step = mission.steps[index];
      if (step.kind == "goTo") return MissionPlayer.floorPose(step);
      index--;
    }
    return Pose2(fallback.x, fallback.y, fallback.yaw);
  }

  static function poseText(pose:Pose2):String return '(${pose.x},${pose.y},${pose.yaw})';

  /** Conservative energy for a full CAD seam, its passes, pauses and arm load envelope. */
  function weldEnergyWh(weld:SceneArtifactWeld, energy:SceneArtifactMobileEnergy):Float {
    final torches = [for (tool in ownTools) if (tool.kind == "torch") tool];
    final torch = torches.length == 1 ? WeldingArtifact.torch(torches[0]) : null;
    if (torch == null) throw "Energy reservation needs the CAD torch process profile";
    final arc = WeldArcModel(WeldArcConfig(maxCurrentA: torch.maxCurrentA,
      efficiency: torch.efficiency,
      wireDiameterMm: torch.wireDiameterMm,
      stickoutMm: torch.stickoutMm));
    var length = 0.0;
    for (segment in weld.path) {
      final a = segment.start.position;
      final b = segment.stop.position;
      length += Math.sqrt(Math.pow(b[0] - a[0], 2) + Math.pow(b[1] - a[1], 2) + Math.pow(b[2] - a[2], 2));
    }
    final maxArmMechanicalWatts = maximumJointPower(false, project.mobileBase());
    final armBusWatts = maxArmMechanicalWatts / (energy.armDriveEfficiency * energy.armSupplyEfficiency);
    final computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    var wattHours = 0.0;
    // A tracked pass may require a checked release/re-alignment between CAD
    // segments; reserve the worst possible ignition count before starting it.
    final ignitions = weld.trackingSensor == null ? 1 : weld.path.length;
    for (pass in weld.passes) {
      final weaveFactor = pass.weave == null ? 1.0 : 1.0 + 2.0 * pass.weave.amplitude * pass.weave.cyclesPerMetre;
      final seconds = length * weaveFactor / pass.process.travelSpeed + ignitions * (pass.process.startDwell
        + pass.process.craterDwell + pass.process.burnback + WeldArcModel.IGNITION_DELAY);
      final current = arc.currentFor(pass.process.wireSpeed);
      final volts = WeldArcModel.arcVoltage(pass.process.voltage, WeldArcModel.NOMINAL_ARC_LENGTH);
      final mainsWatts = current * volts / torch.efficiency;
      final dcWatts = mainsWatts / energy.inverterEfficiency;
      wattHours += (dcWatts + armBusWatts + computerWatts) * seconds / 3600.0;
      wattHours += computerWatts * pass.interpassDwell / 3600.0;
    }
    return wattHours * 1.25;
  }

  /** Keep enough open-circuit voltage after the seam and return reserve to survive its peak load. */
  function minimumVoltageSupportWh(weld:SceneArtifactWeld, energy:SceneArtifactMobileEnergy):Float {
    var torch:Null<SceneArtifactTorch> = null;
    for (tool in ownTools) {
      final candidate = WeldingArtifact.torch(tool);
      if (tool.kind == "torch" && candidate != null) torch = candidate;
    }
    if (torch == null) throw "Voltage reserve needs the CAD torch process profile";
    final arc = WeldArcModel(WeldArcConfig(maxCurrentA: torch.maxCurrentA,
      efficiency: torch.efficiency,
      wireDiameterMm: torch.wireDiameterMm,
      stickoutMm: torch.stickoutMm));
    var peakPackWatts = 0.0;
    final armWatts = maximumJointPower(false, project.mobileBase())
      / (energy.armDriveEfficiency * energy.armSupplyEfficiency);
    final computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    for (pass in weld.passes) {
      final arcWatts = arc.currentFor(pass.process.wireSpeed)
        * WeldArcModel.arcVoltage(pass.process.voltage, WeldArcModel.NOMINAL_ARC_LENGTH)
        / (torch.efficiency * energy.inverterEfficiency);
      peakPackWatts = Math.max(peakPackWatts, arcWatts + armWatts + computerWatts);
    }
    final requiredOpenCircuit = energy.cutoffVoltage
      + peakPackWatts * energy.internalResistanceOhms / energy.cutoffVoltage;
    if (requiredOpenCircuit >= energy.fullVoltage) return energy.capacityWh + 1.0;
    final fraction = Math.max(0.0, (requiredOpenCircuit - energy.emptyVoltage)
      / (energy.fullVoltage - energy.emptyVoltage));
    return fraction * energy.capacityWh;
  }

  /** Rated joint power comes from the CAD-mapped runtime drive limits. */
  function maximumJointPower(wheelsOnly:Bool, mobile:Null<SceneArtifactMobileBase>):Float {
    final names = robot.robot.description().joints;
    var total = 0.0;
    for (index in 0...names.length) {
      final wheel = mobile != null && (names[index] == mobile.leftWheel || names[index] == mobile.rightWheel);
      if (wheel != wheelsOnly) continue;
      final joint = robot.blueprint.joints[index];
      if (joint.maxEffort != null && joint.maxRate != null)
        total += joint.maxEffort * joint.maxRate;
    }
    return total;
  }

  function routeEnergyWh(distance:Float, startYaw:Float, endYaw:Float, mobile:SceneArtifactMobileBase):Float {
    final energy = mobile.energy;
    if (energy == null) return 0.0;
    final driveMechanicalWatts = maximumJointPower(true, mobile);
    final driveBusWatts = driveMechanicalWatts
      / (energy.driveMotorEfficiency * energy.driveGearEfficiency * energy.driveSupplyEfficiency);
    final computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    final turn = Math.atan2(Math.sin(endYaw - startYaw), Math.cos(endYaw - startYaw));
    final travelSeconds = distance / mobile.maxLinearSpeed * 1.8 + Math.abs(turn) / mobile.maxAngularSpeed * 1.8 + 2.0;
    return (driveBusWatts + computerWatts) * travelSeconds / 3600.0 * 1.25;
  }

  static function roundWh(value:Float):Float return value.roundTo(1);
}
