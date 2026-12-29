package materia.robot.device;

import materia.robot.model.Actuator;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Transmission;
import materia.robot.runtime.StepTicks;
import materia.robot.runtime.VirtualActuatorOptions;

/** Joint transmission mapping and step scaling for a bound stepper channel. */
typedef BoundChannelTransmission = {
  jointIndex:Int,
  ratio:Float,
  offset:Float,
  stepsPerUnit:Float
}

/** Step-rate, tick spacing, direction setup, and skew limits for a bound channel. */
typedef BoundChannelTiming = {
  maxRate:Float,
  minStepTicks:Int,
  directionSetupTicks:Int,
  skewBound:Float
}

/** Physical shaft feedback mapping and motor hold dynamics for a bound channel. */
typedef BoundChannelFeedback = {
  jointIndex:Int,
  ratio:Float,
  offset:Float,
  ?holdStiffness:Float,
  ?holdInertia:Float
}

/** One RKD6 channel as the device sees it: a stepper actuator's transmission into a joint, in steps. */
class BoundChannel {
  public final jointIndex:Int;
  /** Device actuator coordinate per joint unit; negative when the driver is wired reversed. */
  public final ratio:Float;
  public final offset:Float;
  public final stepsPerUnit:Float;
  /** Continuous actuator-rate ceiling before `minStepTicks` quantizes it to controller periods. */
  public final maxRate:Float;
  /** The least whole step-tick periods between steps, which the device enforces (`StepTicks`). */
  public final minStepTicks:Int;
  public final directionSetupTicks:Int;
  public final skewBound:Float;
  /** Original physical shaft mapping, before collapsing its leader coupling. */
  public final feedbackJointIndex:Int;
  public final feedbackRatio:Float;
  public final feedbackOffset:Float;
  /** The stiffness the actuator holds its shaft joint with and the inertia that joint turns (see `VirtualActuatorOptions`). */
  public final holdStiffness:Float;
  public final holdInertia:Float;

  public function new(public final channel:Int,
      public final actuatorId:String,
      transmission:BoundChannelTransmission,
      timing:BoundChannelTiming,
      feedback:BoundChannelFeedback) {
    this.jointIndex = transmission.jointIndex;
    this.ratio = transmission.ratio;
    this.offset = transmission.offset;
    this.stepsPerUnit = transmission.stepsPerUnit;
    this.maxRate = timing.maxRate;
    this.minStepTicks = timing.minStepTicks;
    this.directionSetupTicks = timing.directionSetupTicks;
    this.skewBound = timing.skewBound;
    this.feedbackJointIndex = feedback.jointIndex;
    this.feedbackRatio = feedback.ratio;
    this.feedbackOffset = feedback.offset;
    this.holdStiffness = feedback.holdStiffness ?? 0.0;
    this.holdInertia = feedback.holdInertia ?? 0.0;
  }
}

/** An input channel joined to the physical actuator whose step count it captures. */
class BoundInput {
  public function new(public final wiring:DeviceInput, public final actuatorChannel:Int) {}
}

/**
 * The join of a machine model and a deployment's wiring into the device's actuator layout. The
 * model owns the motor's full steps and the transmission; the layout owns which channel drives
 * which actuator and its direction. Microstepping is a model driver setting; the board owns the step tick.
 * Nothing falls back to a default: a stepper without a channel, or a channel without a stepper,
 * is an error.
 */
class DeviceBinding {
  /**
   * A copy of the model whose stepper actuators are no faster than the step tick can drive them,
   * so the limits planning reads from it (RobotModel.coupledLimits) are the device's real ceiling.
   */
  public final model:RobotModel;

  function new(public final channels:Array<BoundChannel>, model:RobotModel, public final stepTickHz:Int,
      public final inputs:Array<BoundInput>) {
    this.model = model;
  }

  /** Controller rate ceilings for host planning; GPIO deployment is not implied. */
  public static function planningModel(robot:RobotModel, stepTickHz:Int):RobotModel {
    final layout = DeviceLayout.forSteppers(robot);
    final model = layout.channels.length == 0
      ? RobotModelCodec.decode(RobotModelCodec.encode(robot)) : bindActuators(robot,
      layout,
      stepTickHz).model;
    model.materializeLimits();
    return model;
  }

