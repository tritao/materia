package machinekit.assembly;

import machinekit.assembly.DriveSystem.MotorCompilation;
import machinekit.assembly.MachineAssemblyDescription.EncoderRecord;
import machinekit.assembly.MachineAssemblyDescription.MotorRecord;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyDefinition.AssemblyJointType;

/** Motor, driver, electrical supply, gearbox, and encoder checks and compilation for `DriveSystem`. */
@:allow(machinekit.assembly.DriveSystem)
@:allow(machinekit.assembly.DriveTransmission)
class DriveMotors {
  public static function motorDriver(flat:FlatAssembly, record:MotorRecord):machinekit.motion.MotorDriver {
    var member = flat.member(record.motor);
    if (member.motorDrive() == null) throw 'Motor "${record.actuator}": "${record.motor}" is not a motor part';
    var driver = flat.member(record.driver).motorDriver();
    if (driver == null) throw 'Motor "${record.actuator}": "${record.driver}" is not a driver part';
    return driver;
  }

  /** A modelled supply wins over the explicit fallback; an exposed boundary has no voltage of its own. */
  public static function driverVoltage(flat:FlatAssembly,
      id:String,
      driver:machinekit.motion.MotorDriver,
      complete:Bool):Null<machinekit.power.DcVoltage> {
    var trace = ServiceNetwork.trace(flat, ServiceNetwork.portRef(id, "power"));
    var voltage = driver.statedVoltage;
    if (trace.supplied) {
      // Energy traces to the pack, but a converter's output sets the driver's voltage.
      var delivered = ServiceNetwork.trace(flat,
        ServiceNetwork.portRef(id, "power"),
        (part, port) -> part.electricalSource() != null);
      var source = delivered.port;
      if (complete) {
        var checked = new Diagnostics();
        ServiceNetwork.check(flat, checked, false);
        checked.throwIfErrors();
      }
      var part = flat.member(source.instanceId);
      var supply = part.electricalSource();
      if (!delivered.external && supply
        == null) throw 'Power source "${source.instanceId}/${source.portName}" does not state an output voltage';
      if (!delivered.external && supply != null) {
        voltage = supply.outputRating(source.portName).voltage;
      }
    } else if (!trace.supplied && trace.chain.length > 1) throw ServiceNetwork.unsuppliedMessage(trace.chain);
    if (voltage != null) machinekit.motion.MotorDriver.validateVoltage(driver.rating, voltage);
    return voltage;
  }

