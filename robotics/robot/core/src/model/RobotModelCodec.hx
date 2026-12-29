package materia.robot.model;

import materia.collision.CollisionGeometry;
import materia.assembly.BeltCalibration;
import materia.assembly.PositionStiffness;
import materia.hardware.HardwareAssumption.QuantityAssumption;
import materia.robot.model.ActuatorDrive;
import materia.robot.model.CollisionShape;
import materia.robot.model.CollisionShape.ContactSurface;
import materia.robot.model.RobotModelWire;
import materia.robot.model.Transmission;
import std.bytes.Bytes;
import std.wire.JsonWire;
import std.wire.MessagePack;
import std.wire.WireError;

/** Typed decode failures returned by `RobotModelCodec.tryDecode` and `tryDecodeBinary`. */
enum RobotModelCodecError {
  CorruptWire(error:WireError);
  UnsupportedVersion(found:Int, expected:Int);
  ValidationFailed(message:String);
}

/** Canonical, versioned `@:wire` codec (`JsonWire` + `MessagePack`) for an editable `RobotModel`. */
class RobotModelCodec {
  public static inline final VERSION:Int = RobotModel.CURRENT_VERSION;

  public static function formatError(error:RobotModelCodecError):String return switch error {
    case CorruptWire(wireError): 'Malformed RobotModel artifact: $wireError';
    case UnsupportedVersion(found, expected): 'Unsupported RobotModel schema version $found; expected $expected';
    case ValidationFailed(message): message;
  };

  public static function encode(model:RobotModel):Bytes
    return Bytes.ofString(JsonWire.encode(toWire(model)));

  public static function encodeBinary(model:RobotModel):Bytes
    return MessagePack.encode(toWire(model));

  public static function tryDecode(bytes:Bytes):Result<RobotModel, RobotModelCodecError> {
    if (bytes == null) return Err(ValidationFailed("RobotModel artifact is null"));
    final wire:RobotModelWire = switch JsonWire.decode<RobotModelWire>(bytes.toString()) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryFromWire(wire);
  }

  public static function tryDecodeBinary(bytes:Bytes):Result<RobotModel, RobotModelCodecError> {
    if (bytes == null) return Err(ValidationFailed("RobotModel artifact is null"));
    final wire:RobotModelWire = switch MessagePack.decode<RobotModelWire>(bytes) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryFromWire(wire);
  }

  public static function decode(bytes:Bytes):RobotModel return switch tryDecode(bytes) {
    case Ok(model): model;
    case Err(error): throw formatError(error);
  };

  public static function decodeBinary(bytes:Bytes):RobotModel return switch tryDecodeBinary(bytes) {
    case Ok(model): model;
    case Err(error): throw formatError(error);
  };

  public static function toWire(model:RobotModel):RobotModelWire {
    validate(model);
    return {
      schemaVersion: VERSION,
      name: model.name,
      collisionApproximation: collisionName(model.collisionApproximation),
      floatingBase: model.floatingBase,
      links: [for (link in model.links) {
        id: link.id,
        name: link.name,
        mass: link.mass,
        centerOfMass: link.centerOfMass,
        inertiaTensor: link.inertiaTensor,
        visualGeometry: link.visualGeometry,
        collisionGeometry: link.collisionGeometry,
        collisionShapes: [for (shape in link.collisionShapes) shapeToWire(shape)]
      }],
      joints: [for (joint in model.joints) jointToWire(joint)],
      actuators: [for (actuator in model.actuators) actuatorToWire(actuator)],
      couplings: [for (coupling in model.couplings) couplingToWire(coupling)],
      frames: [for (frame in model.frames) {
        id: frame.id,
        name: frame.name,
        link: frame.link.id,
        position: frame.position,
        rotation: frame.rotation,
        flangeIncludePath: frame.flangeIncludePath
      }],
      sensors: [for (sensor in model.sensors) sensorToWire(sensor)],
      contactPairs: [for (pair in model.contactPairs) {
        linkA: pair.linkA,
        shapeA: pair.shapeA,
        linkB: pair.linkB,
        shapeB: pair.shapeB,
        surface: pair.surface.toSpec()
      }],
      elasticNetworks: model.elasticNetworks.length == 0 ? null : [for (n in model.elasticNetworks) n.toSpec()],
      encoders: model.encoders.length == 0 ? null : [for (e in model.encoders) e.toSpec()],
      switches: model.switches.length == 0 ? null : [for (s in model.switches) s.toSpec()],
      brakes: model.brakes.length == 0 ? null : [for (b in model.brakes) b.toJointSpec()]
    };
  }

