package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.machine.assembly.DriveSystem.MotorCompilation;
import materia.machine.assembly.MachineAssemblyDescription.EncoderRecord;
import materia.machine.assembly.MachineAssemblyDescription.MotorRecord;

/** Motor, driver, electrical supply, gearbox, and encoder checks and compilation for `DriveSystem`. */
class DriveMotors {
  public static function motorDriver(flat:FlatAssembly, record:MotorRecord):materia.machine.motion.MotorDriver {
    final member = flat.member(record.motor);
    if (member.motorDrive() == null) throw 'Motor "${record.actuator}": "${record.motor}" is not a motor part';
    final driver = flat.member(record.driver).motorDriver();
    if (driver == null) throw 'Motor "${record.actuator}": "${record.driver}" is not a driver part';
    return driver;
  }

  /** A modelled supply wins over the explicit fallback; an exposed boundary has no voltage of its own. */
  public static function driverVoltage(flat:FlatAssembly,
      id:String,
      driver:materia.machine.motion.MotorDriver,
      complete:Bool):Null<materia.machine.control.power.DcVoltage> {
    final trace = ServiceNetwork.trace(flat, ServiceNetwork.portRef(id, "power"));
    var voltage = driver.statedVoltage;
    if (trace.supplied) {
      // Energy traces to the pack, but a converter's output sets the driver's voltage.
      final delivered = ServiceNetwork.trace(flat,
        ServiceNetwork.portRef(id, "power"),
        (part, port) -> part.electricalSource() != null);
      final source = delivered.port;
      if (complete) {
        final checked = Diagnostics();
        ServiceNetwork.check(flat, checked, false);
        checked.throwIfErrors();
      }
      final part = flat.member(source.instanceId);
      final supply = part.electricalSource();
      if (!delivered.external && supply
        == null) {
        throw 'Power source "${source.instanceId}/${source.portName}" does not state an output voltage';
      }
      if (!delivered.external && supply != null) {
        voltage = supply.outputRating(source.portName).voltage;
      }
    } else if (!trace.supplied && trace.chain.length > 1) throw ServiceNetwork.unsuppliedMessage(trace.chain);
    if (voltage != null) materia.machine.motion.MotorDriver.validateVoltage(driver.rating, voltage);
    return voltage;
  }

