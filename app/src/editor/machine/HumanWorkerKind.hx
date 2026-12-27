package app.editor.machine;

import app.cad.CadDocumentSession;
import app.editor.ObjectKindProvider.ObjectKindAction;
import app.ui.EditorScene;
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import humankit.HumanBody;
import humankit.job.HumanJobSpec;
import humankit.job.HumanJobSpec.HumanJobStep;
import materia.project.JsonText;
import projectkit.scene.RepositoryFiles;
import projectkit.scene.SceneObjectData;
import projectkit.scene.WorkerObjectData;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Scene object and inspector for an authored human worker. */
class HumanWorkerKind implements ObjectKindProvider {
  public static inline final KIND = "human-worker";
  /** The bundled worker re-skinned onto the library skeleton (animkit/tools/ual/reskin_worker.py): it crouches, kneels and holds its feet. */
  public static inline final DEFAULT_ASSET = "sim/animkit/assets/quaternius/worker-ual.glb";
  @:processWide("the step picked in each worker's inspector, on the editor's thread")
  static final selectedStep:Map<String, Int> = new Map();

  public function new() {}
  public function id():String return KIND;
  public function addSection():String return "People";
  public function addLabel():String return "Worker";
  public function addCommand():String return "scene.create-worker";
  public function isCad():Bool return false;
  public function supportsFaceHover():Bool return false;
  public function supportsEdgeHover():Bool return false;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return false;

  public static function boundsFor(path:String):Array<Float> {
    var asset = AnimationAsset.load(RepositoryFiles.resolve(path));
    var instance:Null<AnimationInstance> = null;
    var bounds:Array<Float>;
    try {
      instance = new AnimationInstance(asset);
      bounds = instance.bounds();
    } catch (error:Exception) {
      instance?.dispose();
      asset.dispose();
      throw error;
    }
    instance.dispose();
    asset.dispose();
    return bounds;
  }

  public function createDefaultRecord(id:String):SceneObjectData {
    var bounds = boundsFor(DEFAULT_ASSET);
    return new SceneObjectData {
      id,
      label = "Worker",
      type = KIND,
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = bounds[3] - bounds[0],
      height = bounds[4] - bounds[1],
      depth = bounds[5] - bounds[2],
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.7,
      green = 0.7,
      blue = 0.7,
      visible = true,
      worker = {asset: DEFAULT_ASSET, job: '{"version":1,"loop":false,"steps":[]}', zones: []}
    };
  }

