package materia.cadbridge;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive;
import materia.robot.model.Encoder;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.Sensor;
import materia.robot.model.TorqueSpeedCurve;
import materia.robot.model.Transmission;

/** Mounts an assembly's motors, encoders, sensors, switches and flange frames on its lowered robot model. */
internal class AssemblySimulationDevices {
  /** A motor on a joint: its effort and rate in robot units, and its rotor turning with the joint. */
  public static function addActuators(lowering:AssemblySimulationLowering):Void {
    final definition = lowering.definition;
    final model = lowering.model;
    final placement = lowering.placement;
    final scale = lowering.scale;
    final ownedJoints = lowering.ownedJoints;
    final selected = lowering.selected;
    if (definition.actuators != null) {
      for (actuator in definition.actuators) {
        if (ownedJoints != null && !selected.exists(actuator.joint)) continue;
        var driven:Null<Joint> = null;
        for (joint in model.joints) {
          if (joint.id == actuator.joint) driven = joint;
        }
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == actuator.joint) edge = candidate;
        }
        if (driven == null || edge == null) throw 'Assembly actuator "${actuator.id}" drives no simulated joint';
        // The actuator works in assembly units from the joint's zero; the robot joint is in SI
        // units from its initial placement: joint = (actuator - initial) * factor.
        final factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
        final initial = placement.joint(actuator.joint);
        // A gearbox turns the motor `gearRatio` times for one unit of the joint: the actuator coordinate is that much more.
        final gear = actuator.gearRatio ?? 1.0;
        final added = Actuator(actuator.id,
          actuator.maxEffort,
          actuator.maxRate,
          Transmission.SimpleTransmission(driven.id, gear / factor, -initial * factor));
        final cylinder = actuator.cylinder;
        if (cylinder != null) {
          final retracted = cylinder.extendSign > 0.0 ? driven.limits.lower : driven.limits.upper;
          final fluid = ActuatorDrive.fromCylinderSpec(cylinder, scale, retracted);
          added.drive = fluid;
          final pneumatic = fluid.pneumatic();
          if (pneumatic != null && edge.stop == null && driven.limits.overtravel > 0.0) {
            driven.limitTimeConstant = pneumatic.limitTimeConstant(driven.child.mass, driven.limits.overtravel);
            driven.limitDampingRatio = 1.0;
          }
        }
        if (actuator.processVelocity != null)
          added.processVelocity = materia.robot.model.ProcessVelocityDrive.fromSpec(actuator.processVelocity);
        if (actuator.gearEfficiency != null) added.efficiency = actuator.gearEfficiency;
        if (actuator.servoEncoderPlacement != null) added.servoEncoderPlacement = actuator.servoEncoderPlacement;
        if (actuator.gearStiffness != null) added.transmissionStiffness = actuator.gearStiffness / (factor * factor);
        if (actuator.assumed != null) added.assumed = [for (label in actuator.assumed) label];
        added.microsteps = actuator.microsteps;
        added.maxStepRate = actuator.maxStepRate;
        final steps = actuator.fullStepsPerRevolution;
        if (steps != null) added.fullStepsPerRevolution = steps;
        final inertia = actuator.rotorInertia ?? 0.0;
        // The drive's speeds are in the actuator's own units, like `maxRate`.
        final curve = actuator.torqueSpeed == null ? null : TorqueSpeedCurve.unflatten(actuator.torqueSpeed);
        final holding = actuator.holdingTorque;
        final rated = actuator.ratedTorque;
        final peak = actuator.peakTorque;
        final ratedSpeed = actuator.ratedSpeed;
        final topSpeed = actuator.maxSpeed;
        if (actuator.drive == "stepper"
          && steps != null && curve != null && holding != null) {
          added.drive = StepperDrive(steps,
            inertia,
            holding,
            curve);
        }
        else if (actuator.drive == "servo"
          && rated != null && peak != null && ratedSpeed != null && topSpeed != null) {
          added.drive = ServoDrive(rated,
            peak,
            ratedSpeed,
            topSpeed,
            inertia,
            actuator.encoderCounts ?? 0.0,
            curve);
        }
        if (actuator.positionLoopRate != null) added.positionLoopRate = actuator.positionLoopRate;
        if (actuator.servoStiffness != null) added.servoStiffness = actuator.servoStiffness;
        if (actuator.servoDamping != null) added.servoDamping = actuator.servoDamping;
        if (actuator.servoBandwidthHz != null) added.servoBandwidthHz = actuator.servoBandwidthHz;
        if (actuator.servoDampingRatio != null) added.servoDampingRatio = actuator.servoDampingRatio;
        // The encoder that reads the motor is its own sensor; a servo that names one does not also hold a count.
        if (actuator.encoder != null) added.encoder = actuator.encoder;
        if (actuator.assumptions != null) added.assumptions = actuator.assumptions.copy();
        model.addActuator(added);
        if (actuator.brake != null)
          model.brakes.push(materia.robot.model.Brake.fromSpec(actuator.joint, actuator.brake));
        if (actuator.rotorInertia != null)
          // The rotor turns `gear` times as fast as the joint, so its inertia at the joint is `gear` squared times as much.
          driven.armature += edge.type == AssemblyJointType.Prismatic ? 0.0 : actuator.rotorInertia * gear * gear;
      }
    }
  }

  /** Sensors on joints, counted per millimetre when sliding and per revolution when turning. */
  public static function addEncoders(lowering:AssemblySimulationLowering):Void {
    final definition = lowering.definition;
    final model = lowering.model;
    final ownedJoints = lowering.ownedJoints;
    final selected = lowering.selected;
    if (definition.encoders != null) {
      for (encoder in definition.encoders) {
        if (ownedJoints != null && !selected.exists(encoder.joint)) continue;
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == encoder.joint) edge = candidate;
        }
        var onJoint:Null<Joint> = null;
        for (joint in model.joints) {
          if (joint.id == encoder.joint) onJoint = joint;
        }
        if (edge == null || onJoint == null) throw 'Assembly encoder "${encoder.id}" reads no simulated joint';
        model.addEncoder(Encoder.fromAssemblySpec(encoder, edge.type == AssemblyJointType.Prismatic));
      }
    }
  }

  /** Cabinet inputs and the frames their sensing heads are mounted at. */
  public static function addSensors(lowering:AssemblySimulationLowering,
      ownedSensors:Null<Array<String>>, selectedSensors:Map<String, Bool>):Void {
    final definition = lowering.definition;
    final definitions = lowering.definitions;
    final model = lowering.model;
    final links = lowering.links;
    final placement = lowering.placement;
    final scale = lowering.scale;
    final rootFrame = lowering.rootFrame;
    final free = lowering.free;
    final linkIndexOfPart = lowering.linkIndexOfPart;
    final ownedJoints = lowering.ownedJoints;
    final selected = lowering.selected;
    if (definition.sensors != null) {
      for (sensor in definition.sensors) {
        if (ownedSensors != null && !selectedSensors.exists(sensor.id)) continue;
        // Assembly presence heads are cabinet inputs backed by the simulated
        // free-object volume source. Keep that source external to RobotKit's
        // bounded native sensor pool, just like wired cell digital inputs.
        // A robot zone is the same kind of cabinet input, backed by the robots' bodies.
        // A pressure switch is a cabinet input too, backed by the simulated fluid supply it watches.
        final runtimeKind = if (sensor.kind
          == "presence") "presence_input" else if (sensor.kind == "robot_zone") "zone_input"
          else if (sensor.kind == "pressure_switch") "pressure_input" else sensor.kind;
        final added = model.addSensor(Sensor(sensor.id, runtimeKind, 0.0, sensor.id));
        added.role = sensor.role;
        if (sensor.kind == "brake_released") {
          if (sensor.joint == null) throw 'Brake contact "${sensor.id}" has no motor joint';
          added.joint = sensor.joint;
        } else if (sensor.kind == "pressure_switch") {
          if (sensor.occurrence == null || sensor.windowLower == null || sensor.hysteresis == null)
            throw 'Assembly pressure switch "${sensor.id}" has no supply, setpoint or hysteresis';
          added.supply = sensor.occurrence;
          added.windowLower = sensor.windowLower;
          added.hysteresis = sensor.hysteresis;
        } else if (sensor.kind == "joint_switch" || sensor.kind == "at_speed") {
          var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
          var driven:Null<Joint> = null;
          for (candidate in definition.joints) {
            if (candidate.id == sensor.joint) edge = candidate;
          }
          for (joint in model.joints) {
            if (joint.id == sensor.joint) driven = joint;
          }
          if (edge == null || driven == null) throw 'Assembly sensor "${sensor.id}" has no simulated joint';
          final factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
          final initial = placement.joint(edge.id);
          final windowLower = requiredFloat(sensor.windowLower, 'Assembly sensor "${sensor.id}" has no lower window');
          added.joint = edge.id;
          added.windowLower = sensor.kind == "at_speed" ? windowLower : (windowLower - initial) * factor;
          added.windowUpper = sensor.windowUpper == null ? 0.0 : (sensor.windowUpper - initial) * factor;
          added.hysteresis = if (sensor.hysteresis
            == null) 0.0 else sensor.hysteresis * (if (sensor.kind == "at_speed") 1.0 else factor);
        } else if (sensor.kind == "presence" || sensor.kind == "robot_zone") {
          final sensorOccurrence = sensor.occurrence;
          final sensorConnector = sensor.connector;
          if (sensorOccurrence == null
            || sensorConnector == null) {
            throw 'Assembly presence sensor "${sensor.id}" has no connector or range';
          }
          final definitionId = AssemblySimulationLowering.occurrenceDefinition(definition, sensorOccurrence);
          final local = AssemblySimulationLowering.connector(definitions.get(definitionId), sensorConnector);
          var index = linkIndexOfPart.get(sensorOccurrence);
          var mounted:AssemblyFrame;
          if (index == null) {
            // Cell-fixed sensors can belong to the controller while their mounting geometry is
            // outside its moving tree (for example, a slot sensor on a shared infeed tray). Keep
            // that frame in the robot's fixed root, but never attach a sensor to a free or foreign
            // moving body: its pose would then be unrelated to the controller that reads it.
            var bodyId:Null<String> = null;
            var bodyJoint:Null<String> = null;
            for (body in AssemblyBodies.of(definition)) {
              if (body.occurrences.contains(sensorOccurrence)) {
                bodyId = body.id;
                bodyJoint = body.joint;
              }
            }
            if (bodyId == null) throw 'Assembly presence sensor "${sensor.id}" is mounted on no rigid body';
            if (free.exists(sensorOccurrence)
              || free.exists(bodyId)) {
              throw 'Assembly presence sensor "${sensor.id}" cannot be mounted on a free body';
            }
            if (bodyJoint != null) {
              if (ownedJoints != null && !selected.exists(bodyJoint))
                throw 'Assembly presence sensor "${sensor.id}" is mounted on a moving body owned by another controller';
              throw 'Assembly presence sensor "${sensor.id}" has no simulated link for its moving body';
            }
            final worldMount = AssemblyFrames.compose(placement.worldPose(sensorOccurrence), local);
            mounted = AssemblyFrames.compose(AssemblyFrames.inverse(rootFrame), worldMount);
            index = 0;
          } else {
            mounted = AssemblyFrames.compose(lowering.offsetOf(sensorOccurrence), local);
          }
          final frame = model.addFrame(Frame(sensor.id, links[index], "frame/" + sensor.id));
          frame.position = [mounted.x * scale, mounted.y * scale, mounted.z * scale];
          frame.rotation = [mounted.qx, mounted.qy, mounted.qz, mounted.qw];
          added.frame = frame;
          final zone = sensor.zoneBoxes;
          if (sensor.kind == "robot_zone") {
            if (zone == null) throw 'Assembly robot zone "${sensor.id}" has no boxes';
            added.zoneBoxes = [for (value in zone) value * scale];
          } else {
            added.maxRange = requiredFloat(sensor.range,
              'Assembly presence sensor "${sensor.id}" has no connector or range') * scale;
          }
        }
      }
    }
  }

  /** Switch coordinates use the same placed zero as the monitored robot joint. */
  public static function addSwitches(lowering:AssemblySimulationLowering):Void {
    final definition = lowering.definition;
    final definitions = lowering.definitions;
    final model = lowering.model;
    final placement = lowering.placement;
    final scale = lowering.scale;
    if (definition.switches != null) {
      for (contact in definition.switches) {
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == contact.joint) edge = candidate;
        }
        if (edge == null || edge.type
          != AssemblyJointType.Prismatic) {
          throw 'Assembly switch "${contact.id}" requires a prismatic monitored joint';
        }
        final occurrence = [for (item in definition.occurrences) if (item.id == contact.part) item][0];
        if (occurrence == null) throw 'Assembly switch "${contact.id}" has no physical part';
        final component = definitions.get(occurrence.definition);
        final mount = AssemblyFrames.compose(lowering.offsetOf(contact.part),
          AssemblySimulationLowering.connector(component, contact.connector));
        final frame = model.addFrame(Frame(contact.id + " switch mount", lowering.linkOf(contact.part)));
        frame.position = [mount.x * scale, mount.y * scale, mount.z * scale];
        frame.rotation = [mount.qx, mount.qy, mount.qz, mount.qw];
        final added = materia.robot.model.JointSwitch(contact.id,
          contact.joint,
          frame.id,
          contact.role,
          {
            side: contact.side,
            trip: (contact.trip - placement.joint(contact.joint)) * scale,
            hysteresis: contact.hysteresis * scale,
            repeatability: contact.repeatability * scale
          },
          {
            seed: contact.seed,
            driveJoint: contact.driveJoint,
            homeAfter: contact.homeAfter,
            limitOnceReferenced: contact.limitOnceReferenced == true
          });
        model.addSwitch(added);
        final sensor = Sensor(contact.id, "trip_switch", 0.0, contact.id);
        sensor.frame = frame;
        model.addSensor(sensor);
      }
    }
  }

  /** Preserve the physical flange and its owning include after fixed parts collapse into links. */
  public static function addFlangeFrames(lowering:AssemblySimulationLowering):Void {
    final definition = lowering.definition;
    final definitions = lowering.definitions;
    final model = lowering.model;
    final offsets = lowering.offsets;
    final scale = lowering.scale;
    final free = lowering.free;
    final ownedJoints = lowering.ownedJoints;
    for (occurrence in definition.occurrences) {
      if (free.exists(occurrence.id)) continue;
      // Controller-scoped robot models can contain fixed environment anchors,
      // but they must not publish frames for a flange in another controller's
      // excluded moving tree.
      if (ownedJoints != null && !offsets.exists(occurrence.id)) continue;
      final component = definitions.get(occurrence.definition);
      if (component == null) throw "Missing assembly component definition";
      final flangeConnector = component.robotFlangeConnector;
      if (flangeConnector == null) continue;
      final mount = AssemblyFrames.compose(lowering.offsetOf(occurrence.id),
        AssemblySimulationLowering.connector(component, flangeConnector));
      final frame = model.addFrame(Frame(occurrence.id + " robot flange", lowering.linkOf(occurrence.id)));
      frame.position = [mount.x * scale, mount.y * scale, mount.z * scale];
      frame.rotation = [mount.qx, mount.qy, mount.qz, mount.qw];
      frame.flangeIncludePath = occurrence.includePath ?? "";
    }
  }

  static function requiredFloat(value:Null<Float>, message:String):Float {
    if (value == null) throw message;
    return value;
  }
}