  public static function resolveMotor(flat:FlatAssembly, record:MotorRecord, complete:Bool):AssemblyActuator {
    final driver = motorDriver(flat, record);
    final voltage = driverVoltage(flat, record.driver, driver, complete);
    if (voltage == null) throw 'Motor "${record.actuator}" needs a wired supply or a stated driver voltage';
    final motor = flat.member(record.motor).motorDrive();
    if (motor == null) throw 'Motor "${record.motor}" has no typed drive';
    final added = motor.actuator(record.actuator, record.joint, voltage.volts(), record.margin, driver.current.amps());
    final processVelocity = record.processVelocity ?? added.processVelocity;
    var motorBrake = added.brake;
    if (record.brake != null) {
      final binding = record.brake;
      final brake = flat.member(binding.part).motorBrakeSpec();
      if (brake == null || added.drive != "servo" || record.gearbox
        != null) {
        throw 'Motor "${record.actuator}" needs a direct servo brake part on its motor joint';
      }
      motorBrake = {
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
    final positionLoopRate = driver.rating.positionLoopRate > 0
      ? driver.rating.positionLoopRate : added.positionLoopRate;
    var servoBandwidthHz = added.servoBandwidthHz;
    var servoDampingRatio = added.servoDampingRatio;
    if (record.servoBandwidthHz != null || record.servoDampingRatio != null) {
      if (added.drive != "servo" || processVelocity != null || record.servoBandwidthHz == null
        || record.servoDampingRatio == null || !(record.servoBandwidthHz > 0)
        || !Math.isFinite(record.servoBandwidthHz) || !(record.servoDampingRatio > 0)
        || !Math.isFinite(record.servoDampingRatio) || (added.servoStiffness != null && added.servoStiffness != 0)
        || (added.servoDamping != null && added.servoDamping != 0)) {
        throw 'Motor "${record.actuator}" needs positive bandwidth/damping and no authored gains';
      }
      servoBandwidthHz = record.servoBandwidthHz;
      servoDampingRatio = record.servoDampingRatio;
    }
    final stepper = driver.rating.family == materia.machine.motion.MotorDriver.MotorDriverFamily.Stepper;
    if ((stepper && added.drive != "stepper") || (!stepper && added.drive
      != "servo")) {
      throw 'Motor "${record.actuator}" and driver "${record.driver}" have different drive families';
    }
    if (!stepper) {
      final winding = motor.electricalRating();
      if (winding == null) throw 'Servo "${record.motor}" needs winding ratings';
      final load = materia.machine.motion.ServoElectricalLoad(added, winding, driver);
      load.check(driver, voltage, record.actuator);
    }
    final microsteps = stepper ? driver.microsteps : added.microsteps;
    final maxStepRate = stepper ? driver.rating.maximumStepRate : added.maxStepRate;
    final quantities = added.assumptions == null ? [] : [for (value in added.assumptions) value];
    quantities.push({quantity: "speed limit", label: "driver ratings"});
    if (record.servoBandwidthHz != null) {
      quantities.push({
        quantity: "servo loop",
        label: 'Assumed ${record.servoBandwidthHz} Hz closed-loop bandwidth, damping ratio ${record.servoDampingRatio}; K=J*(2*pi*f)^2, C=2*zeta*J*2*pi*f, J from rotor and reflected rigid load'
      });
    }
    final assumed = added.assumed == null ? [] : [for (label in added.assumed) label];
    assumed.push("driver ratings");
    if (record.servoBandwidthHz != null) assumed.push("inertia-derived servo loop");
    var rotorInertia = added.rotorInertia;
    var gearRatio = added.gearRatio;
    var gearEfficiency = added.gearEfficiency;
    var gearStiffness = added.gearStiffness;
    final gearbox = record.gearbox;
    if (gearbox != null) {
      final part = flat.member(gearbox);
      final gear = part.reducerSpec();
      if (gear == null) throw 'Motor "${record.actuator}": "$gearbox" is not a gearbox part';
      final housing = flat.member(record.motor);
      final pocket = materia.machine.component.GearboxPocketFacet.of(housing);
      if (pocket != null) {
        if (gear.diameter >= pocket.pocketDiameter || gear.length + 0.5
          >= pocket.pocketLength) {
          throw 'Gearbox "$gearbox" does not fit motor housing "${record.motor}"';
        }
      }
      rotorInertia = (rotorInertia ?? 0.0) + gear.inputInertia;
      if (gear.inertiaAssumed) {
        assumed.push("gearbox input inertia");
        quantities.push({quantity: "inertia", label: "gearbox input inertia"});
      }
      gearRatio = gear.ratio;
      gearEfficiency = gear.efficiency;
      final outputStiffness = gear.outputStiffness;
      if (outputStiffness != null && outputStiffness > 0) {
        gearStiffness = outputStiffness;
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
    return {
      id: added.id,
      joint: added.joint,
      maxEffort: added.maxEffort,
      maxRate: added.maxRate,
      rotorInertia: rotorInertia,
      fullStepsPerRevolution: added.fullStepsPerRevolution,
      drive: added.drive,
      torqueSpeed: added.torqueSpeed,
      holdingTorque: added.holdingTorque,
      ratedTorque: added.ratedTorque,
      peakTorque: added.peakTorque,
      ratedSpeed: added.ratedSpeed,
      maxSpeed: added.maxSpeed,
      encoderCounts: added.encoderCounts,
      servoStiffness: added.servoStiffness,
      servoDamping: added.servoDamping,
      encoder: added.encoder,
      gearRatio: gearRatio,
      gearEfficiency: gearEfficiency,
      assumed: assumed,
      microsteps: microsteps,
      maxStepRate: maxStepRate,
      assumptions: quantities,
      positionLoopRate: positionLoopRate,
      processVelocity: processVelocity,
      brake: motorBrake,
      cylinder: added.cylinder,
      gearStiffness: gearStiffness,
      servoEncoderPlacement: added.servoEncoderPlacement,
      servoBandwidthHz: servoBandwidthHz,
      servoDampingRatio: servoDampingRatio
    };
  }

  /**
   * Check a motor binding against the parts as far as they are wired now. An incomplete module may
   * be wired by the assembly that includes it; its complete power graph is resolved on export.
   */
  public static function checkMotor(flat:FlatAssembly, record:MotorRecord):Void {
    if (record.processVelocity != null) {
      final process = record.processVelocity;
      if (process.speedChannel == null || process.speedChannel == "" || process.directionChannel == null
        || process.directionChannel == "" || process.speedChannel == process.directionChannel
        || !(process.radiansPerSpeedUnit > 0) || !Math.isFinite(process.radiansPerSpeedUnit)) {
        throw 'Motor "${record.actuator}" has an invalid process velocity binding';
      }
      var continuous = false;
      for (joint in flat.definition.joints) {
        if (joint.id == record.joint
          && joint.type == AssemblyJointType.Continuous) {
          continuous = true;
        }
      }
      if (!continuous) throw 'Process velocity motor "${record.actuator}" needs a continuous joint';
    }
    for (motor in flat.motors) {
      if (motor.actuator
        == record.actuator) {
        throw 'Duplicate assembly actuator "${record.actuator}"';
      }
    }
    for (cylinder in flat.cylinders) {
      if (cylinder.actuator == record.actuator
        || cylinder.joint == record.joint) {
        throw 'Joint "${record.joint}" already has a pneumatic drive';
      }
    }
    final driver = motorDriver(flat, record);
    if (driverVoltage(flat, record.driver, driver, false) != null) resolveMotor(flat, record, false);
  }

  public static function checkEncoder(flat:FlatAssembly, record:EncoderRecord):Void {
    final member = flat.member(record.part);
    if (!(member is materia.machine.motion.EncoderPart))
      throw 'Encoder "${record.encoder}": "${record.part}" is not an encoder part';
    for (existing in flat.encoders) {
      if (existing.encoder
        == record.encoder) {
        throw 'Duplicate assembly encoder "${record.encoder}"';
      }
    }
    if (record.actuator != null) {
      var found = false;
      for (motor in flat.motors) {
        if (motor.actuator == record.actuator) found = true;
      }
      if (!found) throw 'Encoder "${record.encoder}" reads unknown motor "${record.actuator}"';
    }
    member.encoder(record.encoder, record.joint);
  }

  /** Check the whole wired source, including simultaneous peak loads and regeneration. */
  public static function checkElectricalSources(flat:FlatAssembly):Void {
    final demands:Map<String, {rating:materia.machine.motion.ElectricalSupplyRating, peak:Float,
      regeneration:Float}> = [];
    for (record in flat.motors) {
      final motor = flat.member(record.motor).motorDrive();
      if (motor == null) throw 'Motor "${record.motor}" has no typed drive';
      final winding = motor.electricalRating();
      if (winding == null) continue; // Steppers retain their explicit current/pull-out model.
      final driver = motorDriver(flat, record);
      final trace = ServiceNetwork.trace(flat, ServiceNetwork.portRef(record.driver, "power"));
      if (!trace.supplied)
        throw 'Servo "${record.actuator}" needs a wired source with current and regenerative ratings';
      final port = ServiceNetwork.trace(flat,
        ServiceNetwork.portRef(record.driver, "power"),
        (part, port) -> part.electricalSource() != null).port;
      final source = flat.member(port.instanceId).electricalSource();
      if (source == null) throw 'Source "${port.instanceId}" has no electrical ratings';
      final rating = source.outputRating(port.portName);
      final actuator = motor.actuator(record.actuator,
        record.joint,
        rating.voltage.volts(),
        record.margin,
        driver.current.amps());
      final load = materia.machine.motion.ServoElectricalLoad(actuator, winding, driver);
      load.check(driver, rating.voltage, record.actuator);
      final demand = demands.get(port.instanceId);
      final prevPeak = demand?.peak ?? 0.0;
      final prevRegen = demand?.regeneration ?? 0.0;
      demands.set(port.instanceId, {
        rating: rating,
        peak: prevPeak + load.peakPower,
        regeneration: prevRegen + load.regenerativePower
      });
    }
    for (id => value in demands) {
      final demand = value;
      final rating = demand.rating;
      if (demand.peak > rating.voltage.volts() * rating.current.amps()
        + 1e-9) {
        throw 'Source "$id" supplies ${rating.voltage.volts() * rating.current.amps()} W DC; simultaneous servo demand is ${demand.peak} W';
      }
      if (demand.regeneration > rating.regenerativePower
        + 1e-9) {
        throw 'Source "$id" absorbs ${rating.regenerativePower} W; servo regeneration needs ${demand.regeneration} W';
      }
    }
  }

  /** Compile every binding anew; connecting a supply after binding must not leave an old curve. */
  public static function compileMotors(flat:FlatAssembly):MotorCompilation {
    checkElectricalSources(flat);
    final actuators = [for (record in flat.motors) resolveMotor(flat, record, true)];
    for (cylinder in flat.cylinders) actuators.push(DriveFluids.compileCylinder(flat, cylinder));
    final sensors:Array<AssemblyEncoder> = [];
    final nativeSensors = DriveFeedback.compileSensors(flat);
    for (record in flat.motors) {
      if (record.brake != null) {
        final binding = record.brake;
        for (sensor in nativeSensors) {
          if (sensor.id
            == binding.releasedSensor) {
            throw 'Duplicate brake contact "${binding.releasedSensor}"';
          }
        }
        nativeSensors.push({id: binding.releasedSensor, kind: "brake_released", joint: record.joint});
      }
    }
    final sensorIds:Map<String, Bool> = [];
    for (record in flat.encoders) {
      final part = flat.member(record.part) as? materia.machine.motion.EncoderPart
        ?? throw Exception('Expected EncoderPart for "${record.part}"');
      final sensor = part.encoder(record.encoder, record.joint);
      sensors.push(sensor);
      sensorIds.set(sensor.id, true);
      if (record.actuator != null) {
        for (i in 0...actuators.length) {
          final actuator = actuators[i];
          if (actuator.id == record.actuator) {
            // This explicitly bound joint encoder replaces the motor component's feedback assumption.
            actuators[i] = {
              id: actuator.id,
              joint: actuator.joint,
              maxEffort: actuator.maxEffort,
              maxRate: actuator.maxRate,
              rotorInertia: actuator.rotorInertia,
              fullStepsPerRevolution: actuator.fullStepsPerRevolution,
              drive: actuator.drive,
              torqueSpeed: actuator.torqueSpeed,
              holdingTorque: actuator.holdingTorque,
              ratedTorque: actuator.ratedTorque,
              peakTorque: actuator.peakTorque,
              ratedSpeed: actuator.ratedSpeed,
              maxSpeed: actuator.maxSpeed,
              encoderCounts: null,
              servoStiffness: actuator.servoStiffness,
              servoDamping: actuator.servoDamping,
              encoder: record.encoder,
              gearRatio: actuator.gearRatio,
              gearEfficiency: actuator.gearEfficiency,
              assumed: actuator.assumed == null ? null : [for (label in actuator.assumed)
                if (label != "motor-side encoder placement") label],
              microsteps: actuator.microsteps,
              maxStepRate: actuator.maxStepRate,
              assumptions: actuator.assumptions == null ? null : [for (item in actuator.assumptions)
                if (item.quantity != "encoder placement") item],
              positionLoopRate: actuator.positionLoopRate,
              processVelocity: actuator.processVelocity,
              brake: actuator.brake,
              cylinder: actuator.cylinder,
              gearStiffness: actuator.gearStiffness,
              servoEncoderPlacement: "output",
              servoBandwidthHz: actuator.servoBandwidthHz,
              servoDampingRatio: actuator.servoDampingRatio
            };
          }
        }
      }
    }
    for (i in 0...actuators.length) {
      final actuator = actuators[i];
      final counts = actuator.encoderCounts;
      if (actuator.drive == "servo" && actuator.encoder == null && counts != null && counts > 0) {
        final id = actuator.id + ".encoder";
        if (sensorIds.exists(id)) throw 'Duplicate assembly encoder "$id"';
        final gear = actuator.gearRatio;
        sensors.push({id: id, joint: actuator.joint, kind: "incremental", counts: counts * (gear ?? 1)});
        sensorIds.set(id, true);
        actuators[i] = {
          id: actuator.id,
          joint: actuator.joint,
          maxEffort: actuator.maxEffort,
          maxRate: actuator.maxRate,
          rotorInertia: actuator.rotorInertia,
          fullStepsPerRevolution: actuator.fullStepsPerRevolution,
          drive: actuator.drive,
          torqueSpeed: actuator.torqueSpeed,
          holdingTorque: actuator.holdingTorque,
          ratedTorque: actuator.ratedTorque,
          peakTorque: actuator.peakTorque,
          ratedSpeed: actuator.ratedSpeed,
          maxSpeed: actuator.maxSpeed,
          encoderCounts: null,
          servoStiffness: actuator.servoStiffness,
          servoDamping: actuator.servoDamping,
          encoder: id,
          gearRatio: actuator.gearRatio,
          gearEfficiency: actuator.gearEfficiency,
          assumed: actuator.assumed,
          microsteps: actuator.microsteps,
          maxStepRate: actuator.maxStepRate,
          assumptions: actuator.assumptions,
          positionLoopRate: actuator.positionLoopRate,
          processVelocity: actuator.processVelocity,
          brake: actuator.brake,
          cylinder: actuator.cylinder,
          gearStiffness: actuator.gearStiffness,
          servoEncoderPlacement: actuator.servoEncoderPlacement,
          servoBandwidthHz: actuator.servoBandwidthHz,
          servoDampingRatio: actuator.servoDampingRatio
        };
      }
    }
    return {actuators: actuators, encoders: sensors, sensors: nativeSensors};
  }
}