  public function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float):Null<CadDocumentSession> return null;

  public function commands(scene:EditorScene, id:String):Array<String>
    return [for (action in commandActions(scene, id)) action.commandId];

  public function commandActions(_scene:EditorScene, _id:String):Array<ObjectKindAction> return [
    new ObjectKindAction("worker-add-step", "scene.worker-add-step", "Add step", IconName.Plus, "worker-steps"),
    new ObjectKindAction("worker-remove-step", "scene.worker-remove-step", "Remove step", IconName.Close,
      "worker-steps"),
    new ObjectKindAction("worker-step-up", "scene.worker-step-up", "Move step up", IconName.ArrowUp, "worker-steps"),
    new ObjectKindAction("worker-step-down", "scene.worker-step-down", "Move step down", IconName.ArrowDown,
      "worker-steps")
  ];

  static function current(scene:EditorScene, id:String):WorkerObjectData {
    var item = scene.object(id);
    if (item == null || item.kind != KIND || item.worker == null) throw 'Unknown worker "$id"';
    return item.worker;
  }

  static function copy(data:WorkerObjectData,
      ?job:String, ?asset:String, ?zones:Array<String>):WorkerObjectData return {
        asset: asset ?? data.asset,
        job: job ?? data.job,
        zones: zones ?? data.zones.copy()
      };

  static function parsed(scene:EditorScene, id:String):HumanJobSpec return HumanJobSpec.parse(current(scene, id).job);

  static function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
    var fields:Array<JsonField> = [];
    var replaced = false;
    for (entry in obj) {
      if (entry.name == name) {
        fields.push(new JsonField(name, value));
        replaced = true;
      } else {
        fields.push(entry);
      }
    }
    if (!replaced) fields.push(new JsonField(name, value));
    return JsonObject.of(fields);
  }

  static function jsonPoints(points:Array<Float>):JsonValue
    return JsonValue.List([for (v in points) JsonValue.Number(v)]);

  static function editStep(scene:EditorScene, id:String, index:Int, field:String, value:JsonValue):Void {
    var data = current(scene, id);
    var raw = JsonText.parse(data.job, "the worker's job").asObject();
    if (raw == null) throw "Worker job must be a JSON object";
    var rawSteps = raw.array("steps");
    if (rawSteps == null || index < 0 || index >= rawSteps.length) throw "Worker step no longer exists";
    var steps = rawSteps.copy();
    if (field == "action") {
      var nextAction = value.asText();
      if (nextAction == null) throw "Worker action must be text";
      var hand = "right";
      if (nextAction == "place") {
        var held:Array<String> = [];
        for (i in 0...index) {
          var prior = steps[i].asObject();
          var action = prior?.string("action");
          var priorHand = prior?.string("hand");
          if (action == "pick" && priorHand != null) held.push(priorHand);
          if (action == "place" && priorHand != null) held.remove(priorHand);
        }
        if (held.length > 0) hand = held[held.length - 1];
      }
      steps[index] = defaultStep(nextAction, hand);
    } else {
      var currentStep = steps[index].asObject();
      if (currentStep == null) throw "Worker step must be a JSON object";
      if (field == "hand") {
        var action = currentStep.string("action");
        if (action == "pick" || action == "place") {
          var mate = -1;
          var oldHand = currentStep.string("hand");
          if (action == "pick") {
            for (i in index + 1...steps.length) {
              var other = steps[i].asObject();
              if (other != null && other.string("action") == "place" && other.string("hand") == oldHand) {
                mate = i;
                break;
              }
            }
          } else {
            var i = index - 1;
            while (i >= 0) {
              var other = steps[i].asObject();
              if (other != null && other.string("action") == "pick" && other.string("hand") == oldHand) {
                mate = i;
                break;
              }
              i--;
            }
          }
          if (mate >= 0) {
            var mateObj = steps[mate].asObject();
            if (mateObj != null) steps[mate] = JsonValue.Object(withField(mateObj, "hand", value));
          }
        }
      }
      steps[index] = JsonValue.Object(withField(currentStep, field, value));
    }
    var updated = withField(raw, "steps", JsonValue.List(steps));
    var next = HumanJobSpec.parse(Json.print(JsonValue.Object(updated)));
    scene.setWorkerData(id, copy(data, next.toJson()));
  }

  static function editTarget(scene:EditorScene, id:String, index:Int, field:String, value:JsonValue):Void {
    var data = current(scene, id);
    var raw = JsonText.parse(data.job, "the worker's job").asObject();
    if (raw == null) throw "Worker job must be a JSON object";
    var rawSteps = raw.array("steps");
    if (rawSteps == null || index < 0 || index >= rawSteps.length) throw "Worker step no longer exists";
    var steps = rawSteps.copy();
    var step = steps[index].asObject();
    var target = step?.object("target");
    if (step == null || target == null) throw "Worker step has no target";
    steps[index] = JsonValue.Object(withField(step, "target", JsonValue.Object(withField(target, field, value))));
    var updated = withField(raw, "steps", JsonValue.List(steps));
    scene.setWorkerData(id, copy(data, HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
  }

  static function objectOptions(scene:EditorScene, category:String, current:String):PropertyDescriptorOptions {
    var options = settings(category);
    options.options = [for (record in scene.records()) new PropertyOption(record.id, record.label)];
    var seen = false;
    for (option in options.options) {
      if (option.key == current) seen = true;
    }
    if (!seen) options.options.push(new PropertyOption(current, current + " (missing)"));
    return options;
  }

  static function handProperty(result:Array<PropertyDescriptor>,
      scene:EditorScene,
      id:String,
      prefix:String,
      index:Int,
      category:String):Void {
    var options = settings(category);
    options.options = [
      new PropertyOption("right", "Right"),
      new PropertyOption("left", "Left"),
      new PropertyOption("both", "Both")
    ];
    result.push(new PropertyDescriptor(prefix + 'worker-step-$index-hand',
      "Hand", PropertyType.Enum, () -> {
        var hand = parsed(scene, id).steps[index].hand;
        return PropertyValue.Enum(hand ?? "right");
      }, (_,
        value) -> switch value {
      case PropertyValue.Enum(next):
        editStep(scene, id, index, "hand", JsonValue.Text(next));
      default:
        throw "Hand requires a choice";
    }, options));
  }

  static function stepPoint(step:HumanJobStep, field:String):Array<Float> {
    var point:Null<Array<Float>> = field == "target" ? (step.target?.point) : step.offset;
    if (point != null) return point;
    return field == "target" && step.action == "press" ? [0.0, 0.0, 1.0] : [0.0, 0.0];
  }

  static function pointProperty(result:Array<PropertyDescriptor>,
      scene:EditorScene,
      id:String,
      prefix:String,
      index:Int,
      category:String,
      field:String,
      axis:Int):Void {
    var options = settings(category);
    options.step = 0.1;
    options.unit = "m";
    result.push(new PropertyDescriptor(prefix + 'worker-step-$index-$field-$axis',
      axis == 0 ? "Point X" : axis == 1 ? "Point Y" : "Point Z", PropertyType.Float, () -> {
        var point = stepPoint(parsed(scene, id).steps[index], field);
        return PropertyValue.Float(point[axis]);
      }, (_, value) -> {
      var number:Float = switch value {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Point coordinate requires a number";
      };
      var changed = stepPoint(parsed(scene, id).steps[index], field).copy();
      changed[axis] = number;
      if (field == "target") editTarget(scene, id, index, "point", jsonPoints(changed));
      else editStep(scene, id, index, field, jsonPoints(changed));
    }, options));
  }

  static function defaultStep(action:String, hand:String = "right"):JsonValue return switch action {
    case "walkTo":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("walkTo")),
        new JsonField("target", JsonValue.Object(JsonObject.of([
          new JsonField("point", jsonPoints([0.0, 0.0]))
        ])))
      ]));
    case "pick":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("pick")),
        new JsonField("object", JsonValue.Text("part")),
        new JsonField("hand", JsonValue.Text("right"))
      ]));
    case "place":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("place")),
        new JsonField("onto", JsonValue.Text("table")),
        new JsonField("hand", JsonValue.Text(hand))
      ]));
    case "press":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("press")),
        new JsonField("target", JsonValue.Object(JsonObject.of([
          new JsonField("object", JsonValue.Text("button")),
          new JsonField("anchor", JsonValue.Text("top"))
        ]))),
        new JsonField("hand", JsonValue.Text("right"))
      ]));
    case "wait":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("wait")),
        new JsonField("seconds", JsonValue.Number(1.0))
      ]));
    case "playClip":
      JsonValue.Object(JsonObject.of([
        new JsonField("action", JsonValue.Text("playClip")),
        new JsonField("clip", JsonValue.Text("Wave")),
        new JsonField("seconds", JsonValue.Number(1.0))
      ]));
    default:
      throw 'Unknown worker action "$action"';
  };

  public static function selectStep(id:String, index:Int):Void selectedStep.set(id, index);

  public static function command(scene:EditorScene, command:String):Bool {
    var id = scene.selectedId;
    var data:WorkerObjectData;
    try data = current(scene, id) catch (_:Exception) return false;
    var raw = switch Json.parse(data.job) {
      case Ok(Object(job)): job;
      case _: return false;
    };
    var rawSteps = raw.array("steps");
    if (rawSteps == null) return false;
    var steps = rawSteps.copy();
    var stored = selectedStep.get(id);
    var index:Int = stored ?? steps.length - 1;
    switch command {
      case "scene.worker-add-step":
        steps.push(defaultStep("wait"));
        selectedStep.set(id, steps.length - 1);
      case "scene.worker-remove-step":
        if (index < 0 || index >= steps.length) return false;
        steps.splice(index, 1);
        selectedStep.set(id, Math.min(index, steps.length - 1).toInt());
      case "scene.worker-step-up":
        if (index <= 0 || index >= steps.length) return false;
        var step = steps[index];
        steps[index] = steps[index - 1];
        steps[index - 1] = step;
        selectedStep.set(id, index - 1);
      case "scene.worker-step-down":
        if (index < 0 || index >= steps.length - 1) return false;
        var step = steps[index];
        steps[index] = steps[index + 1];
        steps[index + 1] = step;
        selectedStep.set(id, index + 1);
      default:
        return false;
    }
    var updated = withField(raw, "steps", JsonValue.List(steps));
    scene.setWorkerData(id, copy(data, HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
    return true;
  }

  static function settings(category:String):PropertyDescriptorOptions {
    var result = new PropertyDescriptorOptions {category, recordHistory = false};
    return result;
  }

  static function readOnly(key:String, label:String, text:() -> String):PropertyDescriptor {
    var options = settings("Job");
    options.readOnly = true;
    return new PropertyDescriptor(key,
      label, PropertyType.Text, () -> PropertyValue.Text(text()), (_,
      _) -> {}, options);
  }

  public function properties(scene:EditorScene, id:String, prefix:String):Array<PropertyDescriptor> {
    var result:Array<PropertyDescriptor> = [];
    var yawOptions = settings("Transform");
    yawOptions.unit = "°";
    yawOptions.step = 15.0;
    result.push(new PropertyDescriptor(prefix + "worker-yaw", "Yaw", PropertyType.Float, () -> {
      var item = scene.object(id);
      if (item == null) throw "Worker no longer exists";
      var q = item.rotation;
      if (q == null) return PropertyValue.Float(0.0);
      return PropertyValue.Float(Math.atan2(2 * (q[3] * q[2] + q[0] * q[1]),
        1 - 2 * (q[1] * q[1] + q[2] * q[2])) * 180.0 / Math.PI);
    }, (_, value) -> {
      var degrees:Float = switch value {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Yaw requires a number";
      };
      scene.setWorkerYaw(id, degrees * Math.PI / 180.0);
    }, yawOptions));
    var asset = settings("Worker");
    result.push(new PropertyDescriptor(prefix + "worker-asset",
      "Character asset", PropertyType.Text, () -> PropertyValue.Text(current(scene,
      id).asset), (_,
      value) -> switch value {
        case PropertyValue.Text(path):
          scene.setWorkerData(id, copy(current(scene, id), null, path));
        default:
          throw "Asset path requires text";
      }, asset));
    for (record in scene.records()) {
      if (record.id != id) {
        var zoneId = record.id;
        result.push(new PropertyDescriptor(prefix + "worker-zone-" + zoneId,
          "Zone: " + record.label, PropertyType.Bool, () -> PropertyValue.Bool(current(scene,
          id).zones.contains(zoneId)), (_,
          value) -> switch value {
            case PropertyValue.Bool(enabled):
              var zones = current(scene, id).zones.copy();
              if (enabled && !zones.contains(zoneId)) zones.push(zoneId);
              if (!enabled) zones.remove(zoneId);
              scene.setWorkerData(id, copy(current(scene, id), null, null, zones));
            default:
              throw "Zone selection requires a boolean";
          }, settings("Safety")));
      }
    }
    for (zoneId in current(scene, id).zones) {
      if (scene.object(zoneId) == null) {
        var missingId = zoneId;
        result.push(new PropertyDescriptor(prefix + "worker-missing-zone-" + missingId,
          "Missing zone: " + missingId, PropertyType.Bool, () -> PropertyValue.Bool(true), (_,
          value) -> switch value {
            case PropertyValue.Bool(false):
              var zones = current(scene, id).zones.copy();
              zones.remove(missingId);
              scene.setWorkerData(id, copy(current(scene, id), null, null, zones));
            case PropertyValue.Bool(true):
            default:
              throw "Zone selection requires a boolean";
          }, settings("Safety")));
      }
    }
    var error:Null<String> = null;
    var spec:Null<HumanJobSpec> = null;
    try spec = parsed(scene, id) catch (failure:Exception) error = '$failure';
    for (zoneId in current(scene, id).zones) {
      if (scene.object(zoneId)
        == null) {
        error = (error == null ? "" : error + "; ") + 'Missing zone "$zoneId"';
      }
    }
    if (spec != null && error == null) {
      var visual = scene.workerVisuals.get(id);
      if (visual != null) {
        var warnings = HumanJobSpec.check(spec,
          new WorkerSceneTargets(scene.records(), scene),
          new HumanBody(visual.character));
        if (warnings.length > 0) error = warnings.join("; ");
      }
    }
    if (error != null) {
      final jobError = error;
      result.push(readOnly(prefix + "worker-error", "Job error", () -> jobError));
    }
    if (spec == null) {
      result.push(new PropertyDescriptor(prefix + "worker-json",
        "Job JSON", PropertyType.Text, () -> PropertyValue.Text(current(scene,
        id).job), (_,
        value) -> switch value {
          case PropertyValue.Text(text):
            scene.setWorkerData(id, copy(current(scene, id), text));
          default:
            throw "Job JSON requires text";
        }, settings("Job")));
      return workerProperties(scene, id, prefix, result);
    }
    var loop = settings("Job");
    result.push(new PropertyDescriptor(prefix + "worker-loop",
      "Loop", PropertyType.Bool, () -> PropertyValue.Bool(parsed(scene,
      id).loop), (_,
      value) -> switch value {
        case PropertyValue.Bool(next):
          var raw = JsonText.parse(current(scene, id).job, "the worker's job").asObject();
          if (raw == null) throw "Worker job must be a JSON object";
          var updated = withField(raw, "loop", JsonValue.Bool(next));
          scene.setWorkerData(id,
            copy(current(scene, id), HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
        default:
          throw "Loop requires a boolean";
      }, loop));
    // Choosing among steps needs at least two; a slider over one value has no range.
    if (spec.steps.length > 1) {
      var stepSelect = settings("Job");
      stepSelect.minimum = 0;
      stepSelect.maximum = spec.steps.length - 1;
      result.push(new PropertyDescriptor(prefix + "worker-step-index", "Selected step", PropertyType.Int, () -> {
        var stored = selectedStep.get(id);
        return PropertyValue.Int(stored ?? 0);
      }, (_, value) -> switch value {
        case PropertyValue.Int(index):
          selectStep(id, index);
        default:
          throw "Step index requires a number";
      }, stepSelect));
    }
    for (index in 0...spec.steps.length) appendStepProperties(result, scene, id, prefix, index, spec.steps[index]);
    return workerProperties(scene, id, prefix, result);
  }

  static function workerProperties(scene:EditorScene,
      id:String, prefix:String, fields:Array<PropertyDescriptor>):Array<PropertyDescriptor> {
    var all = ScenePropertyProvider.common(scene, id, prefix, fields);
    return [for (field in all) if (field.id == prefix + "position-x" || field.id == prefix + "position-y"
      || field.id == prefix + "visible" || field.id == prefix + "name" || fields.contains(field)) field];
  }

  static function appendStepProperties(result:Array<PropertyDescriptor>,
      scene:EditorScene,
      id:String,
      prefix:String,
      index:Int,
      step:HumanJobStep):Void {
    var category = 'Step ${index + 1}';
    var action = step.action;
    var actionOptions = settings(category);
    actionOptions.options =
      [for (name in ["walkTo", "pick", "place", "press", "wait", "playClip"]) new PropertyOption(name,
      name)];
    result.push(new PropertyDescriptor(prefix + 'worker-step-$index-action',
      "Action", PropertyType.Enum, () -> PropertyValue.Enum(parsed(scene, id).steps[index].action), (_,
      value) -> switch value {
        case PropertyValue.Enum(next):
          editStep(scene, id, index, "action", JsonValue.Text(next));
        default:
          throw "Action requires a choice";
      }, actionOptions));
    if (action == "walkTo" || action == "press") {
      var target = step.target;
      var objectId = target?.object;
      var mode = settings(category);
      mode.options = [new PropertyOption("object", "Object"), new PropertyOption("point", "Point")];
      result.push(new PropertyDescriptor(prefix + 'worker-step-$index-target-mode',
        "Target type", PropertyType.Enum,
        () -> {
          var currentTarget = parsed(scene, id).steps[index].target;
          return PropertyValue.Enum(currentTarget != null && currentTarget.object != null ? "object" : "point");
        }, (_,
          value) -> switch value {
        case PropertyValue.Enum("object"):
          var records = scene.records();
          editStep(scene, id, index, "target", JsonValue.Object(JsonObject.of([
            new JsonField("object", JsonValue.Text(records.length == 0 ? "object" : records[0].id))
          ])));
        case PropertyValue.Enum("point"):
          editStep(scene, id, index, "target", JsonValue.Object(JsonObject.of([
            new JsonField("point", jsonPoints(action == "press" ? [0.0, 0.0, 1.0] : [0.0, 0.0]))
          ])));
        default:
          throw "Target type requires object or point";
      }, mode));
      if (objectId != null) {
        result.push(new PropertyDescriptor(prefix + 'worker-step-$index-target-object',
          "Target object", PropertyType.Enum,
          () -> {
            var currentTarget = parsed(scene, id).steps[index].target;
            var obj = currentTarget?.object;
            return PropertyValue.Enum(obj ?? "");
          }, (_,
            value) -> switch value {
          case PropertyValue.Enum(next):
            editTarget(scene, id, index, "object", JsonValue.Text(next));
          default:
            throw "Target object requires a choice";
        }, objectOptions(scene, category, objectId)));
        if (action == "press") {
          var anchor = settings(category);
          anchor.options = [
            new PropertyOption("top", "Top"),
            new PropertyOption("front", "Front"),
            new PropertyOption("center", "Center")
          ];
          result.push(new PropertyDescriptor(prefix + 'worker-step-$index-anchor',
            "Anchor", PropertyType.Enum, () -> {
              var currentTarget = parsed(scene, id).steps[index].target;
              var value = currentTarget?.anchor;
              return PropertyValue.Enum(value ?? "center");
            }, (_, value) -> switch value {
            case PropertyValue.Enum(next):
              editTarget(scene, id, index, "anchor", JsonValue.Text(next));
            default:
              throw "Anchor requires a choice";
          }, anchor));
        }
      } else {
        for (axis in 0...(action == "press" ? 3 : 2)) {
          pointProperty(result,
            scene,
            id,
            prefix,
            index,
            category,
            "target",
            axis);
        }
      }
      if (action == "walkTo") {
        result.push(new PropertyDescriptor(prefix + 'worker-step-$index-via',
          "Via points JSON", PropertyType.Text, () -> {
            var via = parsed(scene, id).steps[index].via;
            return PropertyValue.Text(via == null ? "[]"
              : Json.print(JsonValue.List([for (pt in via) jsonPoints(pt)])));
          }, (_, value) -> switch value {
          case PropertyValue.Text(text):
            editStep(scene, id, index, "via", JsonText.parse(text, "the via points"));
          default:
            throw "Via points require JSON";
        }, settings(category)));
      } else {
        handProperty(result, scene, id, prefix, index, category);
      }
    }
    if (action == "pick" || action == "place") {
      var field = action == "pick" ? "object" : "onto";
      var chosen = action == "pick" ? step.object : step.onto;
      result.push(new PropertyDescriptor(prefix + 'worker-step-$index-$field',
        action == "pick" ? "Pick object" : "Place onto",
        PropertyType.Enum, () -> {
          var cur = parsed(scene, id).steps[index];
          var val = action == "pick" ? cur.object : cur.onto;
          return PropertyValue.Enum(val ?? "");
        }, (_,
          value) -> switch value {
        case PropertyValue.Enum(next):
          editStep(scene, id, index, field, JsonValue.Text(next));
        default:
          throw "Object requires a choice";
      }, objectOptions(scene, category, chosen ?? "")));
      handProperty(result, scene, id, prefix, index, category);
      if (action == "place") {
        for (axis in 0...2) {
          pointProperty(result,
            scene,
            id,
            prefix,
            index,
            category,
            "offset",
            axis);
        }
      }
    }
    if (action == "wait" || action == "playClip") {
      var duration = settings(category);
      duration.minimum = 0;
      duration.step = 0.1;
      result.push(new PropertyDescriptor(prefix + 'worker-step-$index-seconds',
        "Seconds", PropertyType.Float,
        () -> {
          var sec = parsed(scene, id).steps[index].seconds;
          return PropertyValue.Float(sec ?? 0.0);
        }, (_,
          value) -> switch value {
        case PropertyValue.Float(next):
          editStep(scene, id, index, "seconds", JsonValue.Number(next));
        case PropertyValue.Int(next):
          editStep(scene, id, index, "seconds", JsonValue.Number(next));
        default:
          throw "Seconds require a number";
      }, duration));
    }
    if (action == "playClip") {
      result.push(new PropertyDescriptor(prefix + 'worker-step-$index-clip',
        "Clip", PropertyType.Text, () -> {
          var clip = parsed(scene, id).steps[index].clip;
          return PropertyValue.Text(clip ?? "");
        }, (_,
          value) -> switch value {
        case PropertyValue.Text(next):
          editStep(scene, id, index, "clip", JsonValue.Text(next));
        default:
          throw "Clip requires text";
      }, settings(category)));
    }
  }
}
