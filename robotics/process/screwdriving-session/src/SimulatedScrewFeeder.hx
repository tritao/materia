package materia.process.screwdriving.session;

import materia.process.session.SimulationAssemblyParts;
import RobotKitRuntime;
import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.feeding.ScrewFeederDevice;
import materia.process.screwdriving.feeding.ScrewFeederDevice.ScrewFeederReading;
import materia.process.screwdriving.feeding.ScrewFeederModel;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.screwdriving.SceneScrewFeeder;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationStepObserver;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Deposits identified inventory into a supported CAD nest; presence still comes from physical geometry. */
class SimulatedScrewFeeder implements SimulationStepObserver implements ScrewFeederDevice {
  public final model:ScrewFeederModel;
  var selected:Null<String> = null;
  public function new(public final definition:SceneScrewFeeder,
      final simulation:Simulation,
      final runtime:RobotRuntime,
      final parts:SimulationAssemblyParts,
      final driver:SimulatedScrewdriver) {
    for (id in definition.inventory) {
      parts.get("project:" + id).freeBody();
    }
    model = ScrewFeederModel({inventory: definition.inventory,
      capacity: definition.bufferCapacity,
      trackDelay: definition.trackDelay,
      deliveryDelay: definition.deliveryDelay,
      deliveryTimeout: definition.deliveryTimeout,
      clockId: runtime.sourceClockId,
      occupied: present,
      deposit: (id) -> {
        final part = parts.get("project:" + id), nest = parts.get("project:" + definition.presenter).pose();
        final frame = Transform3.from(Vec3.fromArray(nest.position),
          Quat(nest.rotation[0], nest.rotation[1], nest.rotation[2], nest.rotation[3]));
        final target =
          frame.compose(ScrewScenePlan.frame(definition.deposit)).compose(Transform3.from(Vec3.fromArray(part.center),
          Quat.identity()));
        part.freeBody().setPoseForNextTick(target);
      }
    });
  }
  public function select(identity:String):ScrewFeederDevice {
    if (!definition.inventory.contains(identity)) throw 'Feeder "${definition.id}" does not supply "$identity"';
    selected = identity;
    return this;
  }
  public function faultDetail():Null<String> return model.faultDetail();
  public function enable(on:Bool):Void model.enable(on);
  public function safe():Void model.safe();
  public function reset():Void {
    model.reset();
    selected = null;
  }
  public function poll(now:Float):Void model.poll(now);
  public function request():Void {
    if (selected == null || model.nextIdentity()
      != selected) {
      throw 'Feeder "${definition.id}" next buffered identity does not match requested screw "$selected"';
    }
    model.request();
  }
  public function reading():Null<ScrewFeederReading> {
    final value = model.reading();
    if (value != null && value.present
      && model.delivered != selected) {
      throw 'Feeder "${definition.id}" pickup nest contains an unexpected screw';
    }
    return value;
  }
  function present():Bool {
    final state = runtime.snapshot();
    for (i in 0...state.sensors.length) {
      final sensor = state.sensors.get(i);
      if (sensor.sensorId == definition.presentSensor) {
        if (sensor.kind != "presence_input"
          || sensor.values.length != 1) {
          throw 'Feeder "${definition.id}" presence acquisition is invalid';
        }
        return sensor.values.get(0) >= 0.5;
      }
    }
    throw 'Feeder "${definition.id}" has no presence acquisition';
  }
  public function afterSimulationStep(timestamp:Int64):Void {
    final safety = runtime.snapshot().safety;
    if (safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP) {
      model.safe();
    }
    final delivered = model.delivered;
    if (delivered != null
      && !present() && driver.carried() == parts.get("project:" + delivered).freeBody()) {
      model.confirmPickup(delivered);
    }
    model.poll(Int64.toFloat(timestamp) * 1e-9);
  }
}
