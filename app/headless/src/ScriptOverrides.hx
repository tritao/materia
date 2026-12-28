package app.headless;

import materia.project.CanonicalJson;
import projectkit.scene.SceneObjectData;
import projectkit.scene.ScriptOverrideRecord;
import robotkit.model.Frame;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import simkit.runtime.SimulationRuntime;
import std.json.Json;

/** The simulation settings a setup script chose, with its document's overrides applied. */
class ScriptSettings {

  public function new(public var backend:Int, public var timestep:Float) {}

  public function valid():Bool
    return ScriptOverrides.supportedBackend(backend) && Math.isFinite(timestep) && timestep > 0;
}

/**
 * The records behind a script-owned scene's overrides: how a value is stored, which values a property accepts, and what
 * applying one changes. The editor's `ScriptOwnership` adds the script baseline, undo history and diagnostics.
 */
class ScriptOverrides {
  /** Version of the override records in a saved scene. */
  public static inline final VERSION:Int = 2;
  /** Target of the overrides that change the simulation itself rather than an object or sensor. */
  public static inline final SIMULATION_TARGET:String = "simulation";

  public static function supportedBackend(backend:Int):Bool
    return backend == SimulationRuntime.DETERMINISTIC || backend == SimulationRuntime.MUJOCO;

  /** An override record holding `value` as canonical JSON. */
  public static function record(targetId:String,
      property:String, kind:String, value:Null<Any>):ScriptOverrideRecord {
    return {
      targetId: targetId,
      property: property,
      kind: kind,
      encodedValue: Json.print(CanonicalJson.toJsonValue(value))
    };
  }

  /** The stored value of an override, which is never null. */
  public static function value(item:ScriptOverrideRecord):Any {
    try {
      return CanonicalJson.parseJson(item.encodedValue) ?? throw "the value is null";
    } catch (error:Exception) {
      throw 'Invalid ${item.property} override value: ' + '$error';
    }
  }
  public static function copy(parsed:ScriptOverrideRecord):ScriptOverrideRecord {
    return {targetId: parsed.targetId, property: parsed.property, kind: parsed.kind, encodedValue: parsed.encodedValue};
  }

  /** What identifies an override within a document. */
  public static inline function key(target:String, property:String):String return target + "|" + property;

  /** Throws unless the override has a value its property accepts. */
  public static function validate(item:ScriptOverrideRecord):Void {
    if (item.targetId == null || item.targetId.trim() == "" || item.property == null
      || item.property.trim() == "") {
      throw "Override target and property are required";
    }
    switch item.kind {
      case "number":
        final raw = value(item);
        if (!(raw is Float)) throw "Override must be numeric";
        if (!Math.isFinite(numberValue(raw))) throw "Override must be finite";
      case "integer":
        if (!(value(item) is Int)) throw "Override must be an integer";
      case "boolean":
        if (!(value(item) is Bool)) throw "Override must be boolean";
      case "text":
        if (!(value(item) is String)) throw "Override must be text";
      case "vector":
        final components = value(item) as? Array;
        if (components == null || components.length < 2 || components.length > 4)
          throw "Override vector must contain two to four values";
        for (component in components) {
          final number = Float.parse('$component'.trim()).unwrapOr(Math.NaN);
          if ((component is Bool) || (component is String)
            || !Math.isFinite(number)) {
            throw "Override vector must be finite";
          }
        }
      default:
        throw "Unsupported override type";
    }
    final numeric:Float = (item.kind == "number" || item.kind == "integer") ? numberValue(value(item)) : 0.0;
    switch item.property {
      case "backend":
        if (item.kind != "integer" || !supportedBackend(intValue(value(item)))) {
          throw "Unsupported setup physics backend";
        }
      case "timestep":
        if (item.kind != "number" || numeric <= 0) throw "Simulation timestep must be positive";
      case "updateRate":
        if (numeric < 0 || numeric > 10000) throw "Invalid sensor update rate";
      case "rayCount":
        if (item.kind != "integer" || numeric < 1 || numeric > 360) throw "Invalid LiDAR ray count";
      case "maxRange" | "mass":
        if (numeric <= 0) throw "Override value must be positive";
      case "fieldOfViewRadians":
        if (numeric <= 0 || numeric > Math.PI * 2.0) throw "Invalid LiDAR field of view";
      case "startAngleRadians":
        // Any finite bearing is valid; it is interpreted in the sensor frame.
        if (item.kind != "number") throw "LiDAR start angle must be numeric";
      case "noiseStddev" | "noiseSeed":
        if (numeric < 0) throw "Override value cannot be negative";
      case "position":
        requireVector(item, 3);
      case "dimensions":
        requireVector(item, 3);
        final dimensions = vectorValue(item);
        for (component in dimensions) {
          if (component <= 0) throw "Object dimensions must be positive";
        }
      case "rotation" | "mount.rotation":
        requireVector(item, 4);
        var norm = 0.0;
        final rotation = vectorValue(item);
        for (component in rotation) norm += component * component;
        if (Math.abs(norm - 1.0) > 0.000001) throw "Override rotation must be a unit quaternion";
      case "mount.position":
        requireVector(item, 3);
      default:
    }
  }