  static function bindActuators(robot:RobotModel, layout:DeviceLayout, stepTickHz:Int):{
    model:RobotModel,
    channels:Array<BoundChannel>,
    wired:Map<String, Int>
  } {
    if (robot == null || layout == null) throw "Device binding requires a model and a layout";
    if (stepTickHz <= 0) throw "Device binding requires a positive step tick rate";
    if (layout.channels.length == 0 || layout.channels.length > 64) throw "Device layout needs from 1 to 64 channels";
    final tightened = RobotModelCodec.decode(RobotModelCodec.encode(robot));
    final wired = Map<String, Int>();
    final bound:Array<BoundChannel> = [];
    for (position in 0...layout.channels.length) {
      final channel = layout.channels[position];
      if (channel.index
        != position) {
        throw 'Device layout channel ${channel.index} is out of order: expected channel $position';
      }
      final name = channel.actuator;
      if (name == null) throw 'Device layout channel $position names no actuator; a joint-only channel cannot be wired';
      if (wired.exists(name))
        throw 'Device layout drives actuator "$name" from channels ${wired.get(name)} and $position';
      wired.set(name, position);
      final actuator = find(robot, name);
      if (actuator
        == null) {
        throw 'Device layout channel $position names actuator "$name", which the model does not have';
      }
      if (actuator.fullStepsPerRevolution
        <= 0.0) {
        throw 'Actuator "$name" on channel $position is not a stepper: the model gives it no full steps per revolution';
      }
      final mapping = DeviceTransmission.of(robot, actuator);
      if (!mapping.singleLeader
        && channel.skewBound > 0) {
        throw "RKD6 cannot guard skew on a multiple-input transmission";
      }
      final jointIndex = mapping.jointIndex;
      final ratio = mapping.ratio;
      final offset = mapping.offset;
      final setting = actuator.microsteps, driverRate = actuator.maxStepRate;
      if (setting == null
        || driverRate == null) {
        throw 'Stepper actuator "$name" requires microsteps and a driver step-rate ceiling';
      }
      final stepsPerUnit = StepTicks.wire(actuator.fullStepsPerRevolution * setting / (2.0 * Math.PI));
      final pulseRate:Float = Math.min(stepTickHz, driverRate);
      final ceiling = pulseRate / stepsPerUnit;
      final motorRate = actuator.planningRate();
      final rate = motorRate == null ? ceiling : Math.min(motorRate, ceiling);
      // The device steps at most once per `ticks` (an integer chosen here, from the driver's ceiling and the
      // motor's speed in deployed steps), so planning uses the rate those ticks reach, never more.
      final ticks = StepTicks.forLimit(motorRate == null ? driverRate : Math.min(driverRate, motorRate * stepsPerUnit),
        stepTickHz);
      var feedbackJoint = -1, feedbackRatio = 0.0, feedbackOffset = 0.0;
      switch actuator.transmission {
        case SimpleTransmission(shaft, directRatio, directOffset):
          for (index in 0...robot.joints.length) {
            if (robot.joints[index].id == shaft) feedbackJoint = index;
          }
          feedbackRatio = directRatio * channel.direction;
          feedbackOffset = directOffset;
      }
      if (feedbackJoint < 0 || !Math.isFinite(feedbackRatio) || feedbackRatio == 0
        || !Math.isFinite(feedbackOffset)) {
        throw "Device actuator has no valid physical feedback mapping";
      }
      // The stepper holds its shaft as a stepper does (`MotorHold`: its torque-angle stiffness through the transmission),
      // whether the load is a belt's spring or rigid. A stepper known only by its steps has no hold: the simulation keeps
      // its generic position law for the joint.
      var holdStiffness = 0.0, holdInertia = 0.0;
      final hold = materia.robot.model.MotorHold.of(robot, actuator);
      if (hold != null) {
        holdStiffness = hold.stiffness;
        holdInertia = hold.inertia;
      }
      bound.push(BoundChannel(position,
        name,
        {
          jointIndex: jointIndex,
          ratio: ratio * channel.direction,
          offset: offset,
          stepsPerUnit: stepsPerUnit
        },
        {
          maxRate: rate,
          minStepTicks: ticks,
          directionSetupTicks: channel.directionSetupTicks,
          skewBound: channel.skewBound
        },
        {
          jointIndex: feedbackJoint,
          ratio: feedbackRatio,
          offset: feedbackOffset,
          holdStiffness: holdStiffness,
          holdInertia: holdInertia
        }));
      final capped = find(tightened, name);
      if (capped != null) {
        if ((stepTickHz < driverRate)
          && (motorRate == null || rate < motorRate)) {
          capped.speedLimiter = "controller tick";
        }
        // Plan at the rate the device's whole ticks reach rather than letting the motor lag a faster
        // continuous-rate trajectory and keep moving after its nominal stop.
        capped.maxRate = Math.min(rate, StepTicks.rate(ticks, stepsPerUnit, stepTickHz));
      }
    }
    for (actuator in robot.actuators) {
      if (actuator.fullStepsPerRevolution > 0.0
        && !wired.exists(actuator.id)) {
        throw 'Stepper actuator "${actuator.id}" has no channel in the device layout';
      }
    }
    // RKD6 skew comparison normalizes pulse counts by ratio, but carries no
    // coordinate zeros. Equal zeros cancel; distinct zeros need a wire extension.
    for (first in 0...bound.length) {
      for (second in first + 1...bound.length) {
        final a = bound[first], b = bound[second];
        if (a.jointIndex == b.jointIndex && (a.skewBound > 0 || b.skewBound > 0)
          && Math.abs(a.offset - b.offset) > 1e-12) {
          throw "RKD6 skew groups require equal leader-coordinate offsets";
        }
      }
    }
    return {model: tightened, channels: bound, wired: wired};
  }

