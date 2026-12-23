package app;

import std.Observable;

import haxeon.ui.widgets.text.Text;


import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.properties.PropertyValue;
import robotkit.model.Frame;
import robotkit.model.CollisionApproximation;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.RobotModelCodec;
import robotkit.model.Sensor;
import robotkit.runtime.RobotRuntimeCompiler;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Editable RobotKit sensor model used by Materia's sensor panel. */
class SensorConfiguration implements Observable {
  var active:robotkit.model.RobotDefinition;
  public var model(get, never):RobotModel;
  public var profile(get, never):robotkit.profile.RobotProfile;
  function get_model():RobotModel return active.model;
  function get_profile():robotkit.profile.RobotProfile return active.profile;
  public final document:EditorDocument;
  public var selectedIndex(default, null):Int = 0;
  public var robotId(default, null):String = "materia/robot";
  var nextId:Int = 1;
  var empty:Bool = false;
  final configurations:Map<String, Dynamic> = new Map();
  final liveModels:Map<String, robotkit.model.RobotDefinition> = new Map();
  final selections:Map<String, Int> = new Map();
  final nextIds:Map<String, Int> = new Map();
  final positions:Map<String, Array<Float>> = new Map();
  final rotations:Map<String, Array<Float>> = new Map();
  final readOnlyRobots:Map<String, Bool> = new Map();
  /** What loading had to repair, by robot. */
  final loadRepairs:Map<String, Array<String>> = new Map();

  public function new(?data:Dynamic, ?sharedDocument:EditorDocument, empty:Bool = false) {
    document = sharedDocument == null ? new EditorDocument("sensors") : sharedDocument;
    active = new robotkit.model.RobotDefinition(new RobotModel("Materia robot"), new robotkit.profile.RobotProfile());
    var base = model.addLink(new Link("Base", "base"));
    model.addFrame(new Frame("Base sensor mount", base, "base/sensors"));
    var dataObj = asObject(data);
    if (dataObj == null && empty) {
      this.empty = true;
      selectedIndex = -1;
    } else if (dataObj == null) {
      addDirect("lidar");
    } else if (dataObj.has("robots")) {
      var loaded = requiredArray(dataObj, "robots");
      if (loaded.length == 0) {
        this.empty = true;
        selectedIndex = -1;
      }
      for (entry in loaded) {
        var record = entry.asObject();
        if (record == null) throw "Invalid robot sensor configuration";
        var id = requiredString(record, "robotId");
        if (configurations.exists(id)) throw "Duplicate robot sensor configuration";
        configurations.set(id, entry);
      }
      if (!this.empty) {
        var selected = requiredString(dataObj, "selectedRobotId");
        var record = configurations.get(selected);
        if (record == null) throw "Selected robot has no sensor configuration";
        loadRobot(record);
      }
    } else {
      loadRobot(dataObj);
    }
    if (!this.empty) {
      configurations.set(robotId, singleRecord());
      liveModels.set(robotId, active);
      selections.set(robotId, selectedIndex);
    }
    if (sharedDocument == null) document.markSaved();
  }

