package materia.human.ui;

import app.core.editor.ObjectKindAction;
import app.core.editor.ObjectKindProvider;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.human.HumanBody;
import materia.human.job.HumanJobSpec;
import materia.human.job.HumanJobSpec.HumanJobStep;
import materia.human.sim.WorkerObjectData;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.sim.WorkerSceneTargets;
import materia.human.sim.WorkerSceneTargets.WorkerTargetBounds;
import materia.human.sim.WorkerVisual;
import materia.project.JsonText;
import materia.project.scene.RepositoryFiles;
import materia.project.scene.SceneObjectData;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** The CAD part bounds of a scene, as a worker's job targets read them. */
private class ScenePartBounds implements WorkerTargetBounds {
  public function new(final scene:SceneEditSurface) {}

  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return scene.partCollisionBounds(id);
}

/** Scene-scoped registry of idle worker visuals and failed asset paths, disposed with `scene.extensions`. */
class WorkerVisualStore implements std.Disposable {
  public static final SCENE_KEY = ExtensionKey<WorkerVisualStore>("materia.human.worker-visuals",
    raw -> raw as? WorkerVisualStore);

  public final visuals:Map<String, WorkerVisual> = Map();
  public final failedAssets:Map<String, String> = Map();
  final releaseVisual:(WorkerVisual) -> Void;

  public function new(escaping releaseVisual:(WorkerVisual) -> Void) this.releaseVisual = releaseVisual;

  public function dispose():Void {
    for (visual in visuals) releaseVisual(visual);
    visuals.clear();
    failedAssets.clear();
  }

  /** Reconcile attached idle worker visuals against authored `(id, asset)` entries. */
  public function sync(entries:Array<{id:String, asset:String}>,
      attach:(String, WorkerVisual) -> Void,
      detach:(WorkerVisual, Bool) -> Void,
      create:(String, String) -> WorkerVisual):Void {
    final active:Map<String, Bool> = Map();
    for (entry in entries) {
      active.set(entry.id, true);
      final existing = visuals.get(entry.id);
      if (failedAssets.get(entry.id) == entry.asset) continue;
      failedAssets.remove(entry.id);
      if (existing != null && existing.assetPath == entry.asset) {
        attach(entry.id, existing);
        continue;
      }
      if (existing != null) {
        detach(existing, true);
        visuals.remove(entry.id);
      }
      try {
        final visual = create(entry.id, entry.asset);
        visuals.set(entry.id, visual);
        attach(entry.id, visual);
      } catch (error:Exception) {
        // A missing asset leaves the authored worker and its selection proxy editable.
        failedAssets.set(entry.id, entry.asset);
        println('materia: worker ${entry.id} preview failed: $error');
      }
    }
    final staleVisuals = [for (id in visuals.keys()) if (!active.exists(id)) id];
    for (id in staleVisuals) {
      final old = visuals.get(id);
      if (old != null) detach(old, false);
      visuals.remove(id);
      failedAssets.remove(id);
    }
    final staleFailed = [for (id in failedAssets.keys()) if (!active.exists(id)) id];
    for (id in staleFailed) failedAssets.remove(id);
  }
}

/** Scene object and inspector for an authored human worker. */
class HumanWorkerKind implements ObjectKindProvider {
  public static inline final KIND = "human-worker";

  /** The bundled worker re-skinned onto the library skeleton (sim/anim/tools/ual/reskin_worker.py): it crouches, kneels and holds its feet. */
  public static inline final DEFAULT_ASSET = "sim/anim/assets/quaternius/worker-ual.glb";
  @:processWide("the step picked in each worker's inspector, on the editor's thread")
  static final selectedStep:Map<String, Int> = Map();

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
    final asset = AnimationAsset.load(RepositoryFiles.resolve(path));
    var instance:Null<AnimationInstance> = null;
    var bounds:Array<Float>;
    try {
      instance = AnimationInstance(asset);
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
    final bounds = boundsFor(DEFAULT_ASSET);
    return SceneObjectData {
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
      extensions = [
        WorkerObjectDataCodec.EXTENSION_KEY => WorkerObjectDataCodec.encode({
          asset: DEFAULT_ASSET,
          job: '{"version":1,"loop":false,"steps":[]}',
          zones: []
        })
      ]
    };
  }