  public static function resolveMotor(flat:FlatAssembly, record:MotorRecord, complete:Bool):AssemblyActuator {
    var driver = motorDriver(flat, record);
    var voltage = driverVoltage(flat, record.driver, driver, complete);
    if (voltage == null) throw 'Motor "${record.actuator}" needs a wired supply or a stated driver voltage';
    var motor = flat.member(record.motor).motorDrive();
    if (motor == null) throw 'Motor "${record.motor}" has no typed drive';
    var added = motor.actuator(record.actuator, record.joint, voltage.volts(), record.margin, driver.current.amps());
    if (record.processVelocity != null) added.processVelocity = record.processVelocity;
    if (record.brake != null) {
      var binding = record.brake;
      var brake = flat.member(binding.part).motorBrakeSpec();
      if (brake == null || added.drive != "servo" || record.gearbox
        != null) throw 'Motor "${record.actuator}" needs a direct servo brake part on its motor joint';
      added.brake = {
        id: binding.part,
        releaseChannel: binding.releaseChannel,
        releasedSensor: binding.releasedSensor,
        holdingEffort: brake.holdingTorque(),
        releaseDelay: brake.releaseDelaySeconds(),
        applicationDelay: brake.applicationDelaySeconds(),
        releaseTimeoutMs: binding.releaseTimeoutMs,
        feedbackMaxAgeMs: binding.feedbackMaxAgeMs
      };
    }
    if (driver.rating.positionLoopRate > 0) added.positionLoopRate = driver.rating.positionLoopRate;
    if (record.servoBandwidthHz != null || record.servoDampingRatio != null) {
      if (added.drive != "servo" || added.processVelocity != null || record.servoBandwidthHz == null
        || record.servoDampingRatio == null || !(record.servoBandwidthHz > 0)
        || !Math.isFinite(record.servoBandwidthHz) || !(record.servoDampingRatio > 0)
        || !Math.isFinite(record.servoDampingRatio) || (added.servoStiffness != null && added.servoStiffness != 0)
        || (added.servoDamping != null && added.servoDamping != 0))
        throw 'Motor "${record.actuator}" needs positive bandwidth/damping and no authored gains';
      added.servoBandwidthHz = record.servoBandwidthHz;
      added.servoDampingRatio = record.servoDampingRatio;
    }
    var stepper = driver.rating.family == machinekit.motion.MotorDriver.MotorDriverFamily.Stepper;
    if ((stepper && added.drive != "stepper") || (!stepper && added.drive
      != "servo")) throw 'Motor "${record.actuator}" and driver "${record.driver}" have different drive families';
    if (!stepper) {
      var winding = motor.electricalRating();
      if (winding == null) throw 'Servo "${record.motor}" needs winding ratings';
      var load = new machinekit.motion.ServoElectricalLoad(added, winding, driver);
      load.check(driver, voltage, record.actuator);
    }
    if (stepper) {
      added.microsteps = driver.microsteps;
      added.maxStepRate = driver.rating.maximumStepRate;
    }
    var quantities = added.assumptions == null ? [] : [for (value in added.assumptions) value];
    added.assumptions = quantities;
    quantities.push({quantity: "speed limit", label: "driver ratings"});
    if (record.servoBandwidthHz != null) {
      quantities.push({
        quantity: "servo loop",
        label: 'Assumed ${record.servoBandwidthHz} Hz closed-loop bandwidth, damping ratio ${record.servoDampingRatio}; K=J*(2*pi*f)^2, C=2*zeta*J*2*pi*f, J from rotor and reflected rigid load'
      });
    }
    var assumed = added.assumed == null ? [] : [for (label in added.assumed) label];
    assumed.push("driver ratings");
    if (record.servoBandwidthHz != null) assumed.push("inertia-derived servo loop");
    added.assumed = assumed;
    var gearbox = record.gearbox;
    if (gearbox != null) {
      var part = flat.member(gearbox);
      if (part.reducerSpec() == null) throw 'Motor "${record.actuator}": "$gearbox" is not a gearbox part';
      var gear:machinekit.motion.ReducerSpec = cast part.reducerSpec();
      var housing = flat.member(record.motor);
      if ((housing is machinekit.robotics.GearedArmJoint)) {
        var pocket:machinekit.robotics.GearedArmJoint = cast housing;
        if (gear.diameter >= pocket.pocketDiameter || gear.length + 0.5
          >= pocket.pocketLength) throw 'Gearbox "$gearbox" does not fit motor housing "${record.motor}"';
      }
      added.rotorInertia = (added.rotorInertia == null ? 0.0 : added.rotorInertia) + gear.inputInertia;
      if (gear.inertiaAssumed) {
        assumed.push("gearbox input inertia");
        quantities.push({quantity: "inertia", label: "gearbox input inertia"});
      }
      added.gearRatio = gear.ratio;
      added.gearEfficiency = gear.efficiency;
      var outputStiffness = gear.outputStiffness;
      if (outputStiffness != null && outputStiffness > 0) {
        added.gearStiffness = outputStiffness;
        if (gear.stiffnessAssumed == true) {
          assumed.push("gearbox torsional stiffness");
          quantities.push({quantity: "stiffness", label: "explicitly assumed gearbox output torsional stiffness"});
        }
      }
      if (gear.assumed) {
        assumed.push("gearbox ratio");
        assumed.push("gearbox efficiency");
        quantities.push({quantity: "efficiency", label: "gearbox efficiency"});
      }
    }
    return added;
  }

  /**
	 * Check a motor binding against the parts as far as they are wired now. An incomplete module may
	 * be wired by the assembly that includes it; its complete power graph is resolved on export.
	 */
  public static function checkMotor(flat:FlatAssembly, record:MotorRecord):Void {
    if (record.processVelocity != null) {
      var process = record.processVelocity;
      if (process.speedChannel == null || process.speedChannel.length == 0 || process.directionChannel == null
        || process.directionChannel.length == 0 || process.speedChannel == process.directionChannel
        || !(process.radiansPerSpeedUnit > 0) || !Math.isFinite(process.radiansPerSpeedUnit))
        throw 'Motor "${record.actuator}" has an invalid process velocity binding';
      var continuous = false;
      for (joint in flat.definition.joints) if (joint.id == record.joint
        && joint.type == AssemblyJointType.Continuous) continuous = true;
      if (!continuous) throw 'Process velocity motor "${record.actuator}" needs a continuous joint';
    }
    for (motor in flat.motors) if (motor.actuator
      == record.actuator) throw 'Duplicate assembly actuator "${record.actuator}"';
    for (cylinder in flat.cylinders) if (cylinder.actuator == record.actuator
      || cylinder.joint == record.joint) throw 'Joint "${record.joint}" already has a pneumatic drive';
    var driver = motorDriver(flat, record);
    if (driverVoltage(flat, record.driver, driver, false) != null) resolveMotor(flat, record, false);
  }

  public static function checkEncoder(flat:FlatAssembly, record:EncoderRecord):Void {
    var member = flat.member(record.part);
    if (!(member is machinekit.motion.EncoderPart))
      throw 'Encoder "${record.encoder}": "${record.part}" is not an encoder part';
    for (existing in flat.encoders) if (existing.encoder
      == record.encoder) throw 'Duplicate assembly encoder "${record.encoder}"';
    if (record.actuator != null) {
      var found = false;
      for (motor in flat.motors) if (motor.actuator == record.actuator) found = true;
      if (!found) throw 'Encoder "${record.encoder}" reads unknown motor "${record.actuator}"';
    }
    var part:machinekit.motion.EncoderPart = cast member;
    part.encoder(record.encoder, record.joint);
  }