  public function selected():Null<Sensor> return selectedIndex < 0
    || selectedIndex >= model.sensors.length ? null : model.sensors[selectedIndex];
  public function select(index:Int):Bool {
    if (index < 0 || index >= model.sensors.length || index == selectedIndex) return false;
    selectedIndex = index;
    return true;
  }
  /** Shows a robot that already has a configuration. Unlike `selectRobot`, it never edits the document. */
  public function showRobot(id:String):Bool {
    if (id == robotId || configuredRobotIds().indexOf(id) < 0) return false;
    activate(id, configurations.get(id));
    return true;
  }
  /** Adds a robot configuration under the first ID that neither this document nor `taken` uses. */
  public function addRobotConfiguration(taken:Array<String>):Bool {
    var used = configuredRobotIds().concat(taken);
    var id = "materia/robot", suffix = 2;
    while (used.indexOf(id) >= 0) id = "materia/robot-" + suffix++;
    return selectRobot(id);
  }
  /** Selects a robot, adding a configuration for it when it has none. */
  public function selectRobot(id:String):Bool {
    if (id == null || id.trim().length == 0 || (id == robotId && !empty)) return false;
    if (readOnlyRobots.exists(id) && !configurations.exists(id) && !liveModels.exists(id)) return false;
    if (empty) {
      var previousId = robotId;
      var previousDefinition = active, previousSelection = selectedIndex;
      document.apply(new EditOperation("Add robot configuration", () -> {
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
    var nextRecord = configurations.get(id);
    if (nextRecord == null) {
      var previousId = robotId;
      document.apply(new EditOperation("Add robot configuration", () -> {
        var activeId = robotId;
        createDefault(id);
        if (activeId != previousId && activeId != id) activate(activeId, configurations.get(activeId));
      }, () -> {
        var activeId = robotId;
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
    var result = [for (id in configurations.keys()) id];
    for (id in liveModels.keys()) if (result.indexOf(id) < 0) result.push(id);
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
    var record = configurations.get(id);
    if (record == null) return false;
    final savedRecord = record;
    final live = liveModels.get(id);
    final selection = selections.get(id);
    final savedNextId = nextIds.get(id);
    var position = robotPosition(id), rotation = robotRotation(id);
    var fallback = [for (candidate in configuredRobotIds()) if (candidate != id) candidate][0];
    document.apply(new EditOperation("Remove robot configuration", () -> {
      configurations.remove(id);
      liveModels.remove(id);
      selections.remove(id);
      nextIds.remove(id);
      positions.remove(id);
      rotations.remove(id);
      if (robotId == id) activate(fallback, configurations.get(fallback));
    }, () -> {
      configurations.set(id, savedRecord);
      var savedLive = live;
      if (savedLive != null) liveModels.set(id, savedLive);
      var savedSelection = selection;
      if (savedSelection != null) selections.set(id, savedSelection);
      var nextId = savedNextId;
      if (nextId != null) nextIds.set(id, nextId);
      positions.set(id, position.copy());
      rotations.set(id, rotation.copy());
    }));
    return true;
  }
  public function isEditable():Bool return !readOnlyRobots.exists(robotId);
  public function add(kind:String):Sensor {
    ensureEditable();
    var owner = model;
    var ownerDefinition = active;
    var ownerId = robotId;
    var sensor = createSensor(kind);
    var previous = selectedIndex;
    document.apply(new EditOperation("Add " + kind + " sensor", () -> {
      if (empty) {
        empty = false;
        configurations.set(ownerId, singleRecord());
        liveModels.set(ownerId, ownerDefinition);
      }
      if (owner.sensors.indexOf(sensor) < 0) owner.addSensor(sensor);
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
    var owner = model;
    var ownerId = robotId;
    var index = selectedIndex;
    var sensor = owner.sensors[index];
    document.apply(new EditOperation("Remove sensor", () -> {
      owner.sensors.remove(sensor);
      if (robotId == ownerId) selectedIndex = owner.sensors.length == 0 ? -1 : Math.min(index,
        owner.sensors.length - 1).toInt();
    }, () -> {
      owner.sensors.insert(index, sensor);
      if (robotId == ownerId) selectedIndex = index;
    }));
    return true;
  }

  function createSensor(kind:String):Sensor {
    if (kind != "lidar"
      && kind != "imu" && kind != "joint_encoder" && kind != "camera") throw "Unsupported sensor kind";
    // A renamed sensor may already have the next default name.
    while (nameTaken(model, kind + " " + nextId, null)) nextId++;
    var sensor = new Sensor(kind + " " + nextId, kind, 0.0, "sensor/" + nextId++);
    sensor.frame = model.frames[0];
    return sensor;
  }
  function addDirect(kind:String):Sensor {
    var sensor = createSensor(kind);
    model.addSensor(sensor);
    selectedIndex = model.sensors.length - 1;
    return sensor;
  }

  public function records():Dynamic {
    var values = robotRecords();
    var result:Dynamic = {selectedRobotId: robotId, robots: values};
    return result;
  }
  public function robotRecords():Array<Dynamic> {
    captureCurrent();
    for (id in liveModels.keys()) configurations.set(id, singleRecordFor(id, liveModels.get(id)));
    return [for (id in configuredRobotIds()) configurations.get(id)];
  }
  public function robotModels():Array<{
    id:String,
    model:RobotModel,
    profile:robotkit.profile.RobotProfile,
    position:Array<Float>,
    rotation:Array<Float>
  }> {
    if (empty) return [];
    captureCurrent();
    var selected = robotId;
    var result:Array<{
      id:String,
      model:RobotModel,
      profile:robotkit.profile.RobotProfile,
      position:Array<Float>,
      rotation:Array<Float>
    }> = [];
    for (id in configuredRobotIds()) {
      if (!liveModels.exists(id)) try loadRobot(configurations.get(id)) catch (error:Exception) {
        activate(selected, configurations.get(selected));
        throw error;
      }
      var live = liveModels.get(id);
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
  function singleRecord():Dynamic return singleRecordFor(robotId, active);
  function singleRecordFor(id:String, value:robotkit.model.RobotDefinition):Dynamic return {
    schemaVersion: 1,
    robotId: id,
    model: cadkit.parametric.DocumentCodec.parseJson(RobotModelCodec.encode(value.model).toString()),
    profile: robotkit.profile.RobotProfileCodec.toRecord(value.profile),
    pose: {position: robotPosition(id), rotation: robotRotation(id)}
  };

  function captureCurrent():Void {
    if (empty) return;
    configurations.set(robotId, singleRecord());
    liveModels.set(robotId, active);
    selections.set(robotId, selectedIndex);
    nextIds.set(robotId, nextId);
  }
  function activate(id:String, record:Dynamic):Void {
    var live = liveModels.get(id);
    if (live == null) loadRobot(record);
    else {
      robotId = id;
      active = live;
      var selected = selections.get(id);
      selectedIndex = selected == null ? 0 : selected;
      var savedNextId = nextIds.get(id);
      nextId = savedNextId == null ? 1 : savedNextId;
    }
  }
  function createDefault(id:String):Void {
    robotId = id;
    active = new robotkit.model.RobotDefinition(new RobotModel("Materia robot"), new robotkit.profile.RobotProfile());
    var base = model.addLink(new Link("Base", "base"));
    model.addFrame(new Frame("Base sensor mount", base, "base/sensors"));
    nextId = 1;
    addDirect("lidar");
    captureCurrent();
  }

  public function robotPosition(id:String):Array<Float> {
    var value = positions.get(id);
    return value == null ? [0.0, 0.0, 0.0] : value.copy();
  }
  public function robotRotation(id:String):Array<Float> {
    var value = rotations.get(id);
    return value == null ? [0.0, 0.0, 0.0, 1.0] : value.copy();
  }
  public function setRobotPose(id:String, position:Array<Float>, rotation:Array<Float>):Bool {
    ensureEditableRobot(id);
    var nextPosition = checkedVector(position, "robot pose position", 3);
    var nextRotation = checkedVector(rotation, "robot pose rotation", 4);
    var norm = 0.0;
    for (value in nextRotation) norm += value * value;
    if (Math.abs(norm - 1.0) > 0.000001) throw "Robot pose rotation must be a unit quaternion";
    var beforePosition = robotPosition(id), beforeRotation = robotRotation(id);
    if (equalVector(beforePosition, nextPosition) && equalVector(beforeRotation, nextRotation)) return false;
    return document.apply(new EditOperation("Move robot " + id, () -> {
      positions.set(id, nextPosition.copy());
      rotations.set(id, nextRotation.copy());
    }, () -> {
      positions.set(id, beforePosition.copy());
      rotations.set(id, beforeRotation.copy());
    }));
  }

  static function asObject(value:Dynamic):Null<JsonObject> {
    if (value == null) return null;
    if ((value is JsonObject)) return cast value;
    if ((value is JsonValue)) return (cast value:JsonValue).asObject();
    return cadkit.parametric.DocumentCodec.toJsonValue(value).asObject();
  }

  function loadRobot(data:Dynamic):Void {
    var obj = asObject(data);
    if (obj == null) throw "Invalid robot authoring record";
    var loadedId = requiredString(obj, "robotId");
    if (obj.int("schemaVersion") != 1) throw "Unsupported robot authoring schema version";
    var modelField = obj.field("model");
    if (modelField == null) throw "Invalid sensor document field model";
    var profileField = obj.field("profile");
    var profileValue:Dynamic = profileField == null ? null : cadkit.parametric.DocumentCodec.fromJson(profileField);
    var loaded = new robotkit.model.RobotDefinition(RobotModelCodec.decode(std.bytes.Bytes
      .ofString(Json.print(modelField))),
      robotkit.profile.RobotProfileCodec.fromRecord(profileValue));
    var pose = obj.object("pose");
    if (pose == null) throw "Invalid sensor document field pose";
    var loadedPosition = vector(pose, "position", 3);
    var loadedRotation = vector(pose, "rotation", 4);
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
      var slash = sensor.id.lastIndexOf("/");
      var suffix = (switch Int.parse((slash < 0 ? sensor.id : sensor.id.substr(slash + 1)).trim()) {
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
    var repairs:Array<String> = [];
    for (frame in model.frames) {
      var norm = 0.0;
      for (value in frame.rotation) norm += value * value;
      if (Math.abs(norm - 1.0) <= 1e-9) continue;
      var unit = unitRotation(frame.rotation);
      frame.rotation = unit == null ? [0.0, 0.0, 0.0, 1.0] : unit;
      if (unit == null) repairs.push('Mount "${frame.name}" had no valid rotation when opened; it was reset');
      else if (Math.abs(norm - 1.0) > 1e-3)
        repairs.push('Mount "${frame.name}" had a rotation of the wrong length when opened; it was normalized');
    }
    if (repairs.length > 0) loadRepairs.set(robotId, repairs);
    else loadRepairs.remove(robotId);
  }
  /** What opening the selected robot had to repair, for the panel to report. */
  public function repairs():Array<String> {
    var found = loadRepairs.get(robotId);
    return found == null || empty ? [] : found.copy();
  }

  /** `rotation` at unit length, or null when it has no direction to keep. */
  public static function unitRotation(rotation:Array<Float>):Null<Array<Float>> {
    if (rotation == null || rotation.length != 4) return null;
    var norm = 0.0;
    for (value in rotation) norm += value * value;
    if (!Math.isFinite(norm) || norm < 1e-12) return null;
    var length = Math.sqrt(norm);
    return [for (value in rotation) value / length];
  }

  /**
   * The unit rotation with `component` (x, y, z, w) set to `value` and the others scaled to fit, keeping their
   * proportions. Null when only W is set and no axis gives the turn a direction.
   */
  public static function rotationWith(rotation:Array<Float>, component:Int, value:Float):Null<Array<Float>> {
    var others = 0.0;
    for (index in 0...4) if (index != component) others += rotation[index] * rotation[index];
    var remaining = Math.max(0.0, 1.0 - value * value);
    var result = [0.0, 0.0, 0.0, 0.0];
    if (others > 1e-12) {
      var scale = Math.sqrt(remaining / others);
      for (index in 0...4) result[index] = rotation[index] * scale;
    } else if (remaining > 1e-12) {
      if (component == 3) return null;
      result[3] = Math.sqrt(remaining);
    }
    result[component] = value;
    return result;
  }

  static function nameTaken(owner:RobotModel, name:String, except:Null<Sensor>):Bool {
    for (sensor in owner.sensors) if (sensor != except && sensor.name == name) return true;
    return false;
  }

  static function requiredArray(value:JsonObject, name:String):Array<JsonValue> {
    var field = value.array(name);
    if (field == null) throw 'Invalid sensor document field $name';
    return field;
  }
  static function requiredString(value:JsonObject, name:String):String {
    var field = value.string(name);
    if (field == null || field.trim().length == 0) throw 'Invalid sensor document field $name';
    return field;
  }
  static function vector(value:JsonObject, name:String, count:Int):Array<Float> {
    var items = requiredArray(value, name);
    if (items.length != count) throw 'Invalid sensor document vector $name';
    var result:Array<Float> = [];
    for (item in items) {
      var number = item.asNumber();
      if (number == null) throw 'Invalid sensor document vector $name';
      if (!Math.isFinite(number)) throw 'Non-finite sensor document vector $name';
      result.push(number);
    }
    return result;
  }
  static function checkedVector(value:Array<Float>, name:String, count:Int):Array<Float> {
    if (value == null || value.length != count) throw 'Invalid $name';
    var result:Array<Float> = [];
    for (item in value) {
      if (!Math.isFinite(item)) throw 'Invalid $name';
      result.push(item);
    }
    return result;
  }
  static function equalVector(left:Array<Float>, right:Array<Float>):Bool {
    for (index in 0...left.length) if (left[index] != right[index]) return false;
    return true;
  }

  public function dispose():Void {}
  public function context():CommandContext {
    var sensor = selected();
    return new CommandContext(document, sensor == null ? [] : [sensor.id], "sensor-panel", null, "sensor-editor");
  }
  public function diagnostics():Array<robotkit.runtime.RobotCompileDiagnostic> return RobotRuntimeCompiler.validate(model,
    profile);

  public function properties():Array<PropertyDescriptor> {
    if (!isEditable()) return [];
    var selectedSensor = selected();
    if (selectedSensor == null) return [];
    final sensor = selectedSensor;
    final owner = model;
    var result:Array<PropertyDescriptor> = [];
    result.push(text(sensor, "name", "Name", () -> sensor.name, value -> sensor.name = value,
      value -> nameTaken(owner, value, sensor) ? 'Another sensor is already named "$value"' : null));
    result.push(readonlyText(sensor, "kind", "Kind", sensor.kind));
    // Nothing images a camera added here, so rate and noise would promise data that never comes.
    var mountOnly = isMountOnly(sensor);
    if (mountOnly) result.push(readonlyText(sensor, "output", "Output", "None (mount only)"));
    else result.push(number(sensor,
      "rate",
      "Update rate",
      () -> sensor.updateRate,
      value -> sensor.updateRate = value,
      0.0,
      10000.0,
      "Hz",
      0.1));
    if (sensor.kind == "lidar") {
      result.push(integer(sensor,
        "rays",
        "Ray count",
        () -> sensor.rayCount,
        value -> sensor.rayCount = value,
        1,
        360));
      result.push(number(sensor,
        "range",
        "Maximum range",
        () -> sensor.maxRange,
        value -> sensor.maxRange = value,
        0.000001,
        1000000.0,
        "m",
        0.1));
      result.push(number(sensor,
        "start-angle",
        "Start angle",
        () -> sensor.startAngleRadians,
        value -> sensor.startAngleRadians = value,
        -Math.PI * 2.0,
        Math.PI * 2.0,
        "rad",
        0.01));
      result.push(number(sensor,
        "field-of-view",
        "Field of view",
        () -> sensor.fieldOfViewRadians,
        value -> sensor.fieldOfViewRadians = value,
        0.000001,
        Math.PI * 2.0,
        "rad",
        0.01));
    }
    if (!mountOnly) result.push(number(sensor,
      "noise",
      "Noise σ",
      () -> sensor.noiseStddev,
      value -> sensor.noiseStddev = value,
      0.0,
      1000000.0,
      null,
      0.001));
    if (!mountOnly) result.push(integer(sensor,
      "seed",
      "Noise seed",
      () -> sensor.noiseSeed,
      value -> sensor.noiseSeed = value,
      0,
      2147483647));
    result.push(mountChoice(sensor,
      "mount-mode",
      "Mount ownership",
      () -> mountMode(owner, sensor),
      value -> mountModeFrame(owner, sensor, value),
      [new PropertyOption("shared", "Shared frame"), new PropertyOption("independent", "Independent frame")]));
    result.push(mountChoice(sensor,
      "link",
      "Mounted link",
      () -> sensorLink(owner, sensor).id,
      value -> sensorLinkFrame(owner, sensor, value),
      [for (link in owner.links) new PropertyOption(link.id, link.name)]));
    // A mount change gives the sensor another frame, so these rows look it up at every read and write.
    for (axis in 0...3) result.push(number(sensor, "position-" + ["x", "y", "z"][axis],
      "Mount " + ["X", "Y", "Z"][axis], () -> {
        var frame = sensor.frame;
        return frame == null ? 0.0 : frame.position[axis];
      }, value -> mountFrame(sensor).position[axis] = value, -1000000.0, 1000000.0, "m", 0.01));
    for (component in 0...4) result.push(rotationComponent(sensor, component));
    return result;
  }

  /** Whether the sensor only marks a place: simulated cameras come from a project's declared cameras. */
  public static function isMountOnly(sensor:Sensor):Bool return sensor.kind == "camera";

  static function mountFrame(sensor:Sensor):Frame {
    var frame = sensor.frame;
    if (frame == null) throw "Choose a mount for this sensor first";
    return frame;
  }

  /** One rotation component. An edit changes the whole rotation, so that it always stays a unit quaternion. */
  function rotationComponent(sensor:Sensor, component:Int):PropertyDescriptor {
    var label = "Rotation " + ["X", "Y", "Z", "W"][component];
    var read = () -> {
      // An edit of one component also changes the other rows.
      var _ = document.revision;
      var frame = sensor.frame;
      return frame == null ? (component == 3 ? 1.0 : 0.0) : frame.rotation[component];
    };
    var options = settings("Mount", -1.0, 1.0, null, 0.01);
    options.validator = (_, value) -> {
      var frame = sensor.frame;
      if (frame == null) return "Choose a mount for this sensor first";
      return rotationWith(frame.rotation, component, floatValue(value)) == null
        ? "Set Rotation X, Y or Z first: W alone has no axis to turn about" : null;
    };
    options.commit = (_, value, coalesceKey) -> {
      var frame = mountFrame(sensor);
      var before = frame.rotation.copy();
      var latest = rotationWith(before, component, floatValue(value));
      if (latest == null) return PropertyEditResult.Rejected("Rotation has no axis to turn about");
      var key = coalesceKey == null ? 'property:${sensor.id}:rotation-$component' : coalesceKey;
      var applied = document.apply(new EditOperation("Set " + label, () -> frame.rotation = latest.copy(),
        () -> frame.rotation = before.copy(), key, next -> {
          if (next.mergeData == null) return false;
          latest = cast next.mergeData;
          return true;
        }, latest));
      return applied ? PropertyEditResult.Applied : PropertyEditResult.Rejected("The edit could not be recorded");
    };
    return new PropertyDescriptor(sensor.id + ":rotation-" + component, label, PropertyType.Float,
      () -> PropertyValue.Float(read()), (_, _) -> throw "Rotation edits go through their committer", options);
  }
  static function floatValue(value:PropertyValue):Float return switch value {
    case Float(next): next;
    case Int(next): next;
    default: throw "Numeric sensor value required";
  };

  function sensorLink(owner:RobotModel,
      sensor:Sensor):Link return sensor.frame == null ? owner.links[0] : sensor.frame.link;
  function mountMode(owner:RobotModel, sensor:Sensor):String {
    var frame = sensor.frame;
    if (frame == null) return "independent";
    var users = 0;
    for (candidate in owner.sensors) if (candidate.frame == frame) users++;
    return users > 1 || frame == owner.frames[0] ? "shared" : "independent";
  }
  function mountModeFrame(owner:RobotModel, sensor:Sensor, mode:String):Frame {
    if (mode == "shared") {
      var link = sensorLink(owner, sensor);
      for (frame in owner.frames) if (frame.link == link && frame.id.indexOf("shared") >= 0) return frame;
      if (owner.frames[0].link == link) return owner.frames[0];
      var shared = new Frame(link.name + " shared sensor mount", link, link.id + "/sensors/shared");
      owner.addFrame(shared);
      return shared;
    } else if (mode == "independent") {
      var source = sensor.frame;
      var frameId = sensor.id + "/mount";
      for (candidate in owner.frames) if (candidate.id == frameId) return candidate;
      var frame = new Frame(sensor.name + " mount", sensorLink(owner, sensor), frameId);
      if (source != null) {
        frame.position = source.position.copy();
        frame.rotation = source.rotation.copy();
      }
      owner.addFrame(frame);
      return frame;
    } else throw "Unknown sensor mount ownership";
  }
  function sensorLinkFrame(owner:RobotModel, sensor:Sensor, linkId:String):Frame {
    var link:Null<Link> = null;
    for (candidate in owner.links) if (candidate.id == linkId) link = candidate;
    if (link == null) throw "Unknown sensor link";
    var source = sensor.frame;
    var frameId = sensor.id + "/mount/" + link.id;
    for (candidate in owner.frames) if (candidate.id == frameId) return candidate;
    var frame = new Frame(sensor.name + " mount", link, frameId);
    if (source != null) {
      frame.position = source.position.copy();
      frame.rotation = source.rotation.copy();
    }
    owner.addFrame(frame);
    return frame;
  }

  static function settings(category:String,
      min:Null<Float>, max:Null<Float>, unit:Null<String>, step:Float):PropertyDescriptorOptions {
    var value = new PropertyDescriptorOptions();
    value.category = category;
    value.minimum = min;
    value.maximum = max;
    value.unit = unit;
    value.step = step;
    return value;
  }
  function ensureEditable():Void if (!isEditable()) throw 'Remote robot "$robotId" is read-only';
  function ensureEditableRobot(id:String):Void {
    if (readOnlyRobots.exists(id)) throw 'Remote robot "$id" is read-only';
    if (id != robotId && !configurations.exists(id) && !liveModels.exists(id)) throw 'Unknown robot "$id"';
  }
  function number(sensor:Sensor,
      id:String,
      label:String,
      read:Void->Float,
      write:Float->Void,
      min:Float,
      max:Float,
      unit:Null<String>,
      step:Float):PropertyDescriptor return new PropertyDescriptor(sensor.id + ":" + id,
    label, PropertyType.Float, () -> {
      // A mount change moves the sensor to another frame, whose values the row then shows.
      var _ = document.revision;
      return PropertyValue.Float(read());
    }, (_,
      value) -> switch value {
    case Float(next):
      write(next);
    case Int(next):
      write(next);
    default:
      throw "Numeric sensor value required";
  }, settings(id.indexOf("position") >= 0 || id.indexOf("rotation") >= 0 ? "Mount" : "Acquisition",
    min,
    max,
    unit,
    step));
  static function integer(sensor:Sensor, id:String, label:String, read:Void->Int,
      write:Int->Void, min:Int, max:Int):PropertyDescriptor return new PropertyDescriptor(sensor.id + ":" + id,
    label, PropertyType.Int, () -> PropertyValue.Int(read()), (_,
    value) -> switch value {
      case Int(next):
        write(next);
      default:
        throw "Integer sensor value required";
    }, settings("Acquisition", min, max, null, 1));
  /** A mount choice. Undo gives back the very frame the sensor had, which later mount edits have to find again. */
  function mountChoice(sensor:Sensor,
      id:String,
      label:String,
      read:Void->String,
      choose:String->Frame,
      choices:Array<PropertyOption>):PropertyDescriptor {
    var options = settings("Mount", null, null, null, 1);
    options.options = choices;
    options.commit = (_, value, _) -> {
      var before = sensor.frame;
      var next = switch value {
        case Enum(key): choose(key);
        default: throw "Sensor option required";
      };
      var applied = document.apply(new EditOperation("Set " + label, () -> sensor.frame = next,
        () -> sensor.frame = before));
      return applied ? PropertyEditResult.Applied : PropertyEditResult.Rejected("The edit could not be recorded");
    };
    return new PropertyDescriptor(sensor.id + ":" + id, label, PropertyType.Enum, () -> {
      var _ = document.revision;
      return PropertyValue.Enum(read());
    }, (_, _) -> throw "Mount edits go through their committer", options);
  }
  static function text(sensor:Sensor,
      id:String, label:String, read:Void->String, write:String->Void, problem:String->Null<String>):PropertyDescriptor {
    var options = settings("Identity", null, null, null, 1);
    options.validator = (_, value) -> switch value {
      case Text(next):
        next.trim().length == 0 ? "Name cannot be empty" : problem(next);
      default:
        "Text required";
    };
    return new PropertyDescriptor(sensor.id + ":" + id,
      label, PropertyType.Text, () -> PropertyValue.Text(read()), (_,
      value) -> switch value {
        case Text(next):
          write(next);
        default:
          throw "Text required";
      }, options);
  }
  static function readonlyText(sensor:Sensor, id:String, label:String, value:String):PropertyDescriptor {
    var options = settings("Identity", null, null, null, 1);
    options.readOnly = true;
    return new PropertyDescriptor(sensor.id + ":" + id,
      label, PropertyType.Text, () -> PropertyValue.Text(value), (_,
      _) -> {}, options);
  }
}