  /** Apply an authored worker payload update to `records` and return the estimated history byte cost. */
  public static function applyWorkerData(records:Array<SceneObjectData>, id:String, worker:WorkerObjectData,
      previousAsset:Null<String>):Int {
    final bounds:Null<Array<Float>> = previousAsset == worker.asset ? null : boundsFor(worker.asset);
    for (record in records) {
      if (record.id == id) {
        WorkerObjectDataCodec.write(record, worker);
        if (bounds != null) {
          record.width = bounds[3] - bounds[0];
          record.height = bounds[4] - bounds[1];
          record.depth = bounds[5] - bounds[2];
        }
      }
    }
    return 384 + worker.job.byteLength() + worker.asset.byteLength();
  }

  /** Apply an authored worker yaw rotation (about world Z) to `records`. */
  public static function applyWorkerYaw(records:Array<SceneObjectData>, id:String, yaw:Float):Void {
    if (!Math.isFinite(yaw)) throw "Worker yaw must be finite";
    final rotation = [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
    for (record in records) {
      if (record.id == id) {
        record.rotation = rotation;
        record.z = 0.0;
      }
    }
  }

  public function commands(surface:SceneSurface, id:String):Array<String>
    return [for (action in commandActions(surface, id)) action.commandId];

  public function commandActions(_surface:SceneSurface, _id:String):Array<ObjectKindAction> return [
    ObjectKindAction("worker-add-step", "scene.worker-add-step", "Add step", IconName.Plus, "worker-steps"),
    ObjectKindAction("worker-remove-step", "scene.worker-remove-step", "Remove step", IconName.Close,
      "worker-steps"),
    ObjectKindAction("worker-step-up", "scene.worker-step-up", "Move step up", IconName.ArrowUp, "worker-steps"),
    ObjectKindAction("worker-step-down", "scene.worker-step-down", "Move step down", IconName.ArrowDown,
      "worker-steps")
  ];

  public static function createWorker(scene:SceneEditSurface):Bool
    return scene.createDefault(KIND, "worker", "Create worker");

  public static function workerData(scene:SceneEditSurface, id:String):Null<WorkerObjectData> {
    final item = scene.sceneObject(id);
    final record = item != null && item.kind == KIND ? scene.objectRecord(id) : null;
    return record == null ? null : WorkerObjectDataCodec.read(record);
  }

  /** Replaces the authored worker payload in one undoable scene edit. */
  public static function setWorkerData(scene:SceneEditSurface, id:String, worker:WorkerObjectData):Bool {
    final item = requiredWorker(scene, id);
    final after = scene.records();
    final cost = applyWorkerData(after, id, worker, WorkerObjectDataCodec.read(item)?.asset);
    return scene.replaceRecordsWithUndo("Edit worker", after, id, cost);
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public static function setWorkerYaw(scene:SceneEditSurface, id:String, yaw:Float):Bool {
    requiredWorker(scene, id);
    final after = scene.records();
    applyWorkerYaw(after, id, yaw);
    return scene.replaceRecordsWithUndo("Rotate worker", after, id, 256);
  }

  static function requiredWorker(scene:SceneEditSurface, id:String):SceneObjectData {
    final item = scene.objectRecord(id) ?? throw "Unknown scene object: " + id;
    if (item.type != KIND) throw 'Scene object "$id" is not a worker';
    return item;
  }

  static function current(scene:SceneEditSurface, id:String):WorkerObjectData {
    final data = workerData(scene, id);
    if (data == null) throw 'Unknown worker "$id"';
    return data;
  }

  static function copy(data:WorkerObjectData,
      ?job:String, ?asset:String, ?zones:Array<String>):WorkerObjectData return {
        asset: asset ?? data.asset,
        job: job ?? data.job,
        zones: zones ?? data.zones.copy()
      };

  static function parsed(scene:SceneEditSurface,
      id:String):HumanJobSpec return HumanJobSpec.parse(current(scene, id).job);

  static function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
    final fields:Array<JsonField> = [];
    var replaced = false;
    for (entry in obj) {
      if (entry.name == name) {
        fields.push(JsonField(name, value));
        replaced = true;
      } else {
        fields.push(entry);
      }
    }
    if (!replaced) fields.push(JsonField(name, value));
    return JsonObject.of(fields);
  }

  static function jsonPoints(points:Array<Float>):JsonValue
    return JsonValue.List([for (v in points) JsonValue.Number(v)]);

  static function editStep(scene:SceneEditSurface, id:String, index:Int, field:String, value:JsonValue):Void {
    final data = current(scene, id);
    final raw = JsonText.parse(data.job, "the worker's job").asObject();
    if (raw == null) throw "Worker job must be a JSON object";
    final rawSteps = raw.array("steps");
    if (rawSteps == null || index < 0 || index >= rawSteps.length) throw "Worker step no longer exists";
    final steps = rawSteps.copy();
    if (field == "action") {
      final nextAction = value.asText();
      if (nextAction == null) throw "Worker action must be text";
      var hand = "right";
      if (nextAction == "place") {
        final held:Array<String> = [];
        for (i in 0...index) {
          final prior = steps[i].asObject();
          final action = prior?.string("action");
          final priorHand = prior?.string("hand");
          if (action == "pick" && priorHand != null) held.push(priorHand);
          if (action == "place" && priorHand != null) held.remove(priorHand);
        }
        if (held.length > 0) hand = held[held.length - 1];
      }
      steps[index] = defaultStep(nextAction, hand);
    } else {
      final currentStep = steps[index].asObject();
      if (currentStep == null) throw "Worker step must be a JSON object";
      if (field == "hand") {
        final action = currentStep.string("action");
        if (action == "pick" || action == "place") {
          var mate = -1;
          final oldHand = currentStep.string("hand");
          if (action == "pick") {
            for (i in index + 1...steps.length) {
              final other = steps[i].asObject();
              if (other != null && other.string("action") == "place" && other.string("hand") == oldHand) {
                mate = i;
                break;
              }
            }
          } else {
            var i = index - 1;
            while (i >= 0) {
              final other = steps[i].asObject();
              if (other != null && other.string("action") == "pick" && other.string("hand") == oldHand) {
                mate = i;
                break;
              }
              i--;
            }
          }
          if (mate >= 0) {
            final mateObj = steps[mate].asObject();
            if (mateObj != null) steps[mate] = JsonValue.Object(withField(mateObj, "hand", value));
          }
        }
      }
      steps[index] = JsonValue.Object(withField(currentStep, field, value));
    }
    final updated = withField(raw, "steps", JsonValue.List(steps));
    final next = HumanJobSpec.parse(Json.print(JsonValue.Object(updated)));
    setWorkerData(scene, id, copy(data, next.toJson()));
  }

  static function editTarget(scene:SceneEditSurface, id:String, index:Int, field:String, value:JsonValue):Void {
    final data = current(scene, id);
    final raw = JsonText.parse(data.job, "the worker's job").asObject();
    if (raw == null) throw "Worker job must be a JSON object";
    final rawSteps = raw.array("steps");
    if (rawSteps == null || index < 0 || index >= rawSteps.length) throw "Worker step no longer exists";
    final steps = rawSteps.copy();
    final step = steps[index].asObject();
    final target = step?.object("target");
    if (step == null || target == null) throw "Worker step has no target";
    steps[index] = JsonValue.Object(withField(step, "target", JsonValue.Object(withField(target, field, value))));
    final updated = withField(raw, "steps", JsonValue.List(steps));
    setWorkerData(scene, id, copy(data, HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
  }

  static function objectOptions(scene:SceneSurface, category:String, current:String):PropertyDescriptorOptions {
    final options = settings(category);
    options.options = [for (record in scene.records()) PropertyOption(record.id, record.label)];
    var seen = false;
    for (option in options.options) {
      if (option.key == current) seen = true;
    }
    if (!seen) options.options.push(PropertyOption(current, current + " (missing)"));
    return options;
  }

  static function handProperty(result:Array<PropertyDescriptor>,
      scene:SceneEditSurface,
      id:String,
      prefix:String,
      index:Int,
      category:String):Void {
    final options = settings(category);
    options.options = [
      PropertyOption("right", "Right"),
      PropertyOption("left", "Left"),
      PropertyOption("both", "Both")
    ];
    result.push(PropertyDescriptor(prefix + 'worker-step-$index-hand',
      "Hand", PropertyType.Enum, () -> {
        final hand = parsed(scene, id).steps[index].hand;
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
    final point:Null<Array<Float>> = field == "target" ? (step.target?.point) : step.offset;
    if (point != null) return point;
    return field == "target" && step.action == "press" ? [0.0, 0.0, 1.0] : [0.0, 0.0];
  }

  static function pointProperty(result:Array<PropertyDescriptor>,
      scene:SceneEditSurface,
      id:String,
      prefix:String,
      spec:{
        index:Int,
        category:String,
        field:String,
        axis:Int
      }):Void {
    final index = spec.index;
    final field = spec.field;
    final axis = spec.axis;
    final options = settings(spec.category);
    options.step = 0.1;
    options.unit = "m";
    result.push(PropertyDescriptor(prefix + 'worker-step-$index-$field-$axis',
      if (axis == 0) "Point X" else if (axis == 1) "Point Y" else "Point Z", PropertyType.Float, () -> {
        final point = stepPoint(parsed(scene, id).steps[index], field);
        return PropertyValue.Float(point[axis]);
      }, (_, value) -> {
      final number:Float = switch value {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Point coordinate requires a number";
      };
      final changed = stepPoint(parsed(scene, id).steps[index], field).copy();
      changed[axis] = number;
      if (field == "target") editTarget(scene, id, index, "point", jsonPoints(changed));
      else editStep(scene, id, index, field, jsonPoints(changed));
    }, options));
  }

  static function defaultStep(action:String, hand:String = "right"):JsonValue return switch action {
    case "walkTo":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("walkTo")),
        JsonField("target", JsonValue.Object(JsonObject.of([
          JsonField("point", jsonPoints([0.0, 0.0]))
        ])))
      ]));
    case "pick":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("pick")),
        JsonField("object", JsonValue.Text("part")),
        JsonField("hand", JsonValue.Text("right"))
      ]));
    case "place":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("place")),
        JsonField("onto", JsonValue.Text("table")),
        JsonField("hand", JsonValue.Text(hand))
      ]));
    case "press":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("press")),
        JsonField("target", JsonValue.Object(JsonObject.of([
          JsonField("object", JsonValue.Text("button")),
          JsonField("anchor", JsonValue.Text("top"))
        ]))),
        JsonField("hand", JsonValue.Text("right"))
      ]));
    case "wait":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("wait")),
        JsonField("seconds", JsonValue.Number(1.0))
      ]));
    case "playClip":
      JsonValue.Object(JsonObject.of([
        JsonField("action", JsonValue.Text("playClip")),
        JsonField("clip", JsonValue.Text("Wave")),
        JsonField("seconds", JsonValue.Number(1.0))
      ]));
    default:
      throw 'Unknown worker action "$action"';
  };

  public static function selectStep(id:String, index:Int):Void selectedStep.set(id, index);

  public static function command(surface:SceneSurface, command:String):Bool {
    final scene = surface as? SceneEditSurface;
    if (scene == null) return false;
    final id = surface.selectedId;
    var data:WorkerObjectData;
    try data = current(scene, id) catch (_:Exception) return false;
    final raw = switch Json.parse(data.job) {
      case Ok(Object(job)): job;
      case _: return false;
    };
    final rawSteps = raw.array("steps");
    if (rawSteps == null) return false;
    final steps = rawSteps.copy();
    final stored = selectedStep.get(id);
    final index:Int = stored ?? steps.length - 1;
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
        final step = steps[index];
        steps[index] = steps[index - 1];
        steps[index - 1] = step;
        selectedStep.set(id, index - 1);
      case "scene.worker-step-down":
        if (index < 0 || index >= steps.length - 1) return false;
        final step = steps[index];
        steps[index] = steps[index + 1];
        steps[index + 1] = step;
        selectedStep.set(id, index + 1);
      default:
        return false;
    }
    final updated = withField(raw, "steps", JsonValue.List(steps));
    setWorkerData(scene, id, copy(data, HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
    return true;
  }

  static function settings(category:String):PropertyDescriptorOptions {
    final result = PropertyDescriptorOptions {category, recordHistory = false};
    return result;
  }

  static function readOnly(key:String, label:String, text:() -> String):PropertyDescriptor {
    final options = settings("Job");
    options.readOnly = true;
    return PropertyDescriptor(key,
      label, PropertyType.Text, () -> PropertyValue.Text(text()), (_,
      _) -> {}, options);
  }

  public function properties(surface:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> {
    final scene = surface as? SceneEditSurface;
    if (scene == null) return surface.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    final yawOptions = settings("Transform");
    yawOptions.unit = "°";
    yawOptions.step = 15.0;
    result.push(PropertyDescriptor(prefix + "worker-yaw", "Yaw", PropertyType.Float, () -> {
      if (surface.sceneObject(id) == null) throw "Worker no longer exists";
      final q = scene.sceneObject(id)?.rotation;
      if (q == null) return PropertyValue.Float(0.0);
      return PropertyValue.Float(Math.atan2(2 * (q[3] * q[2] + q[0] * q[1]),
        1 - 2 * (q[1] * q[1] + q[2] * q[2])) * 180.0 / Math.PI);
    }, (_, value) -> {
      final degrees:Float = switch value {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Yaw requires a number";
      };
      setWorkerYaw(scene, id, degrees * Math.PI / 180.0);
    }, yawOptions));
    final asset = settings("Worker");
    result.push(PropertyDescriptor(prefix + "worker-asset",
      "Character asset", PropertyType.Text, () -> PropertyValue.Text(current(scene,
      id).asset), (_,
      value) -> switch value {
        case PropertyValue.Text(path):
          setWorkerData(scene, id, copy(current(scene, id), null, path));
        default:
          throw "Asset path requires text";
      }, asset));
    for (record in surface.records()) {
      if (record.id != id) {
        final zoneId = record.id;
        result.push(PropertyDescriptor(prefix + "worker-zone-" + zoneId,
          "Zone: " + record.label, PropertyType.Bool, () -> PropertyValue.Bool(current(scene,
          id).zones.contains(zoneId)), (_,
          value) -> switch value {
            case PropertyValue.Bool(enabled):
              final zones = current(scene, id).zones.copy();
              if (enabled && !zones.contains(zoneId)) zones.push(zoneId);
              if (!enabled) zones.remove(zoneId);
              setWorkerData(scene, id, copy(current(scene, id), null, null, zones));
            default:
              throw "Zone selection requires a boolean";
          }, settings("Safety")));
      }
    }
    for (zoneId in current(scene, id).zones) {
      if (surface.sceneObject(zoneId) == null) {
        final missingId = zoneId;
        result.push(PropertyDescriptor(prefix + "worker-missing-zone-" + missingId,
          "Missing zone: " + missingId, PropertyType.Bool, () -> PropertyValue.Bool(true), (_,
          value) -> switch value {
            case PropertyValue.Bool(false):
              final zones = current(scene, id).zones.copy();
              zones.remove(missingId);
              setWorkerData(scene, id, copy(current(scene, id), null, null, zones));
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
      if (surface.sceneObject(zoneId)
        == null) {
        error = (error == null ? "" : error + "; ") + 'Missing zone "$zoneId"';
      }
    }
    if (spec != null && error == null) {
      final visual = HumanWorkerRenderContributor.visualOf(surface, id);
      if (visual != null) {
        final warnings = HumanJobSpec.check(spec,
          WorkerSceneTargets(surface.records(), ScenePartBounds(scene)),
          HumanBody(visual.character));
        if (warnings.length > 0) error = warnings.join("; ");
      }
    }
    if (error != null) {
      final jobError = error;
      result.push(readOnly(prefix + "worker-error", "Job error", () -> jobError));
    }
    if (spec == null) {
      result.push(PropertyDescriptor(prefix + "worker-json",
        "Job JSON", PropertyType.Text, () -> PropertyValue.Text(current(scene,
        id).job), (_,
        value) -> switch value {
          case PropertyValue.Text(text):
            setWorkerData(scene, id, copy(current(scene, id), text));
          default:
            throw "Job JSON requires text";
        }, settings("Job")));
      return workerProperties(surface, id, prefix, result);
    }
    final loop = settings("Job");
    result.push(PropertyDescriptor(prefix + "worker-loop",
      "Loop", PropertyType.Bool, () -> PropertyValue.Bool(parsed(scene,
      id).loop), (_,
      value) -> switch value {
        case PropertyValue.Bool(next):
          final raw = JsonText.parse(current(scene, id).job, "the worker's job").asObject();
          if (raw == null) throw "Worker job must be a JSON object";
          final updated = withField(raw, "loop", JsonValue.Bool(next));
          setWorkerData(scene, id,
            copy(current(scene, id), HumanJobSpec.parse(Json.print(JsonValue.Object(updated))).toJson()));
        default:
          throw "Loop requires a boolean";
      }, loop));
    // Choosing among steps needs at least two; a slider over one value has no range.
    if (spec.steps.length > 1) {
      final stepSelect = settings("Job");
      stepSelect.minimum = 0;
      stepSelect.maximum = spec.steps.length - 1;
      result.push(PropertyDescriptor(prefix + "worker-step-index", "Selected step", PropertyType.Int, () -> {
        final stored = selectedStep.get(id);
        return PropertyValue.Int(stored ?? 0);
      }, (_, value) -> switch value {
        case PropertyValue.Int(index):
          selectStep(id, index);
        default:
          throw "Step index requires a number";
      }, stepSelect));
    }
    for (index in 0...spec.steps.length)
      appendStepProperties(result, surface, scene, id, prefix, index, spec.steps[index]);
    return workerProperties(surface, id, prefix, result);
  }

  static function workerProperties(scene:SceneSurface,
      id:String, prefix:String, fields:Array<PropertyDescriptor>):Array<PropertyDescriptor> {
    final all = scene.commonProperties(id, prefix, fields);
    return [for (field in all) if (field.id == prefix + "position-x" || field.id == prefix + "position-y"
      || field.id == prefix + "visible" || field.id == prefix + "name" || fields.contains(field)) field];
  }

  static function appendStepProperties(result:Array<PropertyDescriptor>,
      surface:SceneSurface,
      scene:SceneEditSurface,
      id:String,
      prefix:String,
      index:Int,
      step:HumanJobStep):Void {
    final category = 'Step ${index + 1}';
    final action = step.action;
    final actionOptions = settings(category);
    actionOptions.options =
      [for (name in ["walkTo", "pick", "place", "press", "wait", "playClip"]) PropertyOption(name,
      name)];
    result.push(PropertyDescriptor(prefix + 'worker-step-$index-action',
      "Action", PropertyType.Enum, () -> PropertyValue.Enum(parsed(scene, id).steps[index].action), (_,
      value) -> switch value {
        case PropertyValue.Enum(next):
          editStep(scene, id, index, "action", JsonValue.Text(next));
        default:
          throw "Action requires a choice";
      }, actionOptions));
    if (action == "walkTo" || action == "press") {
      final target = step.target;
      final objectId = target?.object;
      final mode = settings(category);
      mode.options = [PropertyOption("object", "Object"), PropertyOption("point", "Point")];
      result.push(PropertyDescriptor(prefix + 'worker-step-$index-target-mode',
        "Target type", PropertyType.Enum,
        () -> {
          final currentTarget = parsed(scene, id).steps[index].target;
          return PropertyValue.Enum(currentTarget != null && currentTarget.object != null ? "object" : "point");
        }, (_,
          value) -> switch value {
        case PropertyValue.Enum("object"):
          final records = surface.records();
          editStep(scene, id, index, "target", JsonValue.Object(JsonObject.of([
            JsonField("object", JsonValue.Text(records.length == 0 ? "object" : records[0].id))
          ])));
        case PropertyValue.Enum("point"):
          editStep(scene, id, index, "target", JsonValue.Object(JsonObject.of([
            JsonField("point", jsonPoints(action == "press" ? [0.0, 0.0, 1.0] : [0.0, 0.0]))
          ])));
        default:
          throw "Target type requires object or point";
      }, mode));
      if (objectId != null) {
        result.push(PropertyDescriptor(prefix + 'worker-step-$index-target-object',
          "Target object", PropertyType.Enum,
          () -> {
            final currentTarget = parsed(scene, id).steps[index].target;
            final obj = currentTarget?.object;
            return PropertyValue.Enum(obj ?? "");
          }, (_,
            value) -> switch value {
          case PropertyValue.Enum(next):
            editTarget(scene, id, index, "object", JsonValue.Text(next));
          default:
            throw "Target object requires a choice";
        }, objectOptions(surface, category, objectId)));
        if (action == "press") {
          final anchor = settings(category);
          anchor.options = [
            PropertyOption("top", "Top"),
            PropertyOption("front", "Front"),
            PropertyOption("center", "Center")
          ];
          result.push(PropertyDescriptor(prefix + 'worker-step-$index-anchor',
            "Anchor", PropertyType.Enum, () -> {
              final currentTarget = parsed(scene, id).steps[index].target;
              final value = currentTarget?.anchor;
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
          pointProperty(result, scene, id, prefix, {index: index, category: category, field: "target", axis: axis});
        }
      }
      if (action == "walkTo") {
        result.push(PropertyDescriptor(prefix + 'worker-step-$index-via',
          "Via points JSON", PropertyType.Text, () -> {
            final via = parsed(scene, id).steps[index].via;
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
      final field = action == "pick" ? "object" : "onto";
      final chosen = action == "pick" ? step.object : step.onto;
      result.push(PropertyDescriptor(prefix + 'worker-step-$index-$field',
        action == "pick" ? "Pick object" : "Place onto",
        PropertyType.Enum, () -> {
          final cur = parsed(scene, id).steps[index];
          final val = action == "pick" ? cur.object : cur.onto;
          return PropertyValue.Enum(val ?? "");
        }, (_,
          value) -> switch value {
        case PropertyValue.Enum(next):
          editStep(scene, id, index, field, JsonValue.Text(next));
        default:
          throw "Object requires a choice";
      }, objectOptions(surface, category, chosen ?? "")));
      handProperty(result, scene, id, prefix, index, category);
      if (action == "place") {
        for (axis in 0...2) {
          pointProperty(result, scene, id, prefix, {index: index, category: category, field: "offset", axis: axis});
        }
      }
    }
    if (action == "wait" || action == "playClip") {
      final duration = settings(category);
      duration.minimum = 0;
      duration.step = 0.1;
      result.push(PropertyDescriptor(prefix + 'worker-step-$index-seconds',
        "Seconds", PropertyType.Float,
        () -> {
          final sec = parsed(scene, id).steps[index].seconds;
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
      result.push(PropertyDescriptor(prefix + 'worker-step-$index-clip',
        "Clip", PropertyType.Text, () -> {
          final clip = parsed(scene, id).steps[index].clip;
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
