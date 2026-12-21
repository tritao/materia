package robotkit.model;

import collisionkit.CollisionGeometry;
import materia.assembly.PositionStiffness;
import robotkit.model.ActuatorDrive;
import robotkit.model.ActuatorDrive.HydraulicDrive;
import robotkit.model.ActuatorDrive.PneumaticDrive;
import robotkit.model.ActuatorDrive.ServoDrive;
import robotkit.model.ActuatorDrive.StepperDrive;
import robotkit.model.CollisionShape;
import robotkit.model.CollisionShape.ContactSurface;
import robotkit.model.ProcessVelocityDrive;
import robotkit.model.Transmission;
import std.bytes.Bytes;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Canonical, versioned JSON artifact for an editable RobotModel. */
class RobotModelCodec {
  public static inline final VERSION:Int = RobotModel.CURRENT_VERSION;

  public static function encode(model:RobotModel):Bytes {
    if (model == null) throw "RobotModel is required";
    requireText(model.name, "name");
    collisionName(model.collisionApproximation);
    var links = new Map<String, Bool>();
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
        var error = shape == null ? "collision shape is null" : shape.validate();
        if (error != null) throw 'Link ${link.id}: $error';
      }
    }
    var frames = new Map<String, Bool>();
    for (frame in model.frames) {
      requireText(frame.id, "frame id");
      if (!links.exists(frame.link.id)) throw 'Frame ${frame.id} references an unknown link';
      if (frames.exists(frame.id)) throw 'Duplicate robot frame ${frame.id}';
      frames.set(frame.id, true);
      requireText(frame.name, "frame name");
      vector(frame.position, 3, "frame position");
      vector(frame.rotation, 4, "frame rotation");
    }
    var linkShapes = new Map<String, Int>();
    for (link in model.links) linkShapes.set(link.id, link.collisionShapes.length);
    for (pair in model.contactPairs) {
      if (pair == null) throw "Robot contact pair is null";
      if (!linkShapes.exists(pair.linkA) || !linkShapes.exists(pair.linkB) || pair.linkA == pair.linkB || pair.shapeA
        < 0 || pair.shapeA >= linkShapes.get(pair.linkA) || pair.shapeB < 0
        || pair.shapeB >= linkShapes.get(pair.linkB))
        throw 'Contact pair ${pair.linkA}/${pair.shapeA} - ${pair.linkB}/${pair.shapeB} references no shape on two links';
      var error = pair.surface == null ? "contact pair surface is null" : pair.surface.validate();
      if (error != null) throw error;
    }
    var joints = new Map<String, Bool>();
    for (joint in model.joints) {
      requireText(joint.id, "joint id");
      requireText(joint.name, "joint name");
      if (joints.exists(joint.id)) throw 'Duplicate robot joint ${joint.id}';
      if (!links.exists(joint.parent.id)
        || !links.exists(joint.child.id)) throw 'Joint ${joint.id} references an unknown link';
      if (joint.passive && (joint.type == JointType.Fixed
        || joint.type == JointType.Floating)) throw 'Passive joint ${joint.id} needs a movable single-axis joint';
      joints.set(joint.id, true);
      vector(joint.parentFramePosition, 3, "joint parentFramePosition");
      vector(joint.parentFrameRotation, 4, "joint parentFrameRotation");
      vector(joint.childFramePosition, 3, "joint childFramePosition");
      vector(joint.childFrameRotation, 4, "joint childFrameRotation");
      vector(joint.axis, 3, "joint axis");
      nonNegative(joint.armature, "joint armature");
      nonNegative(joint.damping, "joint damping");
      nonNegative(joint.frictionLoss, "joint frictionLoss");
      if (!Math.isFinite(joint.biasForce)) throw "joint biasForce must be finite";
      nonNegative(joint.limitTimeConstant, "joint limitTimeConstant");
      nonNegative(joint.limitDampingRatio, "joint limitDampingRatio");
      vector(joint.limitImpedance, 5, "joint limitImpedance");
      var mechanical = joint.mechanicalLimits;
      if (mechanical != null) {
        var error = mechanical.validate();
        if (error != null) throw 'joint mechanical limits: $error';
      }
      finite(joint.limits.lower, "joint limits.lower");
      finite(joint.limits.upper, "joint limits.upper");
      if (joint.limits.velocity != null) finite(joint.limits.velocity, "joint limits.velocity");
      if (joint.limits.effort != null) finite(joint.limits.effort, "joint limits.effort");
      if (joint.limits.maxAcceleration != null) finite(joint.limits.maxAcceleration, "joint limits.maxAcceleration");
      if (joint.limits.maxAcceleration != null
        && joint.limits.maxAcceleration < 0.0) throw "joint limits.maxAcceleration must be non-negative";
      nonNegative(joint.limits.rackingTolerance, "joint limits.rackingTolerance");
      finite(joint.limits.overtravel, "joint limits.overtravel");
      if (joint.limits.overtravel < 0.0) throw "joint limits.overtravel must be non-negative";
      jointTypeName(joint.type);
    }
    var actuators = new Map<String, Bool>();
    for (actuator in model.actuators) {
      validateActuator(actuator, joints);
      switch actuator.transmission {
        case SimpleTransmission(jointId, _, _):
          for (joint in model.joints) if (joint.id == jointId
            && joint.passive) throw 'Actuator ${actuator.id} cannot drive passive joint $jointId';
        case _:
      }
      if (actuators.exists(actuator.id)) throw 'Duplicate robot actuator ${actuator.id}';
      actuators.set(actuator.id, true);
    }
    var encoderIds = new Map<String, Bool>();
    for (encoder in model.encoders) {
      if (encoder == null) throw "Robot encoder is null";
      requireText(encoder.id, "encoder ID");
      if (encoderIds.exists(encoder.id)) throw 'Duplicate robot encoder ${encoder.id}';
      encoderIds.set(encoder.id, true);
      if (!joints.exists(encoder.joint)) throw 'Encoder ${encoder.id} references unknown joint ${encoder.joint}';
      finite(encoder.countsPerUnit, "encoder countsPerUnit");
    }
    for (actuator in model.actuators) if (actuator.encoder != "" && !encoderIds.exists(actuator.encoder))
      throw 'Actuator ${actuator.id} references unknown encoder ${actuator.encoder}';
    var couplingIds = new Map<String, Bool>();
    var pairs = new Map<String, Bool>();
    for (coupling in model.couplings) {
      if (coupling == null) throw "Robot joint coupling is null";
      if (couplingIds.exists(coupling.id)) throw 'Duplicate robot coupling ${coupling.id}';
      if (!joints.exists(coupling.leader)
        || !joints.exists(coupling.follower)) throw 'Coupling ${coupling.id} references an unknown joint';
      if (pairs.exists(coupling.follower
        + "\n" + coupling.leader)) throw 'Joint ${coupling.follower} is coupled to ${coupling.leader} more than once';
      if (!(coupling.efficiency > 0
        && coupling.efficiency <= 1)) throw 'Coupling ${coupling.id} has an invalid efficiency';
      couplingIds.set(coupling.id, true);
      pairs.set(coupling.follower + "\n" + coupling.leader, true);
    }
    var networkIds:Array<String> = [], networkOwners:Array<String> = [];
    for (network in model.elasticNetworks) {
      network.validate(model.joints, model.couplings);
      if (networkIds.indexOf(network.id) >= 0) throw "Duplicate elastic network";
      networkIds.push(network.id);
      for (owner in network.couplings) {
        if (networkOwners.indexOf(owner) >= 0) throw "A motion coupling belongs to several elastic networks";
        networkOwners.push(owner);
      }
    }
    var cycle = JointCoupling.cycleThrough(model.couplings);
    if (cycle != null) throw 'Joint $cycle depends on itself through its couplings';
    var switchIds = new Map<String, Bool>();
    for (contact in model.switches) {
      if (contact == null) throw "Robot switch is null";
      if (switchIds.exists(contact.id)) throw 'Duplicate robot switch ${contact.id}';
      switchIds.set(contact.id, true);
      if (!joints.exists(contact.joint) || !frames.exists(contact.frameId) || (contact.driveJoint != null
        && !joints.exists(contact.driveJoint))) throw 'Switch ${contact.id} references an unknown joint or frame';
    }
    var sensors = new Map<String, Bool>();
    for (sensor in model.sensors) {
      requireText(sensor.id, "sensor id");
      if (sensors.exists(sensor.id)) throw 'Duplicate robot sensor ${sensor.id}';
      sensors.set(sensor.id, true);
      requireText(sensor.name, "sensor name");
      requireText(sensor.kind, "sensor kind");
      if (sensor.frame != null
        && !frames.exists(sensor.frame.id)) throw 'Sensor ${sensor.id} references an unknown frame';
      finite(sensor.updateRate, "sensor updateRate");
      finite(sensor.maxRange, "sensor maxRange");
      finite(sensor.startAngleRadians, "sensor startAngleRadians");
      finite(sensor.fieldOfViewRadians, "sensor fieldOfViewRadians");
      finite(sensor.noiseStddev, "sensor noiseStddev");
      if (sensor.kind == "joint_switch" || sensor.kind == "at_speed" || sensor.kind == "brake_released") {
        var sensorJoint = sensor.joint;
        if (sensorJoint == null) throw 'sensor ${sensor.id} joint is required';
        requireText(sensorJoint, 'sensor ${sensor.id} joint');
        if (!joints.exists(sensorJoint)) throw 'Sensor ${sensor.id} references unknown joint $sensorJoint';
        finite(sensor.windowLower, "sensor windowLower");
        finite(sensor.windowUpper, "sensor windowUpper");
        finite(sensor.hysteresis, "sensor hysteresis");
        if (sensor.kind == "joint_switch" && (sensor.windowLower > sensor.windowUpper
          || sensor.hysteresis < 0.0)) throw 'Sensor ${sensor.id} has an invalid switch window';
        if (sensor.kind == "at_speed" && (sensor.windowLower <= 0.0 || sensor.windowLower >= 1.0
          || sensor.hysteresis >= 1.0)) throw 'Sensor ${sensor.id} needs a positive at-speed threshold';
      }
      if (sensor.kind == "presence"
        && sensor.maxRange <= 0.0) throw 'Sensor ${sensor.id} needs a positive presence range';
      if ((sensor.kind == "zone_input") != (sensor.zoneBoxes != null)
        || (sensor.zoneBoxes != null && !Sensor.validZoneBoxes(sensor.zoneBoxes)))
        throw 'Sensor ${sensor.id} needs zone boxes exactly when it is a zone input';
      if (sensor.camera != null && sensor.kind != "camera")
        throw 'Sensor ${sensor.id} carries camera intrinsics but is no camera';
    }
    validateBrakes(model);
    var encodedSensors:Array<JsonValue> = [for (sensor in model.sensors) {
      var fields:Array<JsonField> = [
        new JsonField("id", JsonValue.Text(sensor.id)),
        new JsonField("name", JsonValue.Text(sensor.name)),
        new JsonField("kind", JsonValue.Text(sensor.kind)),
        new JsonField("updateRate", JsonValue.Number(sensor.updateRate)),
        new JsonField("frame", sensor.frame == null ? JsonValue.Null : JsonValue.Text(sensor.frame.id)),
        new JsonField("rayCount", JsonValue.Integer(Int64.ofInt(sensor.rayCount))),
        new JsonField("maxRange", JsonValue.Number(sensor.maxRange)),
        new JsonField("startAngleRadians", JsonValue.Number(sensor.startAngleRadians)),
        new JsonField("fieldOfViewRadians", JsonValue.Number(sensor.fieldOfViewRadians)),
        new JsonField("noiseStddev", JsonValue.Number(sensor.noiseStddev)),
        new JsonField("noiseSeed", JsonValue.Integer(Int64.ofInt(sensor.noiseSeed)))
      ];
      if (sensor.kind == "joint_switch" || sensor.kind == "at_speed" || sensor.kind == "brake_released") {
        var sensorJoint = sensor.joint;
        if (sensorJoint == null) throw 'sensor ${sensor.id} joint is required';
        fields.push(new JsonField("joint", JsonValue.Text(sensorJoint)));
        fields.push(new JsonField("windowLower", JsonValue.Number(sensor.windowLower)));
        fields.push(new JsonField("windowUpper", JsonValue.Number(sensor.windowUpper)));
        if (sensor.kind == "joint_switch") fields.push(new JsonField("hysteresis",
          JsonValue.Number(sensor.hysteresis)));
      }
      if (sensor.kind == "pressure_input") {
        var supply = sensor.supply;
        if (supply == null) throw 'sensor ${sensor.id} supply is required';
        fields.push(new JsonField("supply", JsonValue.Text(supply)));
        fields.push(new JsonField("windowLower", JsonValue.Number(sensor.windowLower)));
        fields.push(new JsonField("hysteresis", JsonValue.Number(sensor.hysteresis)));
      }
      var zone = sensor.zoneBoxes;
      if (zone != null) fields.push(new JsonField("zoneBoxes", floatsJson(zone)));
      if (sensor.role != null) fields.push(new JsonField("role", JsonValue.Text(sensor.role)));
      var camera = sensor.camera;
      if (camera != null) fields.push(new JsonField("camera", jsonObj([
        new JsonField("width", JsonValue.Integer(Int64.ofInt(camera.width))),
        new JsonField("height", JsonValue.Integer(Int64.ofInt(camera.height))),
        new JsonField("fx", JsonValue.Number(camera.fx)),
        new JsonField("fy", JsonValue.Number(camera.fy)),
        new JsonField("cx", JsonValue.Number(camera.cx)),
        new JsonField("cy", JsonValue.Number(camera.cy))
      ])));
      jsonObj(fields);
    }];
    var docFields:Array<JsonField> = [new JsonField("schemaVersion", JsonValue.Integer(Int64.ofInt(VERSION))),
      new JsonField("name", JsonValue.Text(model.name)),
      new JsonField("collisionApproximation", JsonValue.Text(collisionName(model.collisionApproximation))),
      new JsonField("floatingBase", JsonValue.Bool(model.floatingBase)),
      new JsonField("links", JsonValue.List([for (link in model.links) jsonObj([
        new JsonField("id", JsonValue.Text(link.id)),
        new JsonField("name", JsonValue.Text(link.name)),
        new JsonField("mass", JsonValue.Number(link.mass)),
        new JsonField("centerOfMass", floatsJson(link.centerOfMass)),
        new JsonField("inertiaTensor", floatsJson(link.inertiaTensor)),
        new JsonField("visualGeometry", nullableTextJson(link.visualGeometry)),
        new JsonField("collisionGeometry", nullableTextJson(link.collisionGeometry)),
        new JsonField("collisionShapes",
          JsonValue.List([for (shape in link.collisionShapes) encodeCollisionShape(shape)]))
      ])])),
      new JsonField("joints", JsonValue.List([for (joint in model.joints) {
        var dynamicsFields:Array<JsonField> = [
          new JsonField("armature", JsonValue.Number(joint.armature)),
          new JsonField("damping", JsonValue.Number(joint.damping)),
          new JsonField("frictionLoss", JsonValue.Number(joint.frictionLoss)),
          new JsonField("limitTimeConstant", JsonValue.Number(joint.limitTimeConstant)),
          new JsonField("limitDampingRatio", JsonValue.Number(joint.limitDampingRatio)),
          new JsonField("limitImpedance", floatsJson(joint.limitImpedance))
        ];
        if (joint.biasForce != 0.0) dynamicsFields.push(new JsonField("biasForce", JsonValue.Number(joint.biasForce)));
        var recordFields:Array<JsonField> = [
          new JsonField("id", JsonValue.Text(joint.id)),
          new JsonField("name", JsonValue.Text(joint.name)),
          new JsonField("type", JsonValue.Text(jointTypeName(joint.type))),
          new JsonField("parentLink", JsonValue.Text(joint.parent.id)),
          new JsonField("childLink", JsonValue.Text(joint.child.id)),
          new JsonField("includePath", nullableTextJson(joint.includePath)),
          new JsonField("limits", encodeLimits(joint.limits)),
          new JsonField("parentFramePosition", floatsJson(joint.parentFramePosition)),
          new JsonField("parentFrameRotation", floatsJson(joint.parentFrameRotation)),
          new JsonField("childFramePosition", floatsJson(joint.childFramePosition)),
          new JsonField("childFrameRotation", floatsJson(joint.childFrameRotation)),
          new JsonField("axis", floatsJson(joint.axis)),
          new JsonField("dynamics", jsonObj(dynamicsFields))
        ];
        if (joint.passive) recordFields.push(new JsonField("passive", JsonValue.Bool(true)));
        var mechanical = joint.mechanicalLimits;
        if (mechanical != null) recordFields.push(new JsonField("mechanicalLimits", encodeLimits(mechanical)));
        jsonObj(recordFields);
      }])),
        new JsonField("actuators", JsonValue.List([for (actuator in model.actuators) encodeActuator(actuator)])),
        new JsonField("couplings", JsonValue.List([for (coupling in model.couplings) encodeCoupling(coupling)])),
        new JsonField("frames", JsonValue.List([for (frame in model.frames) jsonObj([
          new JsonField("id", JsonValue.Text(frame.id)),
          new JsonField("name", JsonValue.Text(frame.name)),
          new JsonField("link", JsonValue.Text(frame.link.id)),
          new JsonField("position", floatsJson(frame.position)),
          new JsonField("rotation", floatsJson(frame.rotation)),
          new JsonField("flangeIncludePath", nullableTextJson(frame.flangeIncludePath))
        ])])),
        new JsonField("sensors", JsonValue.List(encodedSensors)),
        new JsonField("contactPairs", JsonValue.List([for (pair in model.contactPairs) jsonObj([
          new JsonField("linkA", JsonValue.Text(pair.linkA)),
          new JsonField("shapeA", JsonValue.Integer(Int64.ofInt(pair.shapeA))),
          new JsonField("linkB", JsonValue.Text(pair.linkB)),
          new JsonField("shapeB", JsonValue.Integer(Int64.ofInt(pair.shapeB))),
          new JsonField("surface", encodeSurface(pair.surface))
        ])]))];
    if (model.elasticNetworks.length > 0) docFields.push(new JsonField("elasticNetworks",
      JsonValue.List([for (network in model.elasticNetworks) jsonObj([
        new JsonField("id", JsonValue.Text(network.id)),
        new JsonField("couplings", stringsJson(network.couplings)),
        new JsonField("spans", JsonValue.List([for (span in network.spans) jsonObj([
          new JsonField("stiffness", JsonValue.Number(span.stiffness)),
          new JsonField("terms", JsonValue.List([for (term in span.terms) jsonObj([
            new JsonField("joint", JsonValue.Text(term.joint)),
            new JsonField("coefficient", JsonValue.Number(term.coefficient))
          ])]))
        ])])),
        new JsonField("assumptions", encodeAssumptions(network.assumptions)),
        new JsonField("clearances", JsonValue.List([for (clearance in network.clearances) jsonObj([
          new JsonField("joint", JsonValue.Text(clearance.joint)),
          new JsonField("allowance", JsonValue.Number(clearance.allowance))
        ])]))
      ])])));
    // Written only when there are some, so models without encoders keep their bytes.
    if (model.encoders.length > 0) docFields.push(new JsonField("encoders",
      JsonValue.List([for (encoder in model.encoders) encodeEncoder(encoder)])));
    // Additive metadata: models without switches retain their existing encoded shape.
    if (model.switches.length > 0) docFields.push(new JsonField("switches",
      JsonValue.List([for (contact in model.switches) {
        var encoded:Array<JsonField> = [
          new JsonField("id", JsonValue.Text(contact.id)),
          new JsonField("joint", JsonValue.Text(contact.joint)),
          new JsonField("frame", JsonValue.Text(contact.frameId)),
          new JsonField("role", JsonValue.Text(contact.role)),
          new JsonField("side", JsonValue.Integer(Int64.ofInt(contact.side))),
          new JsonField("trip", JsonValue.Number(contact.trip)),
          new JsonField("hysteresis", JsonValue.Number(contact.hysteresis)),
          new JsonField("repeatability", JsonValue.Number(contact.repeatability)),
          new JsonField("seed", JsonValue.Integer(Int64.ofInt(contact.seed)))
        ];
        if (contact.driveJoint != null) encoded.push(new JsonField("driveJoint", JsonValue.Text(contact.driveJoint)));
        if (contact.homeAfter.length > 0) encoded.push(new JsonField("homeAfter", stringsJson(contact.homeAfter)));
        jsonObj(encoded);
      }])));
    if (model.brakes.length > 0) docFields.push(new JsonField("brakes",
      JsonValue.List([for (brake in model.brakes) jsonObj([
        new JsonField("id", JsonValue.Text(brake.id)),
        new JsonField("joint", JsonValue.Text(brake.joint)),
        new JsonField("releaseChannel", JsonValue.Text(brake.releaseChannel)),
        new JsonField("releasedSensor", JsonValue.Text(brake.releasedSensor)),
        new JsonField("holdingEffort", JsonValue.Number(brake.holdingEffort)),
        new JsonField("releaseDelay", JsonValue.Number(brake.releaseDelay)),
        new JsonField("applicationDelay", JsonValue.Number(brake.applicationDelay)),
        new JsonField("releaseTimeoutMs", JsonValue.Integer(Int64.ofInt(brake.releaseTimeoutMs))),
        new JsonField("feedbackMaxAgeMs", JsonValue.Integer(Int64.ofInt(brake.feedbackMaxAgeMs)))
      ])])));
    return Bytes.ofString(Json.print(jsonObj(docFields)));
  }

  static function encodeEncoder(encoder:Encoder):JsonValue {
    var fields:Array<JsonField> = [
      new JsonField("id", JsonValue.Text(encoder.id)),
      new JsonField("joint", JsonValue.Text(encoder.joint)),
      new JsonField("kind", JsonValue.Text(encoder.kind)),
      new JsonField("countsPerUnit", JsonValue.Number(encoder.countsPerUnit))
    ];
    if (encoder.index) fields.push(new JsonField("index", JsonValue.Bool(true)));
    return jsonObj(fields);
  }

  static function readEncoder(record:JsonObject):Encoder {
    var kind = text(record, "kind");
    if (kind != EncoderKind.Incremental && kind != EncoderKind.Absolute) throw 'Unsupported encoder kind $kind';
    var counts = number(record, "countsPerUnit");
    if (!(counts > 0.0)) throw "Encoder countsPerUnit must be positive";
    return new Encoder(text(record, "id"),
      text(record, "joint"),
      kind,
      counts,
      record.has("index") && record.bool("index") == true);
  }

  public static function decode(bytes:Bytes):RobotModel {
    var root:Null<JsonObject> = switch Json.parse(bytes.toString()) {
      case Ok(value):
        value.asObject();
      case Err(_):
        throw "Malformed RobotModel artifact";
    };
    if (root == null) throw "Malformed RobotModel artifact";
    var version = fieldInt(root, "schemaVersion");
    if (version != VERSION) throw 'Unsupported RobotModel schema version $version; expected $VERSION';
    if (root.has("mobileBase") || root.has("forkMechanism")) throw "RobotModel cannot contain interpretation profiles";

    var model = new RobotModel(text(root, "name"));
    model.collisionApproximation = readCollision(text(root, "collisionApproximation"));
    model.floatingBase = bool(root, "floatingBase");
    var links = new Map<String, Link>();
    for (rawRecord in array(root, "links")) {
      var record = requireObject(rawRecord, "links");
      var id = text(record, "id");
      if (links.exists(id)) throw 'Duplicate robot link $id';
      var link = model.addLink(new Link(text(record, "name"), id));
      link.mass = number(record, "mass");
      link.centerOfMass = vectorField(record, "centerOfMass", 3);
      link.inertiaTensor = vectorField(record, "inertiaTensor", 9);
      link.visualGeometry = optionalText(record, "visualGeometry");
      link.collisionGeometry = optionalText(record, "collisionGeometry");
      for (shape in array(record, "collisionShapes")) {
        var decoded = readCollisionShape(requireObject(shape, "collisionShapes"));
        var error = decoded.validate();
        if (error != null) throw 'Link $id: $error';
        link.collisionShapes.push(decoded);
      }
      links.set(id, link);
    }

    var joints = new Map<String, Bool>();
    for (rawRecord in array(root, "joints")) {
      var record = requireObject(rawRecord, "joints");
      if (record.has("drive")) throw "RobotModel v5 does not accept joint.drive; use root actuators";
      var id = text(record, "id");
      if (joints.exists(id)) throw 'Duplicate robot joint $id';
      joints.set(id, true);
      var parentId = text(record, "parentLink");
      var childId = text(record, "childLink");
      var parent = links.get(parentId), child = links.get(childId);
      if (parent == null || child == null) throw 'Joint $id references an unknown link';
      var joint = model.addJoint(new Joint(text(record,
        "name"), readJointType(text(record, "type")), parent, child, id));
      var limits = requiredObject(record, "limits");
      var maxAcceleration = nullableNumber(limits, "maxAcceleration");
      joint.limits = new JointLimits(number(limits, "lower"),
        number(limits, "upper"),
        nullableNumber(limits, "velocity"),
        nullableNumber(limits, "effort"),
        maxAcceleration);
      if (record.has("mechanicalLimits")) {
        var mechanical = requiredObject(record, "mechanicalLimits");
        var mechLimits = new JointLimits(number(mechanical, "lower"),
          number(mechanical, "upper"),
          nullableNumber(mechanical, "velocity"),
          nullableNumber(mechanical, "effort"),
          nullableNumber(mechanical, "maxAcceleration"));
        joint.mechanicalLimits = mechLimits;
        if (mechanical.has("rackingTolerance")) mechLimits.rackingTolerance = number(mechanical, "rackingTolerance");
        if (mechanical.has("overtravel")) mechLimits.overtravel = number(mechanical, "overtravel");
        if (mechanical.has("velocityLimiter")) mechLimits.velocityLimiter = text(mechanical, "velocityLimiter");
        if (mechanical.has("jerk")) {
          var jerk = requiredObject(mechanical, "jerk");
          mechLimits.setJerk(number(jerk, "maximum"), text(jerk, "source"));
        }
        mechLimits.assumptions = readAssumptions(mechanical);
      }
      if (limits.has("jerk")) {
        var jerk = requiredObject(limits, "jerk");
        joint.limits.setJerk(number(jerk, "maximum"), text(jerk, "source"));
      }
      joint.limits.assumptions = readAssumptions(limits);
      if (limits.has("velocityLimiter")) joint.limits.velocityLimiter = text(limits, "velocityLimiter");
      // Written only when a joint has overtravel.
      if (limits.has("rackingTolerance")) joint.limits.rackingTolerance = number(limits, "rackingTolerance");
      if (limits.has("overtravel")) joint.limits.overtravel = number(limits, "overtravel");
      joint.parentFramePosition = vectorField(record, "parentFramePosition", 3);
      joint.parentFrameRotation = vectorField(record, "parentFrameRotation", 4);
      joint.childFramePosition = vectorField(record, "childFramePosition", 3);
      joint.childFrameRotation = vectorField(record, "childFrameRotation", 4);
      joint.axis = vectorField(record, "axis", 3);
      joint.includePath = includeScope(record, "includePath");
      joint.passive = record.has("passive") && bool(record, "passive");
      var dynamics = requiredObject(record, "dynamics");
      joint.armature = nonNegative(number(dynamics, "armature"), "joint armature");
      joint.damping = nonNegative(number(dynamics, "damping"), "joint damping");
      joint.frictionLoss = nonNegative(number(dynamics, "frictionLoss"), "joint frictionLoss");
      joint.limitTimeConstant = nonNegative(number(dynamics, "limitTimeConstant"), "joint limitTimeConstant");
      joint.limitDampingRatio = nonNegative(number(dynamics, "limitDampingRatio"), "joint limitDampingRatio");
      joint.limitImpedance = vectorField(dynamics, "limitImpedance", 5);
      if (dynamics.has("biasForce")) {
        joint.biasForce = number(dynamics, "biasForce");
        if (!Math.isFinite(joint.biasForce)) throw "joint biasForce must be finite";
      }
    }

    var couplingIds = new Map<String, Bool>();
    var pairs = new Map<String, Bool>();
    for (rawRecord in array(root, "couplings")) {
      var record = requireObject(rawRecord, "couplings");
      var coupling = new JointCoupling(text(record, "id"),
        text(record, "leader"),
        text(record, "follower"),
        number(record, "ratio"),
        number(record, "offset"));
      var efficiency = optionalNumber(record, "efficiency");
      if (efficiency != null) {
        if (!(efficiency > 0 && efficiency <= 1)) throw 'Coupling ${coupling.id} has an invalid efficiency';
        coupling.efficiency = efficiency;
      }
      if (record.has("stiffness")) coupling.stiffness = nonNegative(number(record, "stiffness"), "coupling stiffness");
      if (record.has("dampingRatio")) coupling.dampingRatio = nonNegative(number(record, "dampingRatio"),
        "coupling damping ratio");
      if (record.has("backlash")) coupling.backlash = nonNegative(number(record, "backlash"), "coupling backlash");
      if (record.has("drag")) coupling.drag = nonNegative(number(record, "drag"), "coupling drag");
      if (record.has("stiffnessLaw")) {
        var law = new PositionStiffness([for (rawSpring in array(record, "stiffnessLaw")) {
          var spring = requireObject(rawSpring, "stiffnessLaw");
          {
            compliance:number(spring, "compliance"),
              coordinates:[for (rawCoord in array(spring, "coordinates")) {
                var coordinate = requireObject(rawCoord, "coordinates");
                {
                  joint:text(coordinate, "joint"), coefficient:number(coordinate, "coefficient")
                };
              }]
          };
        }]);
        coupling.setStiffnessLaw(law, model.joints);
      }
      if (record.has("calibration")) {
        var calVal = required(record, "calibration");
        var measured:materia.assembly.BeltCalibration =
          switch JsonWire.decode<materia.assembly.BeltCalibration>(Json.print(calVal)) {
            case Ok(value): value;
            case Err(error): throw new WireFailure(error);
          };
        materia.assembly.BeltCalibration.BeltCalibrations.validate(measured);
        coupling.calibration = measured;
      }
      coupling.assumed = readAssumed(record);
      coupling.assumptions = readAssumptions(record);
      if (!joints.exists(coupling.leader)
        || !joints.exists(coupling.follower)) throw 'Coupling ${coupling.id} references an unknown joint';
      var pair = coupling.follower + "\n" + coupling.leader;
      if (couplingIds.exists(coupling.id)
        || pairs.exists(pair)) throw 'Duplicate robot coupling ${coupling.id} or leader and follower pair';
      couplingIds.set(coupling.id, true);
      pairs.set(pair, true);
      model.addCoupling(coupling);
    }
    var cycle = JointCoupling.cycleThrough(model.couplings);
    if (cycle != null) throw 'Joint $cycle depends on itself through its couplings';

    for (rawRecord in (root.has("elasticNetworks") ? array(root, "elasticNetworks") : [])) {
      var record = requireObject(rawRecord, "elasticNetworks");
      var spans:Array<robotkit.model.ElasticNetwork.ElasticSpan> = [];
      for (rawSpan in array(record, "spans")) {
        var span = requireObject(rawSpan, "spans");
        var terms:Array<robotkit.model.ElasticNetwork.ElasticTerm> = [];
        for (rawTerm in array(span, "terms")) {
          var term = requireObject(rawTerm, "terms");
          terms.push({joint: text(term, "joint"), coefficient: number(term, "coefficient")});
        }
        spans.push({stiffness: number(span, "stiffness"), terms: terms});
      }
      var owners:Array<String> = [];
      for (owner in array(record, "couplings")) {
        var str = owner.asText();
        owners.push(str == null ? Json.print(owner) : str);
      }
      var network = new ElasticNetwork(text(record, "id"), owners, spans);
      network.assumptions = readAssumptions(record);
      for (rawClearance in array(record, "clearances")) {
        var clearance = requireObject(rawClearance, "clearances");
        network.clearances.push({joint: text(clearance, "joint"), allowance: number(clearance, "allowance")});
      }
      network.validate(model.joints, model.couplings);
      model.elasticNetworks.push(network);
    }

    var actuatorIds = new Map<String, Bool>();
    for (rawRecord in array(root, "actuators")) {
      var actuator = readActuator(requireObject(rawRecord, "actuators"));
      if (actuatorIds.exists(actuator.id)) throw 'Duplicate robot actuator ${actuator.id}';
      actuatorIds.set(actuator.id, true);
      switch actuator.transmission {
        case SimpleTransmission(jointId, _, _):
          if (!joints.exists(jointId)) throw 'Actuator ${actuator.id} references unknown joint $jointId';
      }
      model.addActuator(actuator);
    }
    if (root.has("encoders")) {
      var encoderIds = new Map<String, Bool>();
      for (rawRecord in array(root, "encoders")) {
        var encoder = readEncoder(requireObject(rawRecord, "encoders"));
        if (encoderIds.exists(encoder.id)) throw 'Duplicate robot encoder ${encoder.id}';
        encoderIds.set(encoder.id, true);
        if (!joints.exists(encoder.joint)) throw 'Encoder ${encoder.id} references unknown joint ${encoder.joint}';
        model.addEncoder(encoder);
      }
      for (actuator in model.actuators) if (actuator.encoder != "" && !encoderIds.exists(actuator.encoder))
        throw 'Actuator ${actuator.id} references unknown encoder ${actuator.encoder}';
    }

    if (root.has("brakes")) for (rawRecord in array(root, "brakes")) {
      var record = requireObject(rawRecord, "brakes");
      var timeout = number(record, "releaseTimeoutMs"), age = number(record, "feedbackMaxAgeMs");
      if (timeout != Math.floor(timeout) || age != Math.floor(age)
        || timeout > 2147483647 || age > 2147483647) throw "Brake timing policy must use integer milliseconds";
      model.brakes.push(new Brake(text(record, "id"),
        text(record, "joint"),
        text(record, "releaseChannel"),
        text(record, "releasedSensor"),
        number(record, "holdingEffort"),
        number(record, "releaseDelay"),
        number(record, "applicationDelay"),
        Std.int(timeout),
        Std.int(age)));
    }

    var frames = new Map<String, Frame>();
    for (rawRecord in array(root, "frames")) {
      var record = requireObject(rawRecord, "frames");
      var id = text(record, "id");
      if (frames.exists(id)) throw 'Duplicate robot frame $id';
      var linkId = text(record, "link"), link = links.get(linkId);
      if (link == null) throw 'Frame $id references an unknown link';
      var frame = model.addFrame(new Frame(text(record, "name"), link, id));
      frame.position = vectorField(record, "position", 3);
      frame.rotation = vectorField(record, "rotation", 4);
      frame.flangeIncludePath = includeScope(record, "flangeIncludePath");
      frames.set(id, frame);
    }

    if (root.has("switches")) {
      var switchIds = new Map<String, Bool>();
      for (rawRecord in array(root, "switches")) {
        var record = requireObject(rawRecord, "switches");
        var side = number(record, "side"), seed = number(record, "seed");
        if ((side != -1 && side != 1) || seed != Math.floor(seed)
          || seed < -2147483648.0 || seed > 2147483647.0) throw "Switch side/seed must be valid integers";
        var contact = new JointSwitch(text(record, "id"),
          text(record, "joint"),
          text(record, "frame"),
          text(record, "role"),
          Std.int(side),
          number(record, "trip"),
          number(record, "hysteresis"),
          number(record, "repeatability"),
          Std.int(seed),
          record.has("driveJoint") ? text(record, "driveJoint") : null,
          record.has("homeAfter") ? [for (item in array(record, "homeAfter")) {
            var dep = item.asText();
            if (dep == null) throw "Home dependency must be a coordinate ID";
            dep;
          }] : null);
        if (switchIds.exists(contact.id)) throw 'Duplicate robot switch ${contact.id}';
        switchIds.set(contact.id, true);
        if (!joints.exists(contact.joint) || !frames.exists(contact.frameId) || (contact.driveJoint != null
          && !joints.exists(contact.driveJoint))) throw 'Switch ${contact.id} references an unknown joint or frame';
        model.addSwitch(contact);
      }
    }

    var sensors = new Map<String, Bool>();
    for (rawRecord in array(root, "sensors")) {
      var record = requireObject(rawRecord, "sensors");
      var id = text(record, "id");
      if (sensors.exists(id)) throw 'Duplicate robot sensor $id';
      sensors.set(id, true);
      var sensor = model.addSensor(new Sensor(text(record, "name"),
        text(record, "kind"),
        number(record, "updateRate"),
        id));
      var frameId = optionalText(record, "frame");
      if (frameId != null) {
        sensor.frame = frames.get(frameId);
        if (sensor.frame == null) throw 'Sensor $id references an unknown frame';
      }
      sensor.rayCount = fieldInt(record, "rayCount");
      sensor.maxRange = number(record, "maxRange");
      sensor.startAngleRadians = number(record, "startAngleRadians");
      sensor.fieldOfViewRadians = number(record, "fieldOfViewRadians");
      sensor.noiseStddev = number(record, "noiseStddev");
      sensor.noiseSeed = fieldInt(record, "noiseSeed");
      if (record.has("joint")) sensor.joint = text(record, "joint");
      sensor.windowLower = fieldNumberDefault(record, "windowLower", 0.0);
      sensor.windowUpper = fieldNumberDefault(record, "windowUpper", 0.0);
      sensor.hysteresis = fieldNumberDefault(record, "hysteresis", 0.0);
      if (record.has("role")) sensor.role = text(record, "role");
      if (record.has("supply")) sensor.supply = text(record, "supply");
      if ((sensor.kind == "pressure_input") != (sensor.supply != null))
        throw 'Sensor $id names a supply exactly when it is a pressure input';
      if (record.has("zoneBoxes")) {
        var zone = record.array("zoneBoxes");
        if (zone == null) throw 'Sensor $id has invalid zone boxes';
        sensor.zoneBoxes = [for (value in zone) {
          var n = value.asNumber();
          if (n == null) throw 'Sensor $id has invalid zone boxes';
          n;
        }];
      }
      if ((sensor.kind == "zone_input") != (sensor.zoneBoxes != null)
        || (sensor.zoneBoxes != null && !Sensor.validZoneBoxes(sensor.zoneBoxes)))
        throw 'Sensor $id needs zone boxes exactly when it is a zone input';
      if (record.has("camera")) {
        if (sensor.kind != "camera") throw 'Sensor $id carries camera intrinsics but is no camera';
        var camera = requiredObject(record, "camera");
        sensor.camera = new Sensor.CameraIntrinsics(fieldInt(camera, "width"),
          fieldInt(camera, "height"),
          number(camera, "fx"),
          number(camera, "fy"),
          number(camera, "cx"),
          number(camera, "cy"));
      }
    }

    for (rawRecord in array(root, "contactPairs")) {
      var record = requireObject(rawRecord, "contactPairs");
      var linkA = text(record, "linkA"), linkB = text(record, "linkB");
      var shapeA = fieldInt(record, "shapeA"), shapeB = fieldInt(record, "shapeB");
      var a = links.get(linkA), b = links.get(linkB);
      if (a == null
        || b == null || linkA == linkB || shapeA < 0 || shapeA >= a.collisionShapes.length || shapeB < 0
        || shapeB >= b.collisionShapes.length)
        throw 'Contact pair $linkA/$shapeA - $linkB/$shapeB references no shape on two links';
      var surface = readSurface(requiredObject(record, "surface"));
      var error = surface.validate();
      if (error != null) throw error;
      model.contactPairs.push(new ContactPair(linkA, shapeA, linkB, shapeB, surface));
    }
    var networkNames:Array<String> = [], owners:Array<String> = [];
    for (network in model.elasticNetworks) {
      if (networkNames.indexOf(network.id) >= 0) throw "Duplicate elastic network";
      networkNames.push(network.id);
      for (owner in network.couplings) {
        if (owners.indexOf(owner) >= 0) throw "A coupling belongs to several elastic networks";
        owners.push(owner);
      }
    }
    validateBrakes(model);
    return model;
  }

  static function validateBrakes(model:RobotModel):Void {
    var ids = new Map<String, Bool>(), joints = new Map<String, Bool>();
    var outputs = new Map<String, Bool>(), contacts = new Map<String, Bool>();
    for (brake in model.brakes) {
      if (brake == null) throw "Robot brake is null";
      if (ids.exists(brake.id)
        || joints.exists(brake.joint) || outputs.exists(brake.releaseChannel) || contacts.exists(brake.releasedSensor))
        throw 'Brake ${brake.id} has duplicate identity, joint, output or contact ownership';
      ids.set(brake.id, true);
      joints.set(brake.joint, true);
      outputs.set(brake.releaseChannel, true);
      contacts.set(brake.releasedSensor, true);
      var found = false;
      for (joint in model.joints) if (joint.id == brake.joint) found = true;
      if (!found) throw 'Brake ${brake.id} references unknown joint ${brake.joint}';
      var contact = false;
      for (sensor in model.sensors) if (sensor.id == brake.releasedSensor
        && sensor.kind == "brake_released" && sensor.joint == brake.joint) contact = true;
      if (!contact) throw 'Brake ${brake.id} needs a released-contact sensor on its joint';
    }
  }

  public static function encodeCollisionShape(shape:CollisionShape):JsonValue {
    var kind:String, size:Array<Float>;
    switch shape.geometry {
      case Box(x, y, z):
        kind = "box";
        size = [x, y, z];
      case Sphere(radius):
        kind = "sphere";
        size = [radius];
      case Capsule(radius, half):
        kind = "capsule";
        size = [radius, half];
      case Cylinder(radius, half):
        kind = "cylinder";
        size = [radius, half];
      case Convex(points):
        kind = "convex";
        size = points;
      case _:
        throw "Scene geometry is not accepted on a link";
    }
    var surface = shape.surface;
    return jsonObj([new JsonField("kind", JsonValue.Text(kind)),
      new JsonField("size", floatsJson(size)),
      new JsonField("name", JsonValue.Text(shape.name)),
      new JsonField("inflation", JsonValue.Number(shape.inflation)),
      new JsonField("position", floatsJson(shape.position)),
      new JsonField("rotation", floatsJson(shape.rotation)),
      new JsonField("surface", surface == null ? JsonValue.Null : encodeSurface(surface)),
      new JsonField("contact", JsonValue.Text(switch shape.contact {
        case Layers:
          "layers";
        case PairsOnly:
          "pairs";
        case PairsAndEnvironment:
          "pairs-and-environment";
      }))]);
  }

  static function encodeSurface(surface:ContactSurface):JsonValue return jsonObj([
    new JsonField("friction", floatsJson(surface.friction)),
    new JsonField("frictionDimensions", JsonValue.Integer(Int64.ofInt(surface.frictionDimensions))),
    new JsonField("contactTimeConstant", JsonValue.Number(surface.contactTimeConstant)),
    new JsonField("contactDampingRatio", JsonValue.Number(surface.contactDampingRatio))
  ]);

  static function readSurface(record:JsonObject):ContactSurface {
    return new ContactSurface(vectorField(record, "friction", 3),
      fieldInt(record, "frictionDimensions"),
      number(record, "contactTimeConstant"),
      number(record, "contactDampingRatio"));
  }

  public static function readCollisionShape(record:JsonObject):CollisionShape {
    var geometry:CollisionGeometry = switch text(record, "kind") {
      case "box":
        var size = vectorField(record, "size", 3);
        Box(size[0], size[1], size[2]);
      case "sphere":
        Sphere(vectorField(record, "size", 1)[0]);
      case "capsule":
        var size = vectorField(record, "size", 2);
        Capsule(size[0], size[1]);
      case "cylinder":
        var size = vectorField(record, "size", 2);
        Cylinder(size[0], size[1]);
      case "convex":
        Convex(vectorField(record, "size", array(record, "size").length));
      case other:
        throw 'Unsupported RobotModel collision shape kind $other';
    };
    var shape = new CollisionShape(geometry, vectorField(record, "position", 3), vectorField(record, "rotation", 4));
    shape.inflation = number(record, "inflation");
    var shapeName = required(record, "name").asText();
    if (shapeName == null) throw "Collision shape name must be a string";
    shape.name = shapeName;
    var surface = required(record, "surface");
    if (surface != JsonValue.Null) shape.surface = readSurface(requireObject(surface, "surface"));
    shape.contact = switch text(record, "contact") {
      case "layers":
        Layers;
      case "pairs":
        PairsOnly;
      case "pairs-and-environment":
        PairsAndEnvironment;
      case other:
        throw 'Unsupported RobotModel shape contact $other';
    };
    return shape;
  }

  /** Stiffness, backlash and drag are written only when a coupling has some, so other models keep their bytes. */
  static function encodeCoupling(coupling:JointCoupling):JsonValue {
    var fields:Array<JsonField> = [
      new JsonField("id", JsonValue.Text(coupling.id)),
      new JsonField("leader", JsonValue.Text(coupling.leader)),
      new JsonField("follower", JsonValue.Text(coupling.follower)),
      new JsonField("ratio", JsonValue.Number(coupling.ratio)),
      new JsonField("offset", JsonValue.Number(coupling.offset)),
      new JsonField("efficiency", JsonValue.Number(coupling.efficiency))
    ];
    var measured = coupling.calibration;
    if (measured != null) fields.push(new JsonField("calibration", Json.parse(JsonWire.encode(measured)).unwrap()));
    if (coupling.stiffnessLaw != null) fields.push(new JsonField("stiffnessLaw",
      JsonValue.List([for (spring in coupling.stiffnessLaw.springs) jsonObj([
        new JsonField("compliance", JsonValue.Number(spring.compliance)),
        new JsonField("coordinates", JsonValue.List([for (coordinate in spring.coordinates) jsonObj([
          new JsonField("joint", JsonValue.Text(coordinate.joint)),
          new JsonField("coefficient", JsonValue.Number(coordinate.coefficient))
        ])]))
      ])])));
    if (coupling.stiffness != 0.0) fields.push(new JsonField("stiffness",
      JsonValue.Number(nonNegative(coupling.stiffness, "coupling stiffness"))));
    if (coupling.dampingRatio != 0.0) fields.push(new JsonField("dampingRatio",
      JsonValue.Number(nonNegative(coupling.dampingRatio, "coupling damping ratio"))));
    if (coupling.backlash != 0.0) fields.push(new JsonField("backlash",
      JsonValue.Number(nonNegative(coupling.backlash, "coupling backlash"))));
    if (coupling.drag != 0.0) fields.push(new JsonField("drag",
      JsonValue.Number(nonNegative(coupling.drag, "coupling drag"))));
    if (coupling.assumptions.length > 0) fields.push(new JsonField("assumptions",
      encodeAssumptions(coupling.assumptions)));
    if (coupling.assumed.length > 0) fields.push(new JsonField("assumed", stringsJson(coupling.assumed)));
    return jsonObj(fields);
  }

  static function encodeActuator(value:Actuator):JsonValue {
    var fields:Array<JsonField> = [new JsonField("id", JsonValue.Text(value.id)),
      new JsonField("maxEffort", nullableNumberJson(value.maxEffort)),
      new JsonField("maxRate", nullableNumberJson(value.maxRate)),
      new JsonField("servoStiffness", JsonValue.Number(value.servoStiffness)),
      new JsonField("servoDamping", JsonValue.Number(value.servoDamping)),
      new JsonField("transmission", switch value.transmission {
        case SimpleTransmission(jointId, ratio, offset):
          jsonObj([
            new JsonField("kind", JsonValue.Text("simple")),
            new JsonField("jointId", JsonValue.Text(jointId)),
            new JsonField("ratio", JsonValue.Number(ratio)),
            new JsonField("offset", JsonValue.Number(offset))
          ]);
      })];
    if (value.positionLoopRate > 0) fields.push(new JsonField("positionLoopRate",
      JsonValue.Number(value.positionLoopRate)));
    if (value.speedLimiter != "") fields.push(new JsonField("speedLimiter", JsonValue.Text(value.speedLimiter)));
    if (value.encoder != "") fields.push(new JsonField("encoder", JsonValue.Text(value.encoder)));
    if (value.assumptions.length > 0) fields.push(new JsonField("assumptions", encodeAssumptions(value.assumptions)));
    if (value.assumed.length > 0) fields.push(new JsonField("assumed", stringsJson(value.assumed)));
    if (value.microsteps != null) fields.push(new JsonField("microsteps",
      JsonValue.Integer(Int64.ofInt(value.microsteps))));
    if (value.maxStepRate != null) fields.push(new JsonField("maxStepRate", JsonValue.Number(value.maxStepRate)));
    if (value.efficiency != 1.0) fields.push(new JsonField("efficiency", JsonValue.Number(value.efficiency)));
    if (value.processVelocity != null) {
      var process = value.processVelocity;
      fields.push(new JsonField("processVelocity", jsonObj([
        new JsonField("speedChannel", JsonValue.Text(process.speedChannel)),
        new JsonField("directionChannel", JsonValue.Text(process.directionChannel)),
        new JsonField("radiansPerSpeedUnit", JsonValue.Number(process.radiansPerSpeedUnit))
      ])));
    }
    // A bare stepper is its steps alone, as before drive kinds; anything with ratings gets a drive.
    var drive = value.drive;
    if (drive != null) {
      var stepper = drive.stepper();
      var servo = drive.servo();
      var pneumatic = drive.pneumatic();
      var hydraulic = drive.hydraulic();
      if (stepper != null) {
        fields.push(new JsonField("drive", jsonObj([
          new JsonField("kind", JsonValue.Text("stepper")),
          new JsonField("fullStepsPerRevolution", JsonValue.Number(stepper.fullStepsPerRevolution)),
          new JsonField("rotorInertia", JsonValue.Number(stepper.rotorInertia)),
          new JsonField("holdingTorque", JsonValue.Number(stepper.holdingTorque)),
          new JsonField("curve", floatsJson(stepper.curve.flatten()))
        ])));
      } else if (servo != null) {
        fields.push(new JsonField("drive", jsonObj([
          new JsonField("kind", JsonValue.Text("servo")),
          new JsonField("ratedTorque", JsonValue.Number(servo.ratedTorque)),
          new JsonField("peakTorque", JsonValue.Number(servo.peakTorqueValue)),
          new JsonField("ratedSpeed", JsonValue.Number(servo.ratedSpeed)),
          new JsonField("maxSpeed", JsonValue.Number(servo.maxSpeedValue)),
          new JsonField("rotorInertia", JsonValue.Number(servo.rotorInertia)),
          new JsonField("encoderCounts", JsonValue.Number(servo.encoderCounts)),
          new JsonField("curve", floatsJson(servo.curve.flatten()))
        ])));
      } else if (pneumatic != null) {
        var pneumaticFields:Array<JsonField> = [
          new JsonField("kind", JsonValue.Text("pneumatic")),
          new JsonField("bore", JsonValue.Number(pneumatic.bore)),
          new JsonField("rod", JsonValue.Number(pneumatic.rod)),
          new JsonField("stroke", JsonValue.Number(pneumatic.stroke)),
          new JsonField("ratedSpeed", JsonValue.Number(pneumatic.ratedSpeed)),
          new JsonField("pressurePa", JsonValue.Number(pneumatic.pressurePa)),
          new JsonField("supply", JsonValue.Text(pneumatic.supply)),
          new JsonField("channelA", JsonValue.Text(pneumatic.channelA)),
          new JsonField("channelB", nullableTextJson(pneumatic.channelB)),
          new JsonField("normallyToA", JsonValue.Bool(pneumatic.normallyToA)),
          new JsonField("extendSign", JsonValue.Number(pneumatic.extendSign)),
          new JsonField("loadHolding", JsonValue.Bool(pneumatic.loadHolding))
        ];
        fields.push(new JsonField("drive", jsonObj(pneumaticFields)));
      } else if (hydraulic != null) {
        var channelB = hydraulic.channelB;
        if (channelB == null) throw 'Hydraulic actuator ${value.id} has no return coil';
        var saved:HydraulicDriveRecord = {
          bore: hydraulic.bore,
          rod: hydraulic.rod,
          stroke: hydraulic.stroke,
          pressurePa: hydraulic.pressurePa,
          approachSpeed: hydraulic.approachSpeed,
          workingSpeed: hydraulic.workingSpeed,
          returnSpeed: hydraulic.returnSpeed,
          changePoint: hydraulic.changePoint,
          channelA: hydraulic.channelA,
          channelB: channelB,
          extendSign: hydraulic.extendSign,
          retractedPosition: hydraulic.retractedPosition,
          supply: hydraulic.supply
        };
        fields.push(new JsonField("drive", jsonObj([
          new JsonField("kind", JsonValue.Text("hydraulic")),
          new JsonField("parameters", Json.parse(JsonWire.encode(saved)).unwrap())
        ])));
      } else throw 'Actuator ${value.id} has an unsupported drive';
    }
    return jsonObj(fields);
  }

  static function readActuatorDrive(record:JsonObject):ActuatorDrive {
    if (text(record, "kind") == "hydraulic") {
      var saved:HydraulicDriveRecord =
        switch JsonWire.decode<HydraulicDriveRecord>(Json.print(required(record, "parameters"))) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
      return new HydraulicDrive(saved.bore,
        saved.rod,
        saved.stroke,
        saved.pressurePa,
        saved.supply != null ? saved.supply : "supply",
        saved.approachSpeed,
        saved.workingSpeed,
        saved.returnSpeed,
        saved.changePoint,
        saved.channelA,
        saved.channelB,
        saved.extendSign,
        saved.retractedPosition);
    }
    if (text(record, "kind") == "pneumatic") return new PneumaticDrive(number(record, "bore"),
      number(record, "rod"),
      number(record, "stroke"),
      number(record, "ratedSpeed"),
      number(record, "pressurePa"),
      record.has("supply") ? text(record, "supply") : "supply",
      text(record, "channelA"),
      optionalText(record, "channelB"),
      bool(record, "normallyToA"),
      number(record, "extendSign"),
      record.has("loadHolding") && bool(record, "loadHolding"));
    var curveValues = required(record, "curve").asList();
    if (curveValues == null) throw "Invalid RobotModel field curve";
    var curve = TorqueSpeedCurve.unflatten([for (entry in curveValues) {
      var n = entry.asNumber();
      if (n == null) throw "Invalid RobotModel field curve";
      finite(n, "curve");
    }]);
    return switch text(record, "kind") {
      case "stepper":
        new StepperDrive(number(record, "fullStepsPerRevolution"),
          nonNegative(number(record, "rotorInertia"), "drive rotorInertia"),
          nonNegative(number(record, "holdingTorque"), "drive holdingTorque"),
          curve);
      case "servo":
        new ServoDrive(number(record, "ratedTorque"),
          number(record, "peakTorque"),
          number(record, "ratedSpeed"),
          number(record, "maxSpeed"),
          nonNegative(number(record, "rotorInertia"), "drive rotorInertia"),
          nonNegative(number(record, "encoderCounts"), "drive encoderCounts"),
          curve);
      case kind:
        throw 'Unsupported actuator drive kind $kind';
    };
  }

  static function validateActuator(value:Actuator, joints:Map<String, Bool>):Void {
    if (value == null) throw "Robot actuator is null";
    nonNegative(value.servoStiffness, "actuator servoStiffness");
    nonNegative(value.servoDamping, "actuator servoDamping");
    if (!(value.efficiency > 0.0 && value.efficiency <= 1.0)) throw "Actuator efficiency must be in (0, 1]";
    nonNegative(value.fullStepsPerRevolution, "actuator fullStepsPerRevolution");
    if (value.fullStepsPerRevolution > 0 && (value.microsteps == null || value.maxStepRate
      == null)) throw 'Stepper actuator "${value.id}" requires microsteps and a driver step-rate ceiling';
    if (value.microsteps != null && (value.microsteps < 1
      || value.microsteps > 1024)) throw "Actuator microsteps must be an integer from 1 to 1024";
    if (value.maxStepRate != null && (!(value.maxStepRate > 0)
      || !Math.isFinite(value.maxStepRate))) throw "Actuator maxStepRate must be finite and positive";
    var drive = value.drive;
    if (drive != null && drive.stepper() == null
      && drive.servo() == null && drive.cylinder() == null) throw 'Actuator ${value.id} has an unsupported drive';
    requireText(value.id, "actuator ID");
    if (value.maxEffort != null) finite(value.maxEffort, "actuator maxEffort");
    if (value.maxRate != null) finite(value.maxRate, "actuator maxRate");
    if ((value.maxEffort != null && value.maxEffort < 0.0)
      || (value.maxRate != null && value.maxRate < 0.0)) throw "Actuator limits must be non-negative";
    if (value.transmission == null) throw "Actuator transmission is required";
    switch value.transmission {
      case SimpleTransmission(jointId, ratio, offset):
        if (!joints.exists(jointId)) throw 'Actuator ${value.id} references unknown joint $jointId';
        finite(ratio, "transmission ratio");
        finite(offset, "transmission offset");
        if (ratio == 0.0) throw "Transmission ratio must be nonzero";
    }
  }

  static function readActuator(value:JsonObject):Actuator {
    var transmission = requiredObject(value, "transmission");
    var parsed:Transmission = switch text(transmission, "kind") {
      case "simple":
        SimpleTransmission(text(transmission, "jointId"), number(transmission, "ratio"),
          number(transmission, "offset"));
      case kind:
        throw 'Unsupported transmission kind $kind';
    };
    var actuator = new Actuator(text(value, "id"),
      nullableNumber(value, "maxEffort"),
      nullableNumber(value, "maxRate"),
      parsed);
    if (value.has("positionLoopRate")) actuator.positionLoopRate = nonNegative(number(value, "positionLoopRate"),
      "actuator positionLoopRate");
    if (value.has("speedLimiter")) actuator.speedLimiter = text(value, "speedLimiter");
    actuator.servoStiffness = nonNegative(number(value, "servoStiffness"), "actuator servoStiffness");
    actuator.servoDamping = nonNegative(number(value, "servoDamping"), "actuator servoDamping");
    var driveField = value.field("drive");
    if (driveField != null && driveField != JsonValue.Null) actuator.drive = readActuatorDrive(requireObject(driveField,
      "drive"));
    var processField = value.field("processVelocity");
    if (processField != null && processField != JsonValue.Null) {
      var process = requireObject(processField, "processVelocity");
      actuator.processVelocity = new ProcessVelocityDrive(text(process, "speedChannel"),
        text(process, "directionChannel"),
        number(process, "radiansPerSpeedUnit"));
    }
    var encoderField = value.field("encoder");
    if (encoderField != null && encoderField != JsonValue.Null) actuator.encoder = text(value, "encoder");
    var efficiencyField = value.field("efficiency");
    if (efficiencyField != null && efficiencyField != JsonValue.Null) {
      actuator.efficiency = number(value, "efficiency");
      if (!(actuator.efficiency > 0.0 && actuator.efficiency <= 1.0)) throw "Actuator efficiency must be in (0, 1]";
    }
    if (value.has("microsteps")) {
      var microsteps = number(value, "microsteps");
      if (microsteps < 1 || microsteps > 1024
        || microsteps != Std.int(microsteps)) throw "Actuator microsteps must be an integer from 1 to 1024";
      actuator.microsteps = Std.int(microsteps);
    }
    if (value.has("maxStepRate")) {
      var rate = number(value, "maxStepRate");
      if (!(rate > 0) || !Math.isFinite(rate)) throw "Actuator maxStepRate must be finite and positive";
      actuator.maxStepRate = rate;
    }
    if (actuator.fullStepsPerRevolution > 0 && (actuator.microsteps == null || actuator.maxStepRate
      == null)) throw 'Stepper actuator "${actuator.id}" requires microsteps and a driver step-rate ceiling';
    actuator.assumed = readAssumed(value);
    actuator.assumptions = readAssumptions(value);
    return actuator;
  }

  static function collisionName(value:CollisionApproximation):String return switch value {
    case CollisionApproximation.None:
      "none";
    case CollisionApproximation.BoundsBox:
      "bounds-box";
    case _:
      throw "Unsupported RobotModel collision approximation";
  };

  static function readCollision(value:String):CollisionApproximation return switch value {
    case "none":
      CollisionApproximation.None;
    case "bounds-box":
      CollisionApproximation.BoundsBox;
    case _:
      throw 'Unsupported RobotModel collision approximation $value';
  };

  static function jointTypeName(value:JointType):String return switch value {
    case JointType.Fixed:
      "fixed";
    case JointType.Revolute:
      "revolute";
    case JointType.Continuous:
      "continuous";
    case JointType.Prismatic:
      "prismatic";
    case JointType.Floating:
      "floating";
    case _:
      throw "Unsupported RobotModel joint type";
  };

  static function readJointType(value:String):JointType return switch value {
    case "fixed":
      JointType.Fixed;
    case "revolute":
      JointType.Revolute;
    case "continuous":
      JointType.Continuous;
    case "prismatic":
      JointType.Prismatic;
    case "floating":
      JointType.Floating;
    case _:
      throw 'Unsupported RobotModel joint type $value';
  };

  static function jsonObj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  static function floatsJson(values:Array<Float>):JsonValue return JsonValue.List([for (value in values)
    JsonValue.Number(value)]);

  static function stringsJson(values:Array<String>):JsonValue return JsonValue.List([for (value in values)
    JsonValue.Text(value)]);

  static function nullableTextJson(value:Null<String>):JsonValue return value == null ? JsonValue.Null
    : JsonValue.Text(value);

  static function nullableNumberJson(value:Null<Float>):JsonValue return value == null ? JsonValue.Null
    : JsonValue.Number(value);

  static function encodeAssumptions(values:Array<robotkit.model.EngineeringAssumptions.QuantityAssumption>):JsonValue
    return JsonValue.List([for (value in values) jsonObj([
      new JsonField("quantity", JsonValue.Text(value.quantity)),
      new JsonField("label", JsonValue.Text(value.label))
    ])]);

  static function required(value:JsonObject, name:String):JsonValue {
    var result = value.field(name);
    if (result == null) throw 'Missing RobotModel field $name';
    return result;
  }

  static function requireObject(value:JsonValue, name:String):JsonObject {
    var result = value.asObject();
    if (result == null) throw 'Invalid RobotModel field $name';
    return result;
  }

  static function requiredObject(value:JsonObject, name:String):JsonObject {
    return requireObject(required(value, name), name);
  }

  static function includeScope(value:JsonObject, name:String):Null<String> {
    var field = value.field(name);
    if (field == null || field == JsonValue.Null) return null;
    var scope = field.asText();
    if (scope == null) throw 'Invalid RobotModel field $name';
    if (scope != "") for (segment in scope.split("/")) if (segment == ""
      || segment == "." || segment == "..") throw 'Invalid include scope "$scope"';
    return scope;
  }

  static function text(value:JsonObject, name:String):String {
    var result = required(value, name).asText();
    if (result == null) throw 'Invalid RobotModel field $name';
    requireText(result, name);
    return result;
  }

  /** Overtravel is written only when a joint has some, so models without it keep their bytes. */
  static function nullableNumber(value:JsonObject, name:String):Null<Float> {
    var field = required(value, name);
    return field == JsonValue.Null ? null : number(value, name);
  }

  static function encodeLimits(limits:JointLimits):JsonValue {
    var fields:Array<JsonField> = [
      new JsonField("lower", JsonValue.Number(limits.lower)),
      new JsonField("upper", JsonValue.Number(limits.upper)),
      new JsonField("velocity", nullableNumberJson(limits.velocity)),
      new JsonField("effort", nullableNumberJson(limits.effort)),
      new JsonField("maxAcceleration", nullableNumberJson(limits.maxAcceleration))
    ];
    if (limits.maxJerk != null) fields.push(new JsonField("jerk", jsonObj([
      new JsonField("maximum", JsonValue.Number(limits.requireJerk())),
      new JsonField("source", JsonValue.Text(limits.jerkSource))
    ])));
    if (limits.assumptions.length > 0) fields.push(new JsonField("assumptions", encodeAssumptions(limits.assumptions)));
    if (limits.velocityLimiter != "") fields.push(new JsonField("velocityLimiter",
      JsonValue.Text(limits.velocityLimiter)));
    if (limits.rackingTolerance > 0.0) fields.push(new JsonField("rackingTolerance",
      JsonValue.Number(limits.rackingTolerance)));
    if (limits.overtravel > 0.0) fields.push(new JsonField("overtravel", JsonValue.Number(limits.overtravel)));
    return jsonObj(fields);
  }

  static function optionalText(value:JsonObject, name:String):Null<String> {
    var raw = required(value, name);
    if (raw == JsonValue.Null) return null;
    var result = raw.asText();
    if (result == null) throw 'Invalid RobotModel field $name';
    return result;
  }

  static function number(value:JsonObject, name:String):Float {
    var result = required(value, name).asNumber();
    if (result == null) throw 'Invalid RobotModel field $name';
    return finite(result, name);
  }

  static function fieldNumberDefault(value:JsonObject, name:String, fallback:Float):Float return value.has(name)
    ? number(value, name) : fallback;

  static function optionalNumber(value:JsonObject, name:String):Null<Float> {
    var raw = required(value, name);
    if (raw == JsonValue.Null) return null;
    var result = raw.asNumber();
    if (result == null) throw 'Invalid RobotModel field $name';
    return finite(result, name);
  }

  static function nonNegative(value:Float, name:String):Float {
    if (!Math.isFinite(value) || value < 0.0) throw 'RobotModel field $name must be finite and non-negative';
    return value;
  }

  static function bool(value:JsonObject, name:String):Bool {
    var result = required(value, name).asBool();
    if (result == null) throw 'Invalid RobotModel field $name';
    return result;
  }

  static function fieldInt(value:JsonObject, name:String):Int {
    var result = value.int(name);
    if (result == null) {
      if (!value.has(name)) throw 'Missing RobotModel field $name';
      throw 'Invalid RobotModel field $name';
    }
    return result;
  }

  static function array(value:JsonObject, name:String):Array<JsonValue> {
    var result = required(value, name).asList();
    if (result == null) throw 'Invalid RobotModel field $name';
    return result;
  }

  static function vectorField(value:JsonObject, name:String, length:Int):Array<Float> {
    var values = array(value, name);
    if (values.length != length) throw 'RobotModel field $name must contain $length values';
    return [for (item in values) {
      var n = item.asNumber();
      if (n == null) throw 'Invalid RobotModel field $name';
      finite(n, name);
    }];
  }

  static function vector(values:Array<Float>, length:Int, name:String):Void {
    if (values == null || values.length != length) throw 'RobotModel $name must contain $length values';
    for (value in values) finite(value, name);
  }

  static function finite(value:Float, name:String):Float {
    if (!Math.isFinite(value)) throw 'RobotModel field $name must be finite';
    return value;
  }

  static function readAssumptions(value:JsonObject):Array<robotkit.model.EngineeringAssumptions.QuantityAssumption> {
    var result:Array<robotkit.model.EngineeringAssumptions.QuantityAssumption> = [];
    if (!value.has("assumptions")) return result;
    var rows = value.array("assumptions");
    if (rows == null) throw "Engineering assumptions must be an array";
    for (rawRow in rows) {
      var row = requireObject(rawRow, "assumptions");
      var quantity = text(row, "quantity"), label = text(row, "label");
      if (quantity == "" || label == "") throw "Engineering assumptions need a quantity and a label";
      robotkit.model.EngineeringAssumptions.add(result, quantity, label);
    }
    return result;
  }

  static function readAssumed(value:JsonObject):Array<String> {
    if (!value.has("assumed")) return [];
    return [for (item in array(value, "assumed")) {
      var label = item.asText();
      if (label == null) throw "Assumed input labels must be strings";
      requireText(label, "assumed input");
      label;
    }];
  }

  static function requireText(value:String, name:String):Void {
    if (value == null || StringTools.trim(value).length == 0) throw 'RobotModel field $name must not be empty';
  }

}
