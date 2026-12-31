package materia.machine.sim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.project.CanonicalJson;
import std.Observable;

import haxeon.ui.widgets.text.Text;

import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import materia.robot.model.CollisionApproximation;
import materia.robot.model.Frame;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Sensor;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.spatial.Degrees;
import materia.spatial.Quat;
import materia.spatial.Radians;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Editable RobotKit sensor model used by Materia's sensor panel. */
class SensorConfiguration implements Observable implements DocumentBoundState implements std.Disposable {
  /** Document session extension slot of the session's sensors. */
  public static final DOC_KEY = ExtensionKey<SensorConfiguration>("sim.sensor-configuration",
    raw -> raw as? SensorConfiguration);

  /** The sensors of an open session, which always has them. */
  @:borrowed public static function of(session:DocumentSessionSurface):SensorConfiguration
    return session.extensions.get(DOC_KEY) ?? throw Exception("The session has no sensor configuration");

  var active:materia.robot.model.RobotDefinition;
  public var model:RobotModel {
    get return active.model;
  }
  public var profile:materia.robot.profile.RobotProfile {
    get return active.profile;
  }
  public final document:EditorDocument;
  public private(set) var selectedIndex:Int = 0;
  public private(set) var robotId:String = "materia/robot";
  var nextId:Int = 1;
  var empty:Bool = false;
  final configurations:Map<String, JsonValue> = Map();
  final liveModels:Map<String, materia.robot.model.RobotDefinition> = Map();
  final selections:Map<String, Int> = Map();
  final nextIds:Map<String, Int> = Map();
  final positions:Map<String, Array<Float>> = Map();
  final rotations:Map<String, Array<Float>> = Map();
  final readOnlyRobots:Map<String, Bool> = Map();
  /** What loading had to repair, by robot. */
  final loadRepairs:Map<String, Array<String>> = Map();
  /**
   * The roll, pitch and yaw last entered for a mount, in degrees, with the rotation they gave. At a pitch of 90 degrees
   * many angles give one rotation, so the entered ones are kept while the mount still has that rotation.
   */
  final enteredAngles:Map<String, {rotation:Array<Float>, angles:Array<Float>}> = Map();

  public function new(?data:Any, ?sharedDocument:EditorDocument, empty:Bool = false) {
    document = sharedDocument ?? EditorDocument("sensors");
    active = materia.robot.model.RobotDefinition(RobotModel("Materia robot"), materia.robot.profile.RobotProfile());
    final base = model.addLink(Link("Base", "base"));
    model.addFrame(Frame("Base sensor mount", base, "base/sensors"));
    final dataObj = asObject(data);
    if (dataObj == null && empty) {
      this.empty = true;
      selectedIndex = -1;
    } else if (dataObj == null) {
      addDirect("lidar");
    } else if (dataObj.has("robots")) {
      final loaded = requiredArray(dataObj, "robots");
      if (loaded.length == 0) {
        this.empty = true;
        selectedIndex = -1;
      }
      for (entry in loaded) {
        final record = entry.asObject();
        if (record == null) throw "Invalid robot sensor configuration";
        final id = requiredString(record, "robotId");
        if (configurations.exists(id)) throw "Duplicate robot sensor configuration";
        configurations.set(id, entry);
      }
      if (!this.empty) {
        final selected = requiredString(dataObj, "selectedRobotId");
        final record = configurations.get(selected);
        if (record == null) throw "Selected robot has no sensor configuration";
        loadRobot(record);
      }
    } else {
      loadRobot(JsonValue.Object(dataObj));
    }
    if (!this.empty) {
      configurations.set(robotId, singleRecord());
      liveModels.set(robotId, active);
      selections.set(robotId, selectedIndex);
    }
    if (sharedDocument == null) document.markSaved();
  }

