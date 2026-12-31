package materia.process.screwdriving.session;

import materia.process.session.SimulationAssemblyParts;
import RobotKitRuntime;
import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.feeding.BlowFeedModel;
import materia.process.screwdriving.feeding.ScrewFeederDevice;
import materia.process.screwdriving.feeding.ScrewFeederDevice.ScrewFeederReading;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.screwdriving.SceneBlowFeed;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.SimulationStepObserver;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Places the separated identified body at a named live tool socket; receipt and sealing remain physical. */
class SimulatedBlowFeed implements ScrewFeederDevice implements SimulationStepObserver {
  public final model:BlowFeedModel;
  final socket:Transform3;
  var selected:Null<SceneScrew> = null;
  public function new(public final definition:SceneBlowFeed,
      final runtime:RobotRuntime,
      final parts:SimulationAssemblyParts,
      final driver:SimulatedScrewdriver) {
    socket = ScrewScenePlan.frame(parts.connectorFrame("project:" + definition.receiver, definition.socketConnector));
    for (id in definition.inventory) {
      parts.get("project:" + id).freeBody();
    }
    model = BlowFeedModel({inventory: definition.inventory,
      capacity: definition.bufferCapacity,
      trackDelay: definition.trackDelay,
      deliveryDelay: definition.deliveryDelay,
      timeout: definition.deliveryTimeout,
      airPulse: definition.airPulse,
      clockId: runtime.sourceClockId,
      receiverReady: ready,
      received: present,
      deposit: (identity) -> {
        final job = selected;
        if (job == null
          || identity != job.screw) {
          throw 'Blow-feed "${definition.id}" cannot deposit an unselected screw';
        }
        final receiver = parts.get("project:" + definition.receiver).pose(), part = parts.get("project:" + identity);
        final live = Transform3.from(Vec3.fromArray(receiver.position),
          Quat(receiver.rotation[0], receiver.rotation[1], receiver.rotation[2], receiver.rotation[3]));
        final body = live.compose(socket).compose(ScrewScenePlan.frame(job.socket).inverse())
          .compose(Transform3.from(Vec3.fromArray(part.center),
          Quat.identity()));
        part.freeBody().setPoseForNextTick(body);
      }
    });
  }
  public function select(job:SceneScrew):ScrewFeederDevice {
    if (!definition.inventory.contains(job.screw)) throw 'Blow-feed "${definition.id}" does not own "${job.screw}"';
    selected = job;
    return this;
  }
  function ready():Bool {
    final state = runtime.snapshot();
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP || driver.carried() != null) {
      return false;
    }
    return driver.receivingReady(definition.receivingAngularSpeed, definition.receivingFeedSpeed);
  }
  function present():Bool {
    final state = runtime.snapshot();
    for (i in 0...state.sensors.length) {
      final sensor = state.sensors.get(i);
      if (sensor.sensorId == definition.receiptSensor) {
        if (sensor.kind != "presence_input"
          || sensor.values.length != 1) {
          throw 'Blow-feed "${definition.id}" receipt acquisition is invalid';
        }
        return sensor.values.get(0) >= 0.5;
      }
    }
    throw 'Blow-feed "${definition.id}" lost its physical receipt sensor';
  }
  public function enable(on:Bool):Void model.enable(on);
  public function request():Void {
    final job = selected;
    if (job == null || model.transport.nextIdentity()
      != job.screw) {
      throw 'Blow-feed "${definition.id}" buffered identity disagrees with the fastening';
    }
    model.request();
  }
  public function reading():Null<ScrewFeederReading> return model.reading();
  public function faultDetail():Null<String> return model.faultDetail();
  public function safe():Void model.safe();
  public function reset():Void {
    model.reset();
    selected = null;
  }
  /** Confirms disposal only after the fastening runner completed its declared reject travel and release. */
  public function confirmRejected(identity:String):Void {
    final job = selected;
    if (job == null || job.screw != identity
      || job.recovery == null || model.transport.delivered != identity || driver.carried() != null
      || present()) {
      throw 'Blow-feed "${definition.id}" cannot confirm rejected screw "$identity" before measured release clear of the nosepiece';
    }
    model.confirmConsumed(identity);
  }
  public function poll(time:Float):Void model.poll(time);
  public function afterSimulationStep(timestamp:Int64):Void {
    final state = runtime.snapshot();
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP) {
      safe();
    }
    final id = model.transport.delivered;
    final job = selected;
    if (id != null && job != null && driver.carried() == null && !present()
      && parts.get("project:" + job.frame).carries(parts.get("project:" + id).freeBody())) {
      model.confirmConsumed(id);
    }
    model.poll(Int64.toFloat(timestamp) * 1e-9);
  }
}