  public static function bind(robot:RobotModel, layout:DeviceLayout, stepTickHz:Int):DeviceBinding {
    final rates = bindActuators(robot, layout, stepTickHz);
    final tightened = rates.model;
    final bound = rates.channels;
    final wired = rates.wired;
    final inputs:Array<BoundInput> = [];
    final seen = Map<String, Bool>();
    if (layout.inputs.length > 64) throw "Device layout supports at most 64 inputs";
    for (input in layout.inputs) {
      if (input.index != inputs.length
        || seen.exists(input.switchId)) {
        throw "Device input indices or switch IDs are duplicated";
      }
      seen.set(input.switchId, true);
      final matching = [for (contact in robot.switches) if (contact.id == input.switchId) contact];
      if (matching.length != 1) throw "Device input must name one model switch";
      final actuatorChannel = wired.get(input.actuator);
      if (actuatorChannel == null) throw "Device input names an unwired actuator";
      final channel = bound[actuatorChannel];
      final contact = matching[0];
      if (robot.joints[channel.jointIndex].id
        != contact.joint) {
        throw "Device input actuator does not drive its switch axis";
      }
      final actuator = find(robot, input.actuator);
      if (actuator == null) throw "Device input actuator is missing";
      final shaft = switch actuator.transmission {
        case SimpleTransmission(joint, _, _):
          joint;
      };
      if (contact.driveJoint != null
        && shaft != contact.driveJoint) {
        throw "Device input actuator does not match its physical switch side";
      }
      inputs.push(BoundInput(input, actuatorChannel));
    }
    for (contact in robot.switches) {
      if (!seen.exists(contact.id)) {
        throw "Model switch has no deployment input: "
          + contact.id;
      }
    }
    tightened.materializeLimits();
    return DeviceBinding(bound, tightened, stepTickHz, inputs);
  }

  /** Ideal physical switches, quantized conservatively to an emitted step boundary. */
  public function virtualInputs():Array<materia.robot.runtime.VirtualInputOptions> {
    final result:Array<materia.robot.runtime.VirtualInputOptions> = [];
    for (input in inputs) {
      final matched = [for (contact in model.switches) if (contact.id == input.wiring.switchId) contact];
      if (matched.length != 1) throw "Virtual input has no unique model switch";
      final contact = matched[0];
      final channel = channels[input.actuatorChannel];
      final raw = channel.ratio * (contact.trip - channel.offset) * channel.stepsPerUnit;
      if (!Math.isFinite(raw)
        || Math.abs(raw) > 9007199254740991.0) {
        throw "Virtual switch step threshold exceeds exact integer precision";
      }
      final above = contact.side * channel.ratio > 0;
      final quantized = above ? Math.fceil(raw) : Math.ffloor(raw);
      result.push(materia.robot.runtime.VirtualInputOptions(contact.id,
        input.actuatorChannel,
        std.Int64.fromFloat(quantized),
        above,
        input.wiring.activeHigh));
    }
    return result;
  }

  /** The channels as an in-process virtual device's actuators. */
  public function virtualActuators():Array<VirtualActuatorOptions> return [for (channel in channels)
    VirtualActuatorOptions(channel.actuatorId,
    channel.jointIndex,
    channel.ratio,
    channel.offset,
    channel.stepsPerUnit,
    {
      minStepTicks: channel.minStepTicks,
      directionSetupTicks: channel.directionSetupTicks,
      skewBound: channel.skewBound,
      feedbackJointIndex: channel.feedbackJointIndex,
      feedbackRatio: channel.feedbackRatio,
      feedbackOffset: channel.feedbackOffset,
      holdStiffness: channel.holdStiffness,
      holdInertia: channel.holdInertia
    })];

  static function find(robot:RobotModel, id:String):Null<Actuator> {
    for (actuator in robot.actuators) {
      if (actuator.id == id) return actuator;
    }
    return null;
  }
}