  public function selected():Null<Sensor> return (selectedIndex < 0
    || selectedIndex >= model.sensors.length) ? null : model.sensors[selectedIndex];
  public function select(index:Int):Bool {
    if (index < 0 || index >= model.sensors.length || index == selectedIndex) return false;
    selectedIndex = index;
    return true;
  }
  /** Shows a robot that already has a configuration. Unlike `selectRobot`, it never edits the document. */
  public function showRobot(id:String):Bool {
    if (id == robotId || !configuredRobotIds().contains(id)) return false;
    activate(id, configurations.get(id));
    return true;
  }
  /** Adds a robot configuration under the first ID that neither this document nor `taken` uses. */
  public function addRobotConfiguration(taken:Array<String>):Bool {
    final used = configuredRobotIds().concat(taken);
    var id = "materia/robot";
    var suffix = 2;
    while (used.contains(id)) id = "materia/robot-" + suffix++;
    return selectRobot(id);
  }
  /** Selects a robot, adding a configuration for it when it has none. */
  public function selectRobot(id:String):Bool {
    if (id == null || id.trim() == "" || (id == robotId && !empty)) return false;
    if (readOnlyRobots.exists(id) && !configurations.exists(id) && !liveModels.exists(id)) return false;
    if (empty) {
      final previousId = robotId;
      final previousDefinition = active;
      final previousSelection = selectedIndex;
      document.apply(EditOperation("Add robot configuration", () -> {
        empty = false;
        createDefault(id);
      }, () -> {
        configurations.remove(id);
        liveModels.remove(id);
        selections.remove(id);
        nextIds.remove(id);
        positions.remove(id);
        rotations.remove(id);
        robotId = previousId;
        active = previousDefinition;
        selectedIndex = previousSelection;
        empty = true;
      }));
      return true;
    }
    captureCurrent();
    final nextRecord = configurations.get(id);
    if (nextRecord == null) {
      final previousId = robotId;
      document.apply(EditOperation("Add robot configuration", () -> {
        final activeId = robotId;
        createDefault(id);
        if (activeId != previousId && activeId != id) activate(activeId, configurations.get(activeId));
      }, () -> {
        final activeId = robotId;
        configurations.remove(id);
        liveModels.remove(id);
        selections.remove(id);
        nextIds.remove(id);
        positions.remove(id);
        rotations.remove(id);
        if (activeId == id) activate(previousId, configurations.get(previousId));
      }));
      return true;
    }
    activate(id, nextRecord);
    return true;
  }
  public function configuredRobotIds():Array<String> {
    if (empty) return [];
    captureCurrent();
    final result = [for (id in configurations.keys()) id];
    for (id in liveModels.keys()) {
      if (!result.contains(id)) result.push(id);
    }
    std.Comparison.sort(result);
    return result;
  }
  public function setReadOnlyRobots(ids:Array<String>):Void {
    readOnlyRobots.clear();
    for (id in ids) readOnlyRobots.set(id, true);
  }
  public function removeRobotConfiguration(id:String):Bool {
    captureCurrent();
    if (!configurations.exists(id) || configuredRobotIds().length <= 1) return false;
    final record = configurations.get(id);
    if (record == null) return false;
    final savedRecord = record;
    final live = liveModels.get(id);
    final selection = selections.get(id);
    final savedNextId = nextIds.get(id);
    final position = robotPosition(id);
    final rotation = robotRotation(id);
    final fallback = [for (candidate in configuredRobotIds()) if (candidate != id) candidate][0];
    document.apply(EditOperation("Remove robot configuration", () -> {
      configurations.remove(id);
      liveModels.remove(id);
      selections.remove(id);
      nextIds.remove(id);
      positions.remove(id);
      rotations.remove(id);
      if (robotId == id) activate(fallback, configurations.get(fallback));
    }, () -> {
      configurations.set(id, savedRecord);
      final savedLive = live;
      if (savedLive != null) liveModels.set(id, savedLive);
      final savedSelection = selection;
      if (savedSelection != null) selections.set(id, savedSelection);
      final nextId = savedNextId;
      if (nextId != null) nextIds.set(id, nextId);
      positions.set(id, position.copy());
      rotations.set(id, rotation.copy());
    }));
    return true;
  }
  public function isEditable():Bool return !readOnlyRobots.exists(robotId);
  public function add(kind:String):Sensor {
    ensureEditable();
    final owner = model;
    final ownerDefinition = active;
    final ownerId = robotId;
    final sensor = createSensor(kind);
    final previous = selectedIndex;
    document.apply(EditOperation("Add " + kind + " sensor", () -> {
      if (empty) {
        empty = false;
        configurations.set(ownerId, singleRecord());
        liveModels.set(ownerId, ownerDefinition);
      }
      if (!owner.sensors.contains(sensor)) owner.addSensor(sensor);
      if (robotId == ownerId) selectedIndex = owner.sensors.indexOf(sensor);
    }, () -> {
      owner.sensors.remove(sensor);
      if (owner.sensors.length == 0 && configurations.get(ownerId) != null && configuredRobotIds().length == 1) {
        configurations.remove(ownerId);
        liveModels.remove(ownerId);
        empty = true;
      }
      if (robotId == ownerId) selectedIndex = previous;
    }));
    return sensor;
  }
  public function removeSelected():Bool {
    ensureEditable();
    if (model.sensors.length == 0) return false;
    final owner = model;
    final ownerId = robotId;
    final index = selectedIndex;
    final sensor = owner.sensors[index];
    document.apply(EditOperation("Remove sensor", () -> {
      owner.sensors.remove(sensor);
      if (robotId == ownerId) {
        selectedIndex = owner.sensors.length == 0 ? -1 : Math.min(index,
          owner.sensors.length - 1).toInt();
      }
    }, () -> {
      owner.sensors.insert(index, sensor);
      if (robotId == ownerId) selectedIndex = index;
    }));
    return true;
  }