  static function tryFromWire(wire:RobotModelWire):Result<RobotModel, RobotModelCodecError> {
    if (wire.schemaVersion != VERSION) return Err(UnsupportedVersion(wire.schemaVersion, VERSION));
    try {
      return Ok(fromWire(wire));
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  static function fromWire(wire:RobotModelWire):RobotModel {
    requireText(wire.name, "name");
    final model = RobotModel(wire.name) {
      collisionApproximation = readCollision(wire.collisionApproximation),
      floatingBase = wire.floatingBase
    };

    final links = Map<String, Link>();
    for (rec in wire.links) {
      requireText(rec.id, "link id");
      requireText(rec.name, "link name");
      if (links.exists(rec.id)) throw 'Duplicate robot link ${rec.id}';
      final link = model.addLink(Link(rec.name, rec.id));
      link.mass = finite(rec.mass, "link mass");
      link.centerOfMass = copyVector(rec.centerOfMass, 3, "link centerOfMass");
      link.inertiaTensor = copyVector(rec.inertiaTensor, 9, "link inertiaTensor");
      link.visualGeometry = rec.visualGeometry;
      link.collisionGeometry = rec.collisionGeometry;
      for (shapeWire in rec.collisionShapes) {
        final shape = shapeFromWire(shapeWire);
        final error = shape.validate();
        if (error != null) throw 'Link ${rec.id}: $error';
        link.collisionShapes.push(shape);
      }
      links.set(rec.id, link);
    }

    final joints = Map<String, Bool>();
    for (rec in wire.joints) {
      requireText(rec.id, "joint id");
      requireText(rec.name, "joint name");
      if (joints.exists(rec.id)) throw 'Duplicate robot joint ${rec.id}';
      final parent = links.get(rec.parentLink);
      final child = links.get(rec.childLink);
      if (parent == null || child == null) throw 'Joint ${rec.id} references an unknown link';
      final joint = model.addJoint(Joint(rec.name, readJointType(rec.type), parent, child, rec.id));
      joint.limits = JointLimits.fromSpec(rec.limits);
      if (rec.mechanicalLimits != null) joint.mechanicalLimits = JointLimits.fromSpec(rec.mechanicalLimits);
      joint.parentFramePosition = copyVector(rec.parentFramePosition, 3, "joint parentFramePosition");
      joint.parentFrameRotation = copyVector(rec.parentFrameRotation, 4, "joint parentFrameRotation");
      joint.childFramePosition = copyVector(rec.childFramePosition, 3, "joint childFramePosition");
      joint.childFrameRotation = copyVector(rec.childFrameRotation, 4, "joint childFrameRotation");
      joint.axis = copyVector(rec.axis, 3, "joint axis");
      joint.includePath = validateIncludeScope(rec.includePath);
      joint.passive = rec.passive == true;
      final dyn = rec.dynamics;
      joint.armature = nonNegative(dyn.armature, "joint armature");
      joint.damping = nonNegative(dyn.damping, "joint damping");
      joint.frictionLoss = nonNegative(dyn.frictionLoss, "joint frictionLoss");
      joint.limitTimeConstant = nonNegative(dyn.limitTimeConstant, "joint limitTimeConstant");
      joint.limitDampingRatio = nonNegative(dyn.limitDampingRatio, "joint limitDampingRatio");
      joint.limitImpedance = copyVector(dyn.limitImpedance, 5, "joint limitImpedance");
      if (dyn.biasForce != null) joint.biasForce = finite(dyn.biasForce, "joint biasForce");
      joints.set(rec.id, true);
    }

    for (rec in wire.couplings) {
      final coupling = JointCoupling(rec.id,
        rec.leader,
        rec.follower,
        finite(rec.ratio, "coupling ratio"),
        finite(rec.offset, "coupling offset"));
      coupling.efficiency = finite(rec.efficiency, "coupling efficiency");
      if (rec.stiffness != null) coupling.stiffness = nonNegative(rec.stiffness, "coupling stiffness");
      if (rec.dampingRatio != null) coupling.dampingRatio = nonNegative(rec.dampingRatio, "coupling damping ratio");
      if (rec.backlash != null) coupling.backlash = nonNegative(rec.backlash, "coupling backlash");
      if (rec.drag != null) coupling.drag = nonNegative(rec.drag, "coupling drag");
      if (rec.stiffnessLaw != null) coupling.setStiffnessLaw(PositionStiffness(rec.stiffnessLaw), model.joints);
      if (rec.calibration != null) {
        BeltCalibration.BeltCalibrations.validate(rec.calibration);
        coupling.calibration = rec.calibration;
      }
      if (rec.assumed != null) coupling.assumed = [for (label in rec.assumed) requireText(label, "assumed input")];
      if (rec.assumptions != null) coupling.assumptions = normalizeAssumptions(rec.assumptions);
      model.addCoupling(coupling);
    }

    if (wire.elasticNetworks != null) {
      for (spec in wire.elasticNetworks) {
        final network = ElasticNetwork.fromSpec(spec);
        model.elasticNetworks.push(network);
      }
    }

    for (rec in wire.actuators) model.addActuator(actuatorFromWire(rec));
    if (wire.encoders != null) {
      for (spec in wire.encoders) model.addEncoder(Encoder.fromSpec(spec));
    }
    if (wire.brakes != null) {
      for (spec in wire.brakes) model.brakes.push(Brake.fromJointSpec(spec));
    }

    final frames = Map<String, Frame>();
    for (rec in wire.frames) {
      requireText(rec.id, "frame id");
      if (frames.exists(rec.id)) throw 'Duplicate robot frame ${rec.id}';
      final link = links.get(rec.link);
      if (link == null) throw 'Frame ${rec.id} references an unknown link';
      final frame = model.addFrame(Frame(requireText(rec.name, "frame name"), link, rec.id));
      frame.position = copyVector(rec.position, 3, "frame position");
      frame.rotation = copyVector(rec.rotation, 4, "frame rotation");
      frame.flangeIncludePath = validateIncludeScope(rec.flangeIncludePath);
      frames.set(rec.id, frame);
    }

    if (wire.switches != null) {
      for (spec in wire.switches) model.addSwitch(JointSwitch.fromSpec(spec));
    }

    for (rec in wire.sensors) {
      final sensor = model.addSensor(Sensor(rec.name, rec.kind, finite(rec.updateRate, "sensor updateRate"), rec.id));
      if (rec.frame != null) {
        final frame = frames.get(rec.frame);
        if (frame == null) throw 'Sensor ${rec.id} references an unknown frame';
        sensor.frame = frame;
      }
      sensor.rayCount = rec.rayCount;
      sensor.maxRange = finite(rec.maxRange, "sensor maxRange");
      sensor.startAngleRadians = finite(rec.startAngleRadians, "sensor startAngleRadians");
      sensor.fieldOfViewRadians = finite(rec.fieldOfViewRadians, "sensor fieldOfViewRadians");
      sensor.noiseStddev = finite(rec.noiseStddev, "sensor noiseStddev");
      sensor.noiseSeed = rec.noiseSeed;
      sensor.joint = rec.joint;
      sensor.supply = rec.supply;
      sensor.windowLower = rec.windowLower == null ? 0.0 : finite(rec.windowLower, "sensor windowLower");
      sensor.windowUpper = rec.windowUpper == null ? 0.0 : finite(rec.windowUpper, "sensor windowUpper");
      sensor.hysteresis = rec.hysteresis == null ? 0.0 : finite(rec.hysteresis, "sensor hysteresis");
      sensor.role = rec.role;
      if (rec.zoneBoxes != null) sensor.zoneBoxes = rec.zoneBoxes.copy();
      final cam = rec.camera;
      if (cam != null) {
        sensor.camera = Sensor.CameraIntrinsics(cam.width, cam.height, cam.fx, cam.fy, cam.cx,
          cam.cy);
      }
    }

    for (rec in wire.contactPairs) {
      final surface = ContactSurface.fromSpec(rec.surface);
      final error = surface.validate();
      if (error != null) throw error;
      model.contactPairs.push(ContactPair(rec.linkA, rec.shapeA, rec.linkB, rec.shapeB, surface));
    }

    validate(model);
    return model;
  }

  public static function validate(model:RobotModel):Void {
    if (model == null) throw "RobotModel is required";
    requireText(model.name, "name");
    collisionName(model.collisionApproximation);
    final links = Map<String, Bool>();
    final linkShapes = Map<String, Int>();
    for (link in model.links) {
      requireText(link.id, "link id");
      requireText(link.name, "link name");
      if (links.exists(link.id)) throw 'Duplicate robot link ${link.id}';
      links.set(link.id, true);
      vector(link.centerOfMass, 3, "link centerOfMass");
      vector(link.inertiaTensor, 9, "link inertiaTensor");
      finite(link.mass, "link mass");
      if (link.collisionShapes == null) throw 'Link ${link.id} has no collision shape list';
      for (shape in link.collisionShapes) {
        final error = shape == null ? "collision shape is null" : shape.validate();
        if (error != null) throw 'Link ${link.id}: $error';
      }
      linkShapes.set(link.id, link.collisionShapes.length);
    }
    final frames = Map<String, Bool>();
    for (frame in model.frames) {
      requireText(frame.id, "frame id");
      if (!links.exists(frame.link.id)) throw 'Frame ${frame.id} references an unknown link';
      if (frames.exists(frame.id)) throw 'Duplicate robot frame ${frame.id}';
      frames.set(frame.id, true);
      requireText(frame.name, "frame name");
      vector(frame.position, 3, "frame position");
      vector(frame.rotation, 4, "frame rotation");
      validateIncludeScope(frame.flangeIncludePath);
    }
    for (pair in model.contactPairs) {
      if (pair == null) throw "Robot contact pair is null";
      if (!linkShapes.exists(pair.linkA) || !linkShapes.exists(pair.linkB) || pair.linkA == pair.linkB
        || pair.shapeA < 0 || pair.shapeA >= linkShapes.get(pair.linkA)
        || pair.shapeB < 0 || pair.shapeB >= linkShapes.get(pair.linkB)) {
        throw 'Contact pair ${pair.linkA}/${pair.shapeA} - ${pair.linkB}/${pair.shapeB} references no shape on two links';
      }
      final error = pair.surface == null ? "contact pair surface is null" : pair.surface.validate();
      if (error != null) throw error;
    }
    final joints = Map<String, Bool>();
    for (joint in model.joints) {
      requireText(joint.id, "joint id");
      requireText(joint.name, "joint name");
      if (joints.exists(joint.id)) throw 'Duplicate robot joint ${joint.id}';
      if (!links.exists(joint.parent.id) || !links.exists(joint.child.id))
        throw 'Joint ${joint.id} references an unknown link';
      if (joint.passive && (joint.type == JointType.Fixed || joint.type == JointType.Floating))
        throw 'Passive joint ${joint.id} needs a movable single-axis joint';
      validateIncludeScope(joint.includePath);
      joints.set(joint.id, true);
      vector(joint.parentFramePosition, 3, "joint parentFramePosition");
      vector(joint.parentFrameRotation, 4, "joint parentFrameRotation");
      vector(joint.childFramePosition, 3, "joint childFramePosition");
      vector(joint.childFrameRotation, 4, "joint childFrameRotation");
      vector(joint.axis, 3, "joint axis");
      nonNegative(joint.armature, "joint armature");
      nonNegative(joint.damping, "joint damping");
      nonNegative(joint.frictionLoss, "joint frictionLoss");
      finite(joint.biasForce, "joint biasForce");
      nonNegative(joint.limitTimeConstant, "joint limitTimeConstant");
      nonNegative(joint.limitDampingRatio, "joint limitDampingRatio");
      vector(joint.limitImpedance, 5, "joint limitImpedance");
      final mechanical = joint.mechanicalLimits;
      if (mechanical != null) {
        final error = mechanical.validate();
        if (error != null) throw 'joint mechanical limits: $error';
      }
      finite(joint.limits.lower, "joint limits.lower");
      finite(joint.limits.upper, "joint limits.upper");
      if (joint.limits.velocity != null) finite(joint.limits.velocity, "joint limits.velocity");
      if (joint.limits.effort != null) finite(joint.limits.effort, "joint limits.effort");
      if (joint.limits.maxAcceleration != null) {
        nonNegative(joint.limits.maxAcceleration,
          "joint limits.maxAcceleration");
      }
      nonNegative(joint.limits.rackingTolerance, "joint limits.rackingTolerance");
      nonNegative(joint.limits.overtravel, "joint limits.overtravel");
      jointTypeName(joint.type);
    }
    final actuators = Map<String, Bool>();
    for (actuator in model.actuators) {
      validateActuator(actuator, joints);
      switch actuator.transmission {
        case SimpleTransmission(jointId, _, _):
          for (joint in model.joints) {
            if (joint.id == jointId && joint.passive)
              throw 'Actuator ${actuator.id} cannot drive passive joint $jointId';
          }
      }
      if (actuators.exists(actuator.id)) throw 'Duplicate robot actuator ${actuator.id}';
      actuators.set(actuator.id, true);
    }
    final encoderIds = Map<String, Bool>();
    for (encoder in model.encoders) {
      if (encoder == null) throw "Robot encoder is null";
      requireText(encoder.id, "encoder ID");
      if (encoderIds.exists(encoder.id)) throw 'Duplicate robot encoder ${encoder.id}';
      encoderIds.set(encoder.id, true);
      if (!joints.exists(encoder.joint)) throw 'Encoder ${encoder.id} references unknown joint ${encoder.joint}';
      finite(encoder.countsPerUnit, "encoder countsPerUnit");
    }
    for (actuator in model.actuators) {
      if (actuator.encoder != "" && !encoderIds.exists(actuator.encoder))
        throw 'Actuator ${actuator.id} references unknown encoder ${actuator.encoder}';
    }
    final couplingIds = Map<String, Bool>();
    final pairs = Map<String, Bool>();
    for (coupling in model.couplings) {
      if (coupling == null) throw "Robot joint coupling is null";
      if (couplingIds.exists(coupling.id)) throw 'Duplicate robot coupling ${coupling.id}';
      if (!joints.exists(coupling.leader) || !joints.exists(coupling.follower))
        throw 'Coupling ${coupling.id} references an unknown joint';
      final pair = coupling.follower + "\n" + coupling.leader;
      if (pairs.exists(pair)) throw 'Joint ${coupling.follower} is coupled to ${coupling.leader} more than once';
      if (!(coupling.efficiency > 0 && coupling.efficiency <= 1))
        throw 'Coupling ${coupling.id} has an invalid efficiency';
      couplingIds.set(coupling.id, true);
      pairs.set(pair, true);
    }
    final networkIds:Array<String> = [];
    final networkOwners:Array<String> = [];
    for (network in model.elasticNetworks) {
      network.validate(model.joints, model.couplings);
      if (networkIds.contains(network.id)) throw "Duplicate elastic network";
      networkIds.push(network.id);
      for (owner in network.couplings) {
        if (networkOwners.contains(owner)) throw "A motion coupling belongs to several elastic networks";
        networkOwners.push(owner);
      }
    }
    final cycle = JointCoupling.cycleThrough(model.couplings);
    if (cycle != null) throw 'Joint $cycle depends on itself through its couplings';
    final switchIds = Map<String, Bool>();
    for (contact in model.switches) {
      if (contact == null) throw "Robot switch is null";
      if (switchIds.exists(contact.id)) throw 'Duplicate robot switch ${contact.id}';
      switchIds.set(contact.id, true);
      if (!joints.exists(contact.joint) || !frames.exists(contact.frameId)
        || (contact.driveJoint != null && !joints.exists(contact.driveJoint))) {
        throw 'Switch ${contact.id} references an unknown joint or frame';
      }
    }
    final sensors = Map<String, Bool>();
    for (sensor in model.sensors) {
      requireText(sensor.id, "sensor id");
      if (sensors.exists(sensor.id)) throw 'Duplicate robot sensor ${sensor.id}';
      sensors.set(sensor.id, true);
      requireText(sensor.name, "sensor name");
      requireText(sensor.kind, "sensor kind");
      if (sensor.frame != null && !frames.exists(sensor.frame.id))
        throw 'Sensor ${sensor.id} references an unknown frame';
      finite(sensor.updateRate, "sensor updateRate");
      finite(sensor.maxRange, "sensor maxRange");
      finite(sensor.startAngleRadians, "sensor startAngleRadians");
      finite(sensor.fieldOfViewRadians, "sensor fieldOfViewRadians");
      finite(sensor.noiseStddev, "sensor noiseStddev");
      if (sensor.kind == "joint_switch" || sensor.kind == "at_speed" || sensor.kind == "brake_released") {
        final sensorJoint = sensor.joint;
        if (sensorJoint == null) throw 'sensor ${sensor.id} joint is required';
        requireText(sensorJoint, 'sensor ${sensor.id} joint');
        if (!joints.exists(sensorJoint)) throw 'Sensor ${sensor.id} references unknown joint $sensorJoint';
        finite(sensor.windowLower, "sensor windowLower");
        finite(sensor.windowUpper, "sensor windowUpper");
        finite(sensor.hysteresis, "sensor hysteresis");
        if (sensor.kind == "joint_switch" && (sensor.windowLower > sensor.windowUpper || sensor.hysteresis < 0.0))
          throw 'Sensor ${sensor.id} has an invalid switch window';
        if (sensor.kind == "at_speed" && (sensor.windowLower <= 0.0 || sensor.windowLower >= 1.0
          || sensor.hysteresis >= 1.0)) {
          throw 'Sensor ${sensor.id} needs a positive at-speed threshold';
        }
      }
      if ((sensor.kind == "pressure_input") != (sensor.supply != null))
        throw 'Sensor ${sensor.id} names a supply exactly when it is a pressure input';
      if (sensor.kind == "presence" && sensor.maxRange <= 0.0)
        throw 'Sensor ${sensor.id} needs a positive presence range';
      if ((sensor.kind == "zone_input") != (sensor.zoneBoxes != null)
        || (sensor.zoneBoxes != null && !Sensor.validZoneBoxes(sensor.zoneBoxes))) {
        throw 'Sensor ${sensor.id} needs zone boxes exactly when it is a zone input';
      }
      if (sensor.camera != null && sensor.kind != "camera")
        throw 'Sensor ${sensor.id} carries camera intrinsics but is no camera';
    }
    validateBrakes(model);
  }

  static function validateBrakes(model:RobotModel):Void {
    final ids = Map<String, Bool>();
    final joints = Map<String, Bool>();
    final outputs = Map<String, Bool>();
    final contacts = Map<String, Bool>();
    for (brake in model.brakes) {
      if (brake == null) throw "Robot brake is null";
      if (ids.exists(brake.id) || joints.exists(brake.joint) || outputs.exists(brake.releaseChannel)
        || contacts.exists(brake.releasedSensor)) {
        throw 'Brake ${brake.id} has duplicate identity, joint, output or contact ownership';
      }
      ids.set(brake.id, true);
      joints.set(brake.joint, true);
      outputs.set(brake.releaseChannel, true);
      contacts.set(brake.releasedSensor, true);
      var found = false;
      for (joint in model.joints) {
        if (joint.id == brake.joint) found = true;
      }
      if (!found) throw 'Brake ${brake.id} references unknown joint ${brake.joint}';
      var contact = false;
      for (sensor in model.sensors) {
        if (sensor.id == brake.releasedSensor && sensor.kind == "brake_released"
          && sensor.joint == brake.joint) {
          contact = true;
        }
      }
      if (!contact) throw 'Brake ${brake.id} needs a released-contact sensor on its joint';
    }
  }

  static function validateActuator(value:Actuator, joints:Map<String, Bool>):Void {
    if (value == null) throw "Robot actuator is null";
    nonNegative(value.servoStiffness, "actuator servoStiffness");
    nonNegative(value.servoDamping, "actuator servoDamping");
    nonNegative(value.servoBandwidthHz, "actuator servoBandwidthHz");
    nonNegative(value.servoDampingRatio, "actuator servoDampingRatio");
    if (value.servoBandwidthHz != 0.0 || value.servoDampingRatio != 0.0) {
      if (value.drive == null || value.drive.servo() == null || value.processVelocity != null
        || !(value.servoBandwidthHz > 0.0) || !(value.servoDampingRatio > 0.0)
        || value.servoStiffness != 0.0 || value.servoDamping != 0.0) {
        throw "Servo bandwidth tuning needs both positive parameters and cannot also author gains";
      }
    }
    nonNegative(value.transmissionStiffness, "actuator transmissionStiffness");
    if (value.servoEncoderPlacement != "motor" && value.servoEncoderPlacement != "output")
      throw "Servo encoder placement must be motor or output";
    if (!(value.efficiency > 0.0 && value.efficiency <= 1.0)) throw "Actuator efficiency must be in (0, 1]";
    nonNegative(value.fullStepsPerRevolution, "actuator fullStepsPerRevolution");
    if (value.fullStepsPerRevolution > 0 && (value.microsteps == null || value.maxStepRate == null))
      throw 'Stepper actuator "${value.id}" requires microsteps and a driver step-rate ceiling';
    if (value.microsteps != null && (value.microsteps < 1 || value.microsteps > 1024))
      throw "Actuator microsteps must be an integer from 1 to 1024";
    if (value.maxStepRate != null && (!(value.maxStepRate > 0) || !Math.isFinite(value.maxStepRate)))
      throw "Actuator maxStepRate must be finite and positive";
    final drive = value.drive;
    if (drive != null && drive.stepper() == null && drive.servo() == null && drive.cylinder() == null)
      throw 'Actuator ${value.id} has an unsupported drive';
    requireText(value.id, "actuator ID");
    if (value.maxEffort != null) nonNegative(value.maxEffort, "actuator maxEffort");
    if (value.maxRate != null) nonNegative(value.maxRate, "actuator maxRate");
    if (value.transmission == null) throw "Actuator transmission is required";
    switch value.transmission {
      case SimpleTransmission(jointId, ratio, offset):
        if (!joints.exists(jointId)) throw 'Actuator ${value.id} references unknown joint $jointId';
        finite(ratio, "transmission ratio");
        finite(offset, "transmission offset");
        if (ratio == 0.0) throw "Transmission ratio must be nonzero";
    }
  }

  static function shapeToWire(shape:CollisionShape):CollisionShapeWire {
    final geometry:CollisionGeometryWire = switch shape.geometry {
      case Box(x, y, z): Box(x, y, z);
      case Sphere(radius): Sphere(radius);
      case Capsule(radius, half): Capsule(radius, half);
      case Cylinder(radius, half): Cylinder(radius, half);
      case Convex(points): Convex(points);
      case _: throw "Scene geometry is not accepted on a link";
    };
    return {
      geometry: geometry,
      name: shape.name,
      inflation: shape.inflation,
      position: shape.position,
      rotation: shape.rotation,
      surface: shape.surface?.toSpec(),
      contact: shape.contact
    };
  }

  static function shapeFromWire(wire:CollisionShapeWire):CollisionShape {
    final geometry:CollisionGeometry = switch wire.geometry {
      case Box(x, y, z): Box(x, y, z);
      case Sphere(radius): Sphere(radius);
      case Capsule(radius, half): Capsule(radius, half);
      case Cylinder(radius, half): Cylinder(radius, half);
      case Convex(points): Convex(points.copy());
    };
    final shape = CollisionShape(geometry,
      copyVector(wire.position, 3, "shape position"),
      copyVector(wire.rotation, 4, "shape rotation")) {
        inflation = finite(wire.inflation, "shape inflation"),
        name = wire.name
      };
    if (wire.surface != null) shape.surface = ContactSurface.fromSpec(wire.surface);
    shape.contact = wire.contact;
    return shape;
  }

  static function jointToWire(joint:Joint):JointWire {
    final dynamics:JointDynamicsWire = {
      armature: joint.armature,
      damping: joint.damping,
      frictionLoss: joint.frictionLoss,
      limitTimeConstant: joint.limitTimeConstant,
      limitDampingRatio: joint.limitDampingRatio,
      limitImpedance: joint.limitImpedance,
      biasForce: joint.biasForce == 0.0 ? null : joint.biasForce
    };
    return {
      id: joint.id,
      name: joint.name,
      type: jointTypeName(joint.type),
      parentLink: joint.parent.id,
      childLink: joint.child.id,
      includePath: joint.includePath,
      limits: joint.limits.toSpec(),
      mechanicalLimits: joint.mechanicalLimits?.toSpec(),
      parentFramePosition: joint.parentFramePosition,
      parentFrameRotation: joint.parentFrameRotation,
      childFramePosition: joint.childFramePosition,
      childFrameRotation: joint.childFrameRotation,
      axis: joint.axis,
      dynamics: dynamics,
      passive: joint.passive ? true : null
    };
  }

  static function actuatorToWire(value:Actuator):ActuatorWire {
    final transmission:TransmissionWire = switch value.transmission {
      case SimpleTransmission(jointId, ratio, offset): Simple(jointId, ratio, offset);
    };
    final hasBandwidth = value.servoBandwidthHz != 0.0 || value.servoDampingRatio != 0.0;
    return {
      id: value.id,
      maxEffort: value.maxEffort,
      maxRate: value.maxRate,
      servoStiffness: value.servoStiffness,
      servoDamping: value.servoDamping,
      transmission: transmission,
      positionLoopRate: value.positionLoopRate > 0 ? value.positionLoopRate : null,
      servoBandwidthHz: hasBandwidth ? value.servoBandwidthHz : null,
      servoDampingRatio: hasBandwidth ? value.servoDampingRatio : null,
      transmissionStiffness: value.transmissionStiffness > 0 ? value.transmissionStiffness : null,
      servoEncoderPlacement: value.servoEncoderPlacement == "motor" ? null : value.servoEncoderPlacement,
      speedLimiter: value.speedLimiter == "" ? null : value.speedLimiter,
      encoder: value.encoder == "" ? null : value.encoder,
      assumptions: value.assumptions.length == 0 ? null : value.assumptions,
      assumed: value.assumed.length == 0 ? null : value.assumed,
      microsteps: value.microsteps,
      maxStepRate: value.maxStepRate,
      efficiency: value.efficiency == 1.0 ? null : value.efficiency,
      processVelocity: value.processVelocity?.toSpec(),
      drive: value.drive?.toSpec()
    };
  }

  static function actuatorFromWire(rec:ActuatorWire):Actuator {
    final transmission:Transmission = switch rec.transmission {
      case Simple(jointId, ratio, offset): SimpleTransmission(jointId, ratio, offset);
    };
    final actuator = Actuator(rec.id, rec.maxEffort, rec.maxRate, transmission) {
      positionLoopRate = rec.positionLoopRate == null
        ? 0.0
        : nonNegative(rec.positionLoopRate, "actuator positionLoopRate"),
      speedLimiter = rec.speedLimiter == null ? "" : requireText(rec.speedLimiter, "actuator speedLimiter"),
      servoStiffness = nonNegative(rec.servoStiffness, "actuator servoStiffness"),
      servoDamping = nonNegative(rec.servoDamping, "actuator servoDamping"),
      servoBandwidthHz = rec.servoBandwidthHz == null
        ? 0.0
        : nonNegative(rec.servoBandwidthHz, "actuator servoBandwidthHz"),
      servoDampingRatio = rec.servoDampingRatio == null
        ? 0.0
        : nonNegative(rec.servoDampingRatio, "actuator servoDampingRatio")
    };
    if (rec.servoEncoderPlacement != null) actuator.servoEncoderPlacement = rec.servoEncoderPlacement;
    actuator.transmissionStiffness = rec.transmissionStiffness == null
      ? 0.0
      : nonNegative(rec.transmissionStiffness, "actuator transmissionStiffness");
    if (rec.drive != null) actuator.drive = ActuatorDrive.fromSpec(rec.drive);
    if (rec.processVelocity != null) actuator.processVelocity = ProcessVelocityDrive.fromSpec(rec.processVelocity);
    actuator.encoder = rec.encoder ?? "";
    actuator.efficiency = rec.efficiency == null ? 1.0 : finite(rec.efficiency, "actuator efficiency");
    actuator.microsteps = rec.microsteps;
    actuator.maxStepRate = rec.maxStepRate;
    if (rec.assumed != null) actuator.assumed = [for (label in rec.assumed) requireText(label, "assumed input")];
    if (rec.assumptions != null) actuator.assumptions = normalizeAssumptions(rec.assumptions);
    return actuator;
  }

  static function couplingToWire(coupling:JointCoupling):CouplingWire return {
    id: coupling.id,
    leader: coupling.leader,
    follower: coupling.follower,
    ratio: coupling.ratio,
    offset: coupling.offset,
    efficiency: coupling.efficiency,
    calibration: coupling.calibration,
    stiffnessLaw: coupling.stiffnessLaw?.springs,
    stiffness: coupling.stiffness == 0.0 ? null : nonNegative(coupling.stiffness, "coupling stiffness"),
    dampingRatio: coupling.dampingRatio == 0.0 ? null : nonNegative(coupling.dampingRatio, "coupling damping ratio"),
    backlash: coupling.backlash == 0.0 ? null : nonNegative(coupling.backlash, "coupling backlash"),
    drag: coupling.drag == 0.0 ? null : nonNegative(coupling.drag, "coupling drag"),
    assumptions: coupling.assumptions.length == 0 ? null : coupling.assumptions,
    assumed: coupling.assumed.length == 0 ? null : coupling.assumed
  };

  static function sensorToWire(sensor:Sensor):SensorWire {
    final hasWindow = sensor.kind == "joint_switch" || sensor.kind == "at_speed" || sensor.kind == "brake_released";
    final isPressure = sensor.kind == "pressure_input";
    final camera = sensor.camera;
    return {
      id: sensor.id,
      name: sensor.name,
      kind: sensor.kind,
      updateRate: sensor.updateRate,
      frame: sensor.frame?.id,
      rayCount: sensor.rayCount,
      maxRange: sensor.maxRange,
      startAngleRadians: sensor.startAngleRadians,
      fieldOfViewRadians: sensor.fieldOfViewRadians,
      noiseStddev: sensor.noiseStddev,
      noiseSeed: sensor.noiseSeed,
      joint: hasWindow ? sensor.joint : null,
      supply: isPressure ? sensor.supply : null,
      windowLower: hasWindow || isPressure ? sensor.windowLower : null,
      windowUpper: hasWindow ? sensor.windowUpper : null,
      hysteresis: sensor.kind == "joint_switch" || isPressure ? sensor.hysteresis : null,
      zoneBoxes: sensor.zoneBoxes,
      role: sensor.role,
      camera: camera == null
        ? null
        : {width: camera.width, height: camera.height, fx: camera.fx, fy: camera.fy, cx: camera.cx, cy: camera.cy}
    };
  }

  static function normalizeAssumptions(rows:Array<QuantityAssumption>):Array<QuantityAssumption> {
    final result:Array<QuantityAssumption> = [];
    for (row in rows) {
      if (row.quantity == null || row.quantity.trim() == "" || row.label == null || row.label.trim() == "")
        throw "Engineering assumptions need a quantity and a label";
      EngineeringAssumptions.add(result, row.quantity, row.label);
    }
    return result;
  }

  static function collisionName(value:CollisionApproximation):String return switch value {
    case CollisionApproximation.None: "none";
    case CollisionApproximation.BoundsBox: "bounds-box";
    case _: throw "Unsupported RobotModel collision approximation";
  };

  static function readCollision(value:String):CollisionApproximation return switch value {
    case "none": CollisionApproximation.None;
    case "bounds-box": CollisionApproximation.BoundsBox;
    case _: throw 'Unsupported RobotModel collision approximation $value';
  };

  static function jointTypeName(value:JointType):String return switch value {
    case JointType.Fixed: "fixed";
    case JointType.Revolute: "revolute";
    case JointType.Continuous: "continuous";
    case JointType.Prismatic: "prismatic";
    case JointType.Floating: "floating";
    case _: throw "Unsupported RobotModel joint type";
  };

  static function readJointType(value:String):JointType return switch value {
    case "fixed": JointType.Fixed;
    case "revolute": JointType.Revolute;
    case "continuous": JointType.Continuous;
    case "prismatic": JointType.Prismatic;
    case "floating": JointType.Floating;
    case _: throw 'Unsupported RobotModel joint type $value';
  };

  static function validateIncludeScope(scope:Null<String>):Null<String> {
    if (scope == null || scope == "") return scope;
    for (segment in scope.split("/")) {
      if (segment == "" || segment == "." || segment == "..")
        throw 'Invalid include scope "$scope"';
    }
    return scope;
  }

  static function copyVector(values:Array<Float>, length:Int, name:String):Array<Float> {
    vector(values, length, name);
    return values.copy();
  }

  static function vector(values:Array<Float>, length:Int, name:String):Void {
    if (values == null || values.length != length) throw 'RobotModel $name must contain $length values';
    for (value in values) finite(value, name);
  }

  static function nonNegative(value:Float, name:String):Float {
    if (!Math.isFinite(value) || value < 0.0) throw 'RobotModel field $name must be finite and non-negative';
    return value;
  }

  static function finite(value:Float, name:String):Float {
    if (!Math.isFinite(value)) throw 'RobotModel field $name must be finite';
    return value;
  }

  static function requireText(value:String, name:String):String {
    if (value == null || value.trim() == "") throw 'RobotModel field $name must not be empty';
    return value;
  }
}
