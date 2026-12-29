package materia.machine.process;

import materia.machine.control.power.BatterySimulator;
import materia.machine.control.power.BatteryStorage;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionCellServices.MissionPower;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionSessionProvider.MissionPowerMember;
import materia.process.simulation.SimulatedWelder;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactMobileEnergy;
import materia.robot.power.BatteryState;
import materia.robot.power.Power;

/** Integrates measured mobile-welder loads into the CAD pack's simulated state. */
class SimulatedMobilePower implements MissionPowerMember implements Power implements MissionPower {
  public function power():MissionPower return this;

  public final battery:BatterySimulator;
  public private(set) var armMechanicalWatts:Float = 0;
  public private(set) var driveMechanicalWatts:Float = 0;
  public private(set) var weldAcWatts:Float = 0;
  public private(set) var packLoadWatts:Float = 0;
  public private(set) var charging:Bool = false;

  var latest:BatteryState;

  public function new(public final profile:SceneArtifactMobileEnergy,
      final mobileBase:SceneArtifactMobileBase,
      final robot:AssemblyRobot,
      final simulation:materia.robot.simulation.Simulation,
      final robotIndex:Int,
      final timestep:Float,
      final welder:SimulatedWelder) {
    if (profile == null || mobileBase == null
      || robot == null || simulation == null || robotIndex < 0 || !Math.isFinite(timestep) || timestep <= 0
      || welder == null) {
      throw "Mobile power simulation needs its CAD profile, robot, timestep and welder";
    }
    final storage = BatteryStorage(profile.nominalVolts,
      profile.capacityWh,
      {
        fullVoltage: profile.fullVoltage,
        emptyVoltage: profile.emptyVoltage,
        cutoffVoltage: profile.cutoffVoltage,
        internalResistanceOhms: profile.internalResistanceOhms,
        maxDischargeCurrentA: profile.maxDischargeCurrentA,
        maxChargePowerW: profile.maxChargePowerW,
        chargeEfficiency: profile.chargeEfficiency
      });
    battery = BatterySimulator(profile.batteryOccurrence, storage, profile.initialChargeFraction);
    final initial = battery.reading();
    latest = BatteryState(initial.batteryId, {
      chargeFraction: initial.chargeFraction,
      voltageVolts: initial.voltageVolts,
      currentAmps: initial.currentAmps,
      temperatureCelsius: initial.temperatureCelsius,
      remainingEnergyWattHours: initial.remainingEnergyWattHours
    }, {
      sourceTimestampNs: initial.sourceTimestampNs,
      receivedTimestampNs: initial.sourceTimestampNs,
      sourceClockId: "simulation",
      receivedClockId: "simulation"
    });
  }

  public function batteryState():Null<BatteryState> return latest;

  /** MissionPlayer requests charging only during its dock-and-charge transfer. */
  public function requestCharging(value:Bool):Void charging = value;

  /** The CAD contact pose and alignment bounds must be satisfied before the station delivers energy. */
  public function atDock():Bool {
    final base = simulation.linkPose(robotIndex, 0);
    final dx = base.position[0] - profile.dockPose.x;
    final dy = base.position[1] - profile.dockPose.y;
    final yaw = Math.atan2(2 * (base.rotation[3] * base.rotation[2] + base.rotation[0] * base.rotation[1]),
      1 - 2 * (base.rotation[1] * base.rotation[1] + base.rotation[2] * base.rotation[2]));
    final difference = Math.atan2(Math.sin(yaw - profile.dockPose.yaw), Math.cos(yaw - profile.dockPose.yaw));
    return dx * dx + dy * dy <= profile.dockPositionToleranceMeters * profile.dockPositionToleranceMeters
      && Math.abs(difference) <= profile.dockHeadingToleranceRadians;
  }

  public function feed():Void {
    final snapshot = robot.robot.snapshot();
    armMechanicalWatts = 0;
    driveMechanicalWatts = 0;
    final names = robot.robot.description().joints;
    final leftWheel = profileWheel("left");
    final rightWheel = profileWheel("right");
    if (names.length != snapshot.efforts.length || names.length
      != snapshot.velocities.length) {
      throw "Mobile power snapshot and CAD joint map have different lengths";
    }
    for (index in 0...names.length) {
      final mechanical = snapshot.efforts.get(index) * snapshot.velocities.get(index);
      // The stepper drives do not regenerate during braking; negative joint work is dissipated.
      if (mechanical <= 0) continue;
      final name = names[index];
      if (name == leftWheel || name == rightWheel) driveMechanicalWatts += mechanical;
      else armMechanicalWatts += mechanical;
    }
    final reading = welder.reading();
    weldAcWatts = reading.powerW;
    final armDc = armMechanicalWatts / (profile.armDriveEfficiency * profile.armSupplyEfficiency);
    final driveDc = driveMechanicalWatts
      / (profile.driveMotorEfficiency * profile.driveGearEfficiency * profile.driveSupplyEfficiency);
    final computerDc = profile.computerLoadWatts / profile.computerSupplyEfficiency;
    final weldDc = weldAcWatts / profile.inverterEfficiency;
    packLoadWatts = armDc + driveDc + computerDc + weldDc;
    final chargerWatts = charging && atDock() ? profile.chargerPowerWatts : 0.0;
    final result = battery.advance(packLoadWatts, chargerWatts, timestep, snapshot.sourceTimestampNs);
    latest = BatteryState(result.batteryId, {
      chargeFraction: result.chargeFraction,
      voltageVolts: result.voltageVolts,
      currentAmps: result.currentAmps,
      temperatureCelsius: result.temperatureCelsius,
      remainingEnergyWattHours: result.remainingEnergyWattHours
    }, {
      sourceTimestampNs: result.sourceTimestampNs,
      receivedTimestampNs: snapshot.receivedTimestampNs,
      sourceClockId: snapshot.sourceClockId,
      receivedClockId: snapshot.receivedClockId
    });
    welder.supplyReady = battery.supplyAvailable && reading.powerW <= profile.inverterContinuousWatts;
  }

  function profileWheel(side:String):String {
    return side == "left" ? mobileBase.leftWheel : mobileBase.rightWheel;
  }

  public function beforeReset():Void {
    charging = false;
    welder.supplyReady = true;
  }

  public function reset():Void {
    charging = false;
    battery.reset();
    final initial = battery.reading();
    latest = BatteryState(initial.batteryId, {
      chargeFraction: initial.chargeFraction,
      voltageVolts: initial.voltageVolts,
      currentAmps: initial.currentAmps,
      temperatureCelsius: initial.temperatureCelsius,
      remainingEnergyWattHours: initial.remainingEnergyWattHours
    }, {
      sourceTimestampNs: initial.sourceTimestampNs,
      receivedTimestampNs: initial.sourceTimestampNs,
      sourceClockId: "simulation",
      receivedClockId: "simulation"
    });
    armMechanicalWatts = 0;
    driveMechanicalWatts = 0;
    weldAcWatts = 0;
    packLoadWatts = 0;
    welder.supplyReady = battery.supplyAvailable;
  }

  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}