  function createSensor(kind:String):Sensor {
    if (kind != "lidar"
      && kind != "imu" && kind != "joint_encoder" && kind != "camera") {
      throw "Unsupported sensor kind";
    }
    // A renamed sensor may already have the next default name.
    while (nameTaken(model, kind + " " + nextId, null)) nextId++;
    final sensor = Sensor(kind + " " + nextId, kind, 0.0, "sensor/" + nextId++);
    sensor.frame = model.frames[0];
    return sensor;
  }
  function addDirect(kind:String):Sensor {
    final sensor = createSensor(kind);
    model.addSensor(sensor);
    selectedIndex = model.sensors.length - 1;
    return sensor;
  }

  public function records():JsonValue {
    final values = robotRecords();
    return JsonValue.Object(JsonObject.of([
      JsonField("selectedRobotId", JsonValue.Text(robotId)),
      JsonField("robots", JsonValue.List(values))
    ]));
  }
  public function robotRecords():Array<JsonValue> {
    captureCurrent();
    for (id => live in liveModels) configurations.set(id, singleRecordFor(id, live));
    return [for (id in configuredRobotIds()) configurations.get(id) ?? throw 'Robot "$id" has no configuration'];
  }
  public function robotModels():Array<{
    id:String,
    model:RobotModel,
    profile:materia.robot.profile.RobotProfile,
    position:Array<Float>,
    rotation:Array<Float>
  }> {
    if (empty) return [];
    captureCurrent();
    final selected = robotId;
    final result:Array<{
      id:String,
      model:RobotModel,
      profile:materia.robot.profile.RobotProfile,
      position:Array<Float>,
      rotation:Array<Float>
    }> = [];
    for (id in configuredRobotIds()) {
      var live = liveModels.get(id);
      if (live == null) {
        try loadRobot(configurations.get(id)) catch (error:Exception) {
          activate(selected, configurations.get(selected));
          throw error;
        }
        live = liveModels.get(id);
      }
      if (live == null) throw 'Robot "$id" has no editable model';
      result.push({
        id: id,
        model: live.model,
        profile: live.profile,
        position: robotPosition(id),
        rotation: robotRotation(id)
      });
    }
    activate(selected, configurations.get(selected));
    return result;
  }
  function singleRecord():JsonValue return singleRecordFor(robotId, active);
  function singleRecordFor(id:String, value:materia.robot.model.RobotDefinition):JsonValue
    return CanonicalJson.toJsonValue({
      schemaVersion: 1,
      robotId: id,
      model: CanonicalJson.parseJsonValue(RobotModelCodec.encode(value.model).toString()),
      profile: materia.robot.profile.RobotProfileCodec.toRecord(value.profile),
      pose: {position: robotPosition(id), rotation: robotRotation(id)}
    });

  function captureCurrent():Void {
    if (empty) return;
    configurations.set(robotId, singleRecord());
    liveModels.set(robotId, active);
    selections.set(robotId, selectedIndex);
    nextIds.set(robotId, nextId);
  }
  function activate(id:String, record:Null<JsonValue>):Void {
    final live = liveModels.get(id);
    if (live == null) {
      loadRobot(record);
    }
    else {
      robotId = id;
      active = live;
      final selected = selections.get(id);
      selectedIndex = selected ?? 0;
      final savedNextId = nextIds.get(id);
      nextId = savedNextId ?? 1;
    }
  }
  function createDefault(id:String):Void {
    robotId = id;
    active = materia.robot.model.RobotDefinition(RobotModel("Materia robot"), materia.robot.profile.RobotProfile());
    final base = model.addLink(Link("Base", "base"));
    model.addFrame(Frame("Base sensor mount", base, "base/sensors"));
    nextId = 1;
    addDirect("lidar");
    captureCurrent();
  }

  public function robotPosition(id:String):Array<Float> {
    final value = positions.get(id);
    return value?.copy() ?? [0.0, 0.0, 0.0];
  }
  public function robotRotation(id:String):Array<Float> {
    final value = rotations.get(id);
    return value?.copy() ?? [0.0, 0.0, 0.0, 1.0];
  }
  public function setRobotPose(id:String, position:Array<Float>, rotation:Array<Float>):Bool {
    ensureEditableRobot(id);
    final nextPosition = checkedVector(position, "robot pose position", 3);
    final nextRotation = checkedVector(rotation, "robot pose rotation", 4);
    var norm = 0.0;
    for (value in nextRotation) norm += value * value;
    if (Math.abs(norm - 1.0) > 0.000001) throw "Robot pose rotation must be a unit quaternion";
    final beforePosition = robotPosition(id);
    final beforeRotation = robotRotation(id);
    if (equalVector(beforePosition, nextPosition) && equalVector(beforeRotation, nextRotation)) return false;
    return document.apply(EditOperation("Move robot " + id, () -> {
      positions.set(id, nextPosition.copy());
      rotations.set(id, nextRotation.copy());
    }, () -> {
      positions.set(id, beforePosition.copy());
      rotations.set(id, beforeRotation.copy());
    }));
  }