  /** Check the whole wired source, including simultaneous peak loads and regeneration. */
  public static function checkElectricalSources(flat:FlatAssembly):Void {
    var demands:Map<String, {rating:machinekit.motion.ElectricalSupplyRating, peak:Float, regeneration:Float}> = [];
    for (record in flat.motors) {
      var motor = flat.member(record.motor).motorDrive();
      if (motor == null) throw 'Motor "${record.motor}" has no typed drive';
      var winding = motor.electricalRating();
      if (winding == null) continue; // Steppers retain their explicit current/pull-out model.
      var driver = motorDriver(flat, record);
      var trace = ServiceNetwork.trace(flat, ServiceNetwork.portRef(record.driver, "power"));
      if (!trace.supplied)
        throw 'Servo "${record.actuator}" needs a wired source with current and regenerative ratings';
      var port = ServiceNetwork.trace(flat,
        ServiceNetwork.portRef(record.driver, "power"),
        (part, port) -> part.electricalSource() != null).port;
      var source = flat.member(port.instanceId).electricalSource();
      if (source == null) throw 'Source "${port.instanceId}" has no electrical ratings';
      var rating = source.outputRating(port.portName);
      var actuator = motor.actuator(record.actuator,
        record.joint,
        rating.voltage.volts(),
        record.margin,
        driver.current.amps());
      var load = new machinekit.motion.ServoElectricalLoad(actuator, winding, driver);
      load.check(driver, rating.voltage, record.actuator);
      var demand = demands.get(port.instanceId);
      if (demand == null) {
        demand = {rating: rating, peak: 0, regeneration: 0};
        demands.set(port.instanceId, demand);
      }
      demand.peak += load.peakPower;
      demand.regeneration += load.regenerativePower;
    }
    for (id in demands.keys()) {
      var demand = demands.get(id), rating = demand.rating;
      if (demand.peak > rating.voltage.volts() * rating.current.amps()
        + 1e-9)
        throw 'Source "$id" supplies ${rating.voltage.volts() * rating.current.amps()} W DC; simultaneous servo demand is ${demand.peak} W';
      if (demand.regeneration > rating.regenerativePower
        + 1e-9)
        throw 'Source "$id" absorbs ${rating.regenerativePower} W; servo regeneration needs ${demand.regeneration} W';
    }
  }

  /** Compile every binding anew; connecting a supply after binding must not leave an old curve. */
  public static function compileMotors(flat:FlatAssembly):MotorCompilation {
    checkElectricalSources(flat);
    var actuators = [for (record in flat.motors) resolveMotor(flat, record, true)];
    for (cylinder in flat.cylinders) actuators.push(DriveFluids.compileCylinder(flat, cylinder));
    var sensors:Array<AssemblyEncoder> = [];
    var nativeSensors = DriveFeedback.compileSensors(flat);
    for (record in flat.motors) if (record.brake != null) {
      var binding = record.brake;
      for (sensor in nativeSensors) if (sensor.id
        == binding.releasedSensor) throw 'Duplicate brake contact "${binding.releasedSensor}"';
      nativeSensors.push({id: binding.releasedSensor, kind: "brake_released", joint: record.joint});
    }
    var sensorIds:Map<String, Bool> = [];
    for (record in flat.encoders) {
      var part:machinekit.motion.EncoderPart = cast flat.member(record.part);
      var sensor = part.encoder(record.encoder, record.joint);
      sensors.push(sensor);
      sensorIds.set(sensor.id, true);
      if (record.actuator != null) for (actuator in actuators) if (actuator.id == record.actuator) {
        actuator.encoder = record.encoder;
        actuator.servoEncoderPlacement = "output";
        // This explicitly bound joint encoder replaces the motor component's feedback assumption.
        if (actuator.assumed != null) actuator.assumed = [for (label in actuator.assumed)
          if (label != "motor-side encoder placement") label];
        if (actuator.assumptions != null) actuator.assumptions = [for (item in actuator.assumptions)
          if (item.quantity != "encoder placement") item];
        actuator.encoderCounts = null;
      }
    }
    for (actuator in actuators) {
      var counts = actuator.encoderCounts;
      if (actuator.drive == "servo" && actuator.encoder == null && counts != null && counts > 0) {
        var id = actuator.id + ".encoder";
        if (sensorIds.exists(id)) throw 'Duplicate assembly encoder "$id"';
        var gear = actuator.gearRatio;
        sensors.push({id: id, joint: actuator.joint, kind: "incremental", counts: counts * (gear == null ? 1 : gear)});
        sensorIds.set(id, true);
        actuator.encoder = id;
        actuator.encoderCounts = null;
      }
    }
    return {actuators: actuators, encoders: sensors, sensors: nativeSensors};
  }
}