  /** Applies an override of the simulation itself. False when it does not fit; `enabled` false only checks. */
  public static function applySimulation(item:ScriptOverrideRecord, settings:ScriptSettings,
      enabled:Bool):Bool switch item.property {
    case "backend":
      if (item.kind != "integer") return false;
      if (enabled) settings.backend = intValue(value(item));
      return true;
    case "timestep":
      if (item.kind != "number") return false;
      if (enabled) settings.timestep = numberValue(value(item));
      return true;
    default:
      return false;
  }

  /** Applies an override of a robot's sensor or its mount. False when it does not fit; `enabled` false only checks. */
  public static function applySensor(item:ScriptOverrideRecord, sensor:Sensor, model:RobotModel, enabled:Bool):Bool {
    final frame = sensor.frame;
    switch item.property {
      case "updateRate":
        if (item.kind != "number") return false;
        if (enabled) sensor.updateRate = numberValue(value(item));
      case "rayCount":
        if (item.kind != "integer") return false;
        if (enabled) sensor.rayCount = intValue(value(item));
      case "maxRange":
        if (item.kind != "number") return false;
        if (enabled) sensor.maxRange = numberValue(value(item));
      case "startAngleRadians":
        if (item.kind != "number") return false;
        if (enabled) sensor.startAngleRadians = numberValue(value(item));
      case "fieldOfViewRadians":
        if (item.kind != "number") return false;
        if (enabled) sensor.fieldOfViewRadians = numberValue(value(item));
      case "noiseStddev":
        if (item.kind != "number") return false;
        if (enabled) sensor.noiseStddev = numberValue(value(item));
      case "noiseSeed":
        if (item.kind != "integer") return false;
        if (enabled) sensor.noiseSeed = intValue(value(item));
      case "mount.position":
        if (item.kind != "vector" || frame == null) return false;
        if (enabled) frame.position = vectorValue(item);
      case "mount.rotation":
        if (item.kind != "vector" || frame == null) return false;
        if (enabled) frame.rotation = vectorValue(item);
      case "mount.frameId":
        if (item.kind != "text") return false;
        var next:Null<Frame> = null;
        for (candidate in model.frames) {
          if (candidate.id == value(item)) next = candidate;
        }
        if (next == null) return false;
        if (enabled) sensor.frame = next;
      default:
        return false;
    }
    return true;
  }

  /** Applies an override of a scene object. False when it does not fit; `enabled` false only checks. */
  public static function applyObject(item:ScriptOverrideRecord, object:SceneObjectData, enabled:Bool):Bool {
    if (!enabled) return objectPropertyExists(item.property, item.kind);
    switch item.property {
      case "position":
        if (item.kind != "vector") return false;
        final vector = vectorValue(item);
        object.x = vector[0];
        object.y = vector[1];
        object.z = vector[2];
      case "dimensions":
        if (item.kind != "vector") return false;
        final vector = vectorValue(item);
        object.width = vector[0];
        object.height = vector[1];
        object.depth = vector[2];
      case "mass":
        if (item.kind != "number") return false;
        object.mass = numberValue(value(item));
      case "collisionEnabled":
        if (item.kind != "boolean") return false;
        object.collisionEnabled = boolValue(value(item));
      case "dynamicBody":
        if (item.kind != "boolean") return false;
        object.dynamicBody = boolValue(value(item));
      case "visible":
        if (item.kind != "boolean") return false;
        object.visible = boolValue(value(item));
      default:
        return false;
    }
    return objectPropertyExists(item.property, item.kind);
  }
  static function objectPropertyExists(property:String, kind:String):Bool return switch property {
    case "position" | "dimensions":
      kind == "vector";
    case "mass":
      kind == "number";
    case "collisionEnabled" | "dynamicBody" | "visible":
      kind == "boolean";
    default:
      false;
  }
  static function requireVector(item:ScriptOverrideRecord, length:Int):Void {
    final components = value(item) as? Array;
    if (item.kind != "vector" || components == null || components.length != length)
      throw 'Override ${item.property} requires $length values';
  }
  public static function intValue(value:Any):Int {
    if (value is Int) return value;
    throw Exception("Override must be an integer");
  }
  static function boolValue(value:Any):Bool {
    if (value is Bool) return value;
    throw Exception("Override must be boolean");
  }
  public static function numberValue(value:Any):Float {
    if (value is Float) return value;
    if (value is Int) return value;
    throw Exception("Override must be numeric");
  }
  public static function vectorValue(item:ScriptOverrideRecord):Array<Float> {
    final components = value(item) as? Array;
    if (components == null) throw 'Override ${item.property} requires vector values';
    return [for (component in components) numberValue(component)];
  }
}