  static function asObject(value:Null<Any>):Null<JsonObject> {
    if (value == null) return null;
    if (value is JsonObject) return value;
    if (value is JsonValue) return value.asObject();
    return CanonicalJson.toJsonValue(value).asObject();
  }

  function loadRobot(data:Null<JsonValue>):Void {
    final obj = data?.asObject();
    if (obj == null) throw "Invalid robot authoring record";
    final loadedId = requiredString(obj, "robotId");
    if (obj.int("schemaVersion") != 1) throw "Unsupported robot authoring schema version";
    final modelField = obj.field("model");
    if (modelField == null) throw "Invalid sensor document field model";
    final profileField = obj.field("profile");
    final loaded = materia.robot.model.RobotDefinition(RobotModelCodec.decode(std.bytes.Bytes
      .ofString(Json.print(modelField))),
      materia.robot.profile.RobotProfileCodec.fromJson(profileField));
    final pose = obj.object("pose");
    if (pose == null) throw "Invalid sensor document field pose";
    final loadedPosition = vector(pose, "position", 3);
    final loadedRotation = vector(pose, "rotation", 4);
    var poseNorm = 0.0;
    for (value in loadedRotation) poseNorm += value * value;
    if (Math.abs(poseNorm - 1.0) > 0.000001) throw "Robot pose rotation must be a unit quaternion";
    // Nothing below throws, so a refused record leaves the selected robot as it was.
    robotId = loadedId;
    active = loaded;
    repairMounts();
    positions.set(robotId, loadedPosition);
    rotations.set(robotId, loadedRotation);
    selectedIndex = model.sensors.length == 0 ? -1 : 0;
    nextId = 1;
    for (sensor in model.sensors) {
      final suffix = (switch Int.parse((sensor.id.splitOnceLast("/")?.after ?? sensor.id).trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (suffix != null && suffix >= nextId) nextId = suffix + 1;
    }
    // An invalid sensor does not cost the user the scene: `diagnostics` reports it, and a simulation refuses it.
    liveModels.set(robotId, active);
    selections.set(robotId, selectedIndex);
    nextIds.set(robotId, nextId);
  }

  /** Gives every mount of the loaded robot a unit rotation, noting the ones that had none. */
  function repairMounts():Void {
    final repairs:Array<String> = [];
    for (frame in model.frames) {
      var norm = 0.0;
      for (value in frame.rotation) norm += value * value;
      if (Math.abs(norm - 1.0) <= 1e-9) continue;
      final unit = unitRotation(frame.rotation);
      frame.rotation = unit ?? [0.0, 0.0, 0.0, 1.0];
      if (unit == null) repairs.push('Mount "${frame.name}" had no valid rotation when opened; it was reset');
      else if (Math.abs(norm - 1.0) > 1e-3)
        repairs.push('Mount "${frame.name}" had a rotation of the wrong length when opened; it was normalized');
    }
    if (repairs.length > 0) loadRepairs.set(robotId, repairs);
    else loadRepairs.remove(robotId);
  }
  /** What opening the selected robot had to repair, for the panel to report. */
  public function repairs():Array<String> {
    final found = loadRepairs.get(robotId);
    return found == null || empty ? [] : found.copy();
  }

  /** `rotation` at unit length, or null when it has no direction to keep. */
  public static function unitRotation(rotation:Array<Float>):Null<Array<Float>> {
    if (rotation == null || rotation.length != 4) return null;
    var norm = 0.0;
    for (value in rotation) norm += value * value;
    if (!Math.isFinite(norm) || norm < 1e-12) return null;
    final length = Math.sqrt(norm);
    return [for (value in rotation) value / length];
  }

  /** Roll about X, pitch about Y and yaw about Z, in degrees, of the unit quaternion `rotation` (x, y, z, w). */
  public static function rollPitchYawDegrees(rotation:Array<Float>):Array<Float> {
    final quat = Quat.fromArray(rotation);
    final sinPitch = 2.0 * (quat.w * quat.y - quat.z * quat.x);
    // Straight up or down, roll and yaw turn about the same axis: all of the turn is given to yaw.
    if (Math.abs(sinPitch) > 1.0 - 1e-12) {
      final up = sinPitch > 0.0;
      var yaw = (up ? -2.0 : 2.0) * Math.atan2(quat.x, quat.w);
      if (yaw > Math.PI) yaw -= Math.PI * 2.0;
      else if (yaw < -Math.PI) yaw += Math.PI * 2.0;
      return [0.0, up ? 90.0 : -90.0, shownDegrees(yaw)];
    }
    final angles = quat.toRollPitchYaw();
    return [shownDegrees(angles.roll), shownDegrees(angles.pitch), shownDegrees(angles.yaw)];
  }

  /** The unit quaternion (x, y, z, w) of a roll, pitch and yaw in degrees. */
  public static function rotationFromDegrees(angles:Array<Float>):Array<Float>
    return Quat.fromRollPitchYaw(radians(angles[0]), radians(angles[1]), radians(angles[2])).normalized().toArray();

  static function radians(degrees:Float):Float return Degrees.of(degrees).toRadians().value;

  /** `value` in degrees without the conversion's rounding error, so that a quarter turn reads as 90. */
  static function shownDegrees(value:Float):Float
    return Math.fround(Radians.of(value).toDegrees().value * 1e9) / 1e9;

  static function nameTaken(owner:RobotModel, name:String, except:Null<Sensor>):Bool {
    for (sensor in owner.sensors) {
      if (sensor != except && sensor.name == name) return true;
    }
    return false;
  }

  static function requiredArray(value:JsonObject, name:String):Array<JsonValue> {
    final field = value.array(name);
    if (field == null) throw 'Invalid sensor document field $name';
    return field;
  }
  static function requiredString(value:JsonObject, name:String):String {
    final field = value.string(name);
    if (field == null || field.trim() == "") throw 'Invalid sensor document field $name';
    return field;
  }
  static function vector(value:JsonObject, name:String, count:Int):Array<Float> {
    final items = requiredArray(value, name);
    if (items.length != count) throw 'Invalid sensor document vector $name';
    final result:Array<Float> = [];
    for (item in items) {
      final number = item.asNumber();
      if (number == null) throw 'Invalid sensor document vector $name';
      if (!Math.isFinite(number)) throw 'Non-finite sensor document vector $name';
      result.push(number);
    }
    return result;
  }
  static function checkedVector(value:Array<Float>, name:String, count:Int):Array<Float> {
    if (value == null || value.length != count) throw 'Invalid $name';
    final result:Array<Float> = [];
    for (item in value) {
      if (!Math.isFinite(item)) throw 'Invalid $name';
      result.push(item);
    }
    return result;
  }
  static function equalVector(left:Array<Float>, right:Array<Float>):Bool {
    for (index in 0...left.length) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  public function bind(session:DocumentSessionSurface):Void session.extensions.set(DOC_KEY, this);

  public function dispose():Void {}
  public function context():CommandContext {
    final sensor = selected();
    return CommandContext(document, sensor == null ? [] : [sensor.id], "sensor-panel", null, "sensor-editor");
  }
  public function diagnostics():Array<materia.robot.runtime.RobotCompileDiagnostic> return RobotRuntimeCompiler.validate(model,
    profile);

  public function properties():Array<PropertyDescriptor> {
    if (!isEditable()) return [];
    final selectedSensor = selected();
    if (selectedSensor == null) return [];
    final sensor = selectedSensor;
    final owner = model;
    final result:Array<PropertyDescriptor> = [];
    result.push(text(sensor, "name", "Name", () -> sensor.name, value -> sensor.name = value,
      value -> nameTaken(owner, value, sensor) ? 'Another sensor is already named "$value"' : null));
    result.push(readonlyText(sensor, "kind", "Kind", sensor.kind));
    // Nothing images a camera added here, so rate and noise would promise data that never comes.
    final mountOnly = isMountOnly(sensor);
    if (mountOnly) result.push(readonlyText(sensor, "output", "Output", "None (mount only)"));
    else result.push(number(sensor, {
      id: "rate",
      label: "Update rate",
      read: () -> sensor.updateRate,
      write: value -> sensor.updateRate = value,
      min: 0.0,
      max: 10000.0,
      unit: "Hz",
      step: 0.1,
      description: "0 Hz measures at every simulation step"
    }));
    if (sensor.kind == "lidar") {
      result.push(integer(sensor, {
        id: "rays",
        label: "Ray count",
        read: () -> sensor.rayCount,
        write: value -> sensor.rayCount = value,
        min: 1,
        max: 360,
        slider: true
      }));
      result.push(number(sensor, {
        id: "range",
        label: "Maximum range",
        read: () -> sensor.maxRange,
        write: value -> sensor.maxRange = value,
        min: 0.000001,
        max: 1000000.0,
        unit: "m",
        step: 0.1
      }));
      result.push(scanAngle(sensor, "start-angle", "Start angle", () -> sensor.startAngleRadians,
        value -> sensor.startAngleRadians = value, -360.0, "Direction of the first ray, from the sensor's X axis"));
      result.push(scanAngle(sensor, "field-of-view", "Field of view", () -> sensor.fieldOfViewRadians,
        value -> sensor.fieldOfViewRadians = value, 0.0, null));
    }
    if (!mountOnly) {
      result.push(number(sensor, {
        id: "noise",
        label: "Noise σ",
        read: () -> sensor.noiseStddev,
        write: value -> sensor.noiseStddev = value,
        min: 0.0,
        max: 1000000.0,
        unit: noiseUnit(sensor.kind),
        step: 0.001,
        description: sensor.kind == "imu" ? "Standard deviation, in rad/s for turning and m/s² for acceleration"
          : "Standard deviation of each measured value"
      }));
    }
    if (!mountOnly) {
      result.push(integer(sensor, {
        id: "seed",
        label: "Noise seed",
        read: () -> sensor.noiseSeed,
        write: value -> sensor.noiseSeed = value,
        min: 0,
        max: 2147483647,
        slider: false
      }));
    }
    result.push(mountChoice(owner,
      sensor,
      "mount-mode",
      "Mount ownership",
      () -> mountMode(owner, sensor),
      value -> mountModeFrame(owner, sensor, value),
      [PropertyOption("shared", "Shared frame"), PropertyOption("independent", "Independent frame")]));
    result.push(sharedWith(owner, sensor));
    result.push(mountChoice(owner,
      sensor,
      "link",
      "Mounted link",
      () -> sensorLink(owner, sensor).id,
      value -> sensorLinkFrame(owner, sensor, value),
      [for (link in owner.links) PropertyOption(link.id, link.name)]));
    // A mount change gives the sensor another frame, so these rows look it up at every read and write.
    for (axis in 0...3) {
      result.push(number(sensor, {id: "position-" + ["x", "y", "z"][axis],
        label: "Mount " + ["X", "Y", "Z"][axis],
        read: () -> {
          final frame = sensor.frame;
          return frame == null ? 0.0 : frame.position[axis];
        },
          write: value -> mountFrame(sensor).position[axis] = value,
          min: -1000000.0,
          max: 1000000.0,
          unit: "m",
          step: 0.01}));
    }
    for (axis in 0...3) result.push(mountAngle(sensor, axis));
    return result;
  }

  /** Whether the sensor only marks a place: simulated cameras come from a project's declared cameras. */
  public static function isMountOnly(sensor:Sensor):Bool return sensor.kind == "camera";

  static function mountFrame(sensor:Sensor):Frame {
    final frame = sensor.frame;
    if (frame == null) throw "Choose a mount for this sensor first";
    return frame;
  }

  static function noiseUnit(kind:String):Null<String> return switch kind {
    case "lidar": "m";
    default: null;
  };

  /** Which other sensors a mount edit moves too. */
  function sharedWith(owner:RobotModel, sensor:Sensor):PropertyDescriptor {
    final options = settings("Mount", null, null, null, 1);
    options.readOnly = true;
    return PropertyDescriptor(sensor.id + ":shared-with", "Moves with", PropertyType.Text, () -> {
      final _ = document.revision;
      final frame = sensor.frame;
      final others = frame == null ? [] : [
        for (other in owner.sensors) if (other != sensor && other.frame == frame) other.name
      ];
      return PropertyValue.Text(others.length == 0 ? "No other sensor" : others.join(", "));
    }, (_, _) -> {}, options);
  }

  /** The mount's roll, pitch and yaw in degrees: as entered, or else as its stored rotation gives them. */
  function mountAngles(key:String, frame:Null<Frame>):Array<Float> {
    if (frame == null) return [0.0, 0.0, 0.0];
    final entered = enteredAngles.get(key);
    return entered != null && equalVector(entered.rotation, frame.rotation) ? entered.angles.copy()
      : rollPitchYawDegrees(frame.rotation);
  }

  /** One angle of the mount's rotation. The three are edited apart, but stored as one unit quaternion. */
  function mountAngle(sensor:Sensor, axis:Int):PropertyDescriptor {
    final label = ["Roll", "Pitch", "Yaw"][axis];
    final id = ["roll", "pitch", "yaw"][axis];
    // Another robot may be selected when the edit is undone.
    final robot = robotId;
    function keyOf(frame:Null<Frame>):String return robot + "|" + (frame?.id ?? "");
    final limit = axis == 1 ? 90.0 : 180.0;
    final options = settings("Mount", -limit, limit, "°", 1.0);
    options.description = [
      "Turn about the link's X axis, applied first",
      "Turn about the link's Y axis, applied second",
      "Turn about the link's Z axis, applied last"
    ][axis];
    options.commit = (_, value, coalesceKey) -> {
      final frame = mountFrame(sensor);
      final key = keyOf(frame);
      final before = frame.rotation.copy();
      final beforeEntered = enteredAngles.get(key);
      final angles = mountAngles(key, frame);
      angles[axis] = floatValue(value);
      return recordValues("Set mount " + label.toLowerCase(),
        coalesceKey ?? 'property:${sensor.id}:$id', angles, next -> {
          final rotation = rotationFromDegrees(next);
          enteredAngles.set(key, {rotation: rotation.copy(), angles: next.copy()});
          frame.rotation = rotation;
        }, () -> {
        frame.rotation = before.copy();
        final entered = beforeEntered;
        if (entered == null) enteredAngles.remove(key);
        else enteredAngles.set(key, entered);
      });
    };
    return PropertyDescriptor(sensor.id + ":" + id, label, PropertyType.Float, () -> {
      // An edit of the mount, or a change to another one, also changes this row.
      final _ = document.revision;
      return PropertyValue.Float(mountAngles(keyOf(sensor.frame), sensor.frame)[axis]);
    }, (_, _) -> throw "Rotation edits go through their committer", options);
  }

  /** A scan angle, stored in radians and edited in degrees up to a full turn. Undo restores the stored value exactly. */
  function scanAngle(sensor:Sensor, id:String, label:String, read:() -> Float, write:(Float) -> Void,
      minimum:Float, description:Null<String>):PropertyDescriptor {
    final options = settings("Acquisition", minimum, 360.0, "°", 1.0);
    options.description = description;
    if (minimum == 0.0) options.validator = (_, value) -> floatValue(value) > 0.0 ? null : '$label must be above 0°';
    options.commit = (_, value, coalesceKey) -> {
      final before = read();
      return recordValues("Set " + label, coalesceKey ?? 'property:${sensor.id}:$id',
        [floatValue(value)], next -> write(Math.min(radians(next[0]), Math.PI * 2.0)), () -> write(before));
    };
    return PropertyDescriptor(sensor.id + ":" + id, label, PropertyType.Float, () -> {
      final _ = document.revision;
      return PropertyValue.Float(shownDegrees(read()));
    }, (_, _) -> throw "Angle edits go through their committer", options);
  }

  /** Applies `values` through the history. Edits with one `key` merge, as during a slider drag. */
  function recordValues(label:String, key:String, values:Array<Float>, apply:(Array<Float>) -> Void,
      restore:() -> Void):PropertyEditResult {
    var latest = values;
    final applied = document.apply(EditOperation(label, () -> apply(latest), restore, key, next -> {
      final merged:Null<Array<Float>> = next.mergeData;
      if (merged == null) return false;
      latest = merged;
      return true;
    }, values));
    return applied ? PropertyEditResult.Applied : PropertyEditResult.Rejected("The edit could not be recorded");
  }
  static function floatValue(value:PropertyValue):Float return switch value {
    case Float(next): next;
    case Int(next): next;
    default: throw "Numeric sensor value required";
  };

  function sensorLink(owner:RobotModel,
      sensor:Sensor):Link return sensor.frame?.link ?? owner.links[0];
  function mountMode(owner:RobotModel, sensor:Sensor):String {
    final frame = sensor.frame;
    if (frame == null) return "independent";
    var users = 0;
    for (candidate in owner.sensors) {
      if (candidate.frame == frame) users++;
    }
    return users > 1 || frame == owner.frames[0] || isSharedMount(frame) ? "shared" : "independent";
  }
  /** Whether a link's sensors share `frame` by its name, also while only one of them does. */
  static function isSharedMount(frame:Frame):Bool return frame.id.contains("shared");

  /** The frame a mount choice gives the sensor: one of the model's, or a new one that the edit adds. */
  function mountModeFrame(owner:RobotModel, sensor:Sensor, mode:String):Frame {
    final link = sensorLink(owner, sensor);
    if (mode == "independent") return independentFrame(owner, sensor, link);
    if (mode != "shared") throw "Unknown sensor mount ownership";
    for (frame in owner.frames) {
      if (frame.link == link && isSharedMount(frame)) return frame;
    }
    if (owner.frames[0].link == link) return owner.frames[0];
    return Frame(link.name + " shared sensor mount", link, link.id + "/sensors/shared");
  }
  function sensorLinkFrame(owner:RobotModel, sensor:Sensor, linkId:String):Frame {
    for (link in owner.links) {
      if (link.id == linkId) return independentFrame(owner, sensor, link);
    }
    throw "Unknown sensor link";
  }

  /** The sensor's own frame on `link`: the one it had there before, or a new one at its present pose. */
  static function independentFrame(owner:RobotModel, sensor:Sensor, link:Link):Frame {
    final ownId = sensor.id + "/mount";
    final linkedId = ownId + "/" + link.id;
    for (id in [linkedId, ownId]) {
      for (frame in owner.frames) {
        if (frame.id == id && frame.link == link
          && !usedByAnother(owner, sensor, frame)) {
          return frame;
        }
      }
    }
    var frameId = linkedId;
    var suffix = 2;
    while (hasFrame(owner, frameId)) frameId = linkedId + "-" + suffix++;
    final frame = Frame(sensor.name + " mount", link, frameId);
    final source = sensor.frame;
    if (source != null) {
      frame.position = source.position.copy();
      frame.rotation = source.rotation.copy();
    }
    return frame;
  }
  static function usedByAnother(owner:RobotModel, sensor:Sensor, frame:Frame):Bool {
    for (other in owner.sensors) {
      if (other != sensor && other.frame == frame) return true;
    }
    return false;
  }
  static function hasFrame(owner:RobotModel, id:String):Bool {
    for (frame in owner.frames) {
      if (frame.id == id) return true;
    }
    return false;
  }

  static function settings(category:String,
      min:Null<Float>, max:Null<Float>, unit:Null<String>, step:Float):PropertyDescriptorOptions {
    final value = PropertyDescriptorOptions {
      category,
      minimum = min,
      maximum = max,
      unit,
      step
    };
    return value;
  }
  function ensureEditable():Void if (!isEditable()) throw 'Remote robot "$robotId" is read-only';
  function ensureEditableRobot(id:String):Void {
    if (readOnlyRobots.exists(id)) throw 'Remote robot "$id" is read-only';
    if (id != robotId && !configurations.exists(id) && !liveModels.exists(id)) throw 'Unknown robot "$id"';
  }
  /**
   * A typed number. The limits only refuse impossible values and are far apart, so the row has no slider: the inspector
   * draws one for a descriptor that gives both of its bounds.
   */
  function number(sensor:Sensor, spec:{final id:String;
  final label:String;
  final read:() -> Float;
  final write:(Float) -> Void;
  final min:Float;
  final max:Float;
  final unit:Null<String>;
  final step:Float;
  ?description:String}):PropertyDescriptor {
    final id = spec.id;
    final label = spec.label;
    final min = spec.min;
    final max = spec.max;
    final unit = spec.unit;
    final options = settings(id.startsWith("position") ? "Mount" : "Acquisition", null, null, unit, spec.step);
    options.description = spec.description;
    options.validator = (_, value) -> {
      final next = floatValue(value);
      final suffix = unit == null ? "" : " " + unit;
      return if (next < min) '$label must be at least $min$suffix' else if (next > max)
        '$label must be at most $max$suffix' else null;
    };
    return PropertyDescriptor(sensor.id + ":" + id, label, PropertyType.Float, () -> {
      // A mount change moves the sensor to another frame, whose values the row then shows.
      final _ = document.revision;
      return PropertyValue.Float(spec.read());
    }, (_, value) -> spec.write(floatValue(value)), options);
  }
  static function integer(sensor:Sensor, spec:{final id:String;
  final label:String;
  final read:() -> Int;
  final write:(Int) -> Void;
  final min:Int;
  final max:Int;
  final slider:Bool;
  }):PropertyDescriptor {
    final options = settings("Acquisition", spec.min, spec.slider ? spec.max : null, null, 1);
    return PropertyDescriptor(sensor.id + ":" + spec.id, spec.label, PropertyType.Int,
      () -> PropertyValue.Int(spec.read()), (_, value) -> switch value {
        case Int(next):
          spec.write(next);
        default:
          throw "Integer sensor value required";
      }, options);
  }
  /**
   * A mount choice. Undo gives back the very frame the sensor had, and takes away a frame the choice added, so that
   * choosing again starts from the sensor's pose then.
   */
  function mountChoice(owner:RobotModel,
      sensor:Sensor,
      id:String,
      label:String,
      read:() -> String,
      choose:(String) -> Frame,
      choices:Array<PropertyOption>):PropertyDescriptor {
    final options = settings("Mount", null, null, null, 1);
    options.options = choices;
    options.commit = (_, value, _) -> {
      final before = sensor.frame;
      final next = switch value {
        case Enum(key): choose(key);
        default: throw "Sensor option required";
      };
      final added = !owner.frames.contains(next);
      final applied = document.apply(EditOperation("Set " + label, () -> {
        if (added) owner.addFrame(next);
        sensor.frame = next;
      }, () -> {
        sensor.frame = before;
        if (added) owner.frames.remove(next);
      }));
      return applied ? PropertyEditResult.Applied : PropertyEditResult.Rejected("The edit could not be recorded");
    };
    return PropertyDescriptor(sensor.id + ":" + id, label, PropertyType.Enum, () -> {
      final _ = document.revision;
      return PropertyValue.Enum(read());
    }, (_, _) -> throw "Mount edits go through their committer", options);
  }
  static function text(sensor:Sensor,
      id:String, label:String, read:() -> String, write:(String) -> Void,
      problem:(String) -> Null<String>):PropertyDescriptor {
    final options = settings("Identity", null, null, null, 1);
    options.validator = (_, value) -> switch value {
      case Text(next):
        next.trim() == "" ? "Name cannot be empty" : problem(next);
      default:
        "Text required";
    };
    return PropertyDescriptor(sensor.id + ":" + id,
      label, PropertyType.Text, () -> PropertyValue.Text(read()), (_,
      value) -> switch value {
        case Text(next):
          write(next);
        default:
          throw "Text required";
      }, options);
  }
  static function readonlyText(sensor:Sensor, id:String, label:String, value:String):PropertyDescriptor {
    final options = settings("Identity", null, null, null, 1);
    options.readOnly = true;
    return PropertyDescriptor(sensor.id + ":" + id,
      label, PropertyType.Text, () -> PropertyValue.Text(value), (_,
      _) -> {}, options);
  }
}
