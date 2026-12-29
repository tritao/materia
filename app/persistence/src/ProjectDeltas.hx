package app.persistence;

import app.persistence.ProjectSceneRecord.ProjectFieldOverride;
import app.persistence.ProjectSceneRecord.ProjectSceneInstance;
import materia.project.Appearance.Appearances;
import materia.project.FileAccess;
import materia.project.LaunchPaths;
import materia.project.scene.SceneObjectData;
import std.collections.ReadonlyArray;
import std.fs.Path;

/** A generated project's authored state, as a scene document saves it. */
typedef ProjectSaveData = {
  record:ProjectSceneRecord,
  authored:Array<SceneObjectData>
}

/** What a scene changed relative to the generated objects it started from. */
typedef ProjectSceneDeltas = {
  final overrides:Array<ProjectFieldOverride>;
  final removed:Array<String>;
  final instances:Array<ProjectSceneInstance>;
  final authored:Array<SceneObjectData>;
}

/** Finds the edits to save over a generated project; `ProjectMaterializer` applies them again. */
class ProjectDeltas {
  /** Object fields an edit may change, besides its material visuals. */
  public static final EDITABLE_FIELDS:ReadonlyArray<String> = [
    "label",
    "x",
    "y",
    "z",
    "rotation",
    "collisionEnabled",
    "dynamicBody",
    "mass",
    "materialId",
    "visible",
    "hiddenBy"
  ];

  /**
   * The differences between `baseline` and the `current` scene. Poses of objects in `placedByAssembly` come from the
   * assembly state, so they are left out. `stale` keeps saved edits whose generated part is missing for now.
   */
  public static function between(baseline:Array<SceneObjectData>, current:Array<SceneObjectData>,
      placedByAssembly:Map<String, Bool>, stale:Null<ProjectSceneRecord>):ProjectSceneDeltas {
    final sources = Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    final present = Map<String, Bool>();
    final overrides:Array<ProjectFieldOverride> = [];
    final instances:Array<ProjectSceneInstance> = [];
    final authored:Array<SceneObjectData> = [];
    for (item in current) {
      final source = sources.get(item.id);
      if (source != null) {
        if (item.type != source.type || item.meshSnapshot
          != source.meshSnapshot) {
          throw 'Generated geometry for "${item.id}" must come from its project source';
        }
        present.set(item.id, true);
        addDeltas(overrides, item.id, item, source, !placedByAssembly.exists(item.id));
      } else if (item.type == "cad-preview") {
        var origin:Null<SceneObjectData> = null;
        for (candidate in baseline) {
          if (candidate.meshSnapshot == item.meshSnapshot) {
            origin = candidate;
            break;
          }
        }
        if (origin == null) throw 'CAD preview "${item.id}" has no project source';
        final deltas:Array<ProjectFieldOverride> = [];
        addDeltas(deltas, item.id, item, origin, true);
        instances.push({sourceId: origin.id, id: item.id, overrides: deltas});
      } else {
        authored.push(item);
      }
    }
    final removed:Array<String> = [];
    for (item in baseline) {
      if (!present.exists(item.id)) removed.push(item.id);
    }
    if (stale != null) {
      for (id in stale.removed) {
        if (!sources.exists(id)) removed.push(id);
      }
      for (edit in stale.overrides) {
        if (!sources.exists(edit.targetId)) overrides.push(edit);
      }
      for (instance in stale.instances) {
        if (!sources.exists(instance.sourceId)) instances.push(instance);
      }
    }
    return {
      overrides: overrides,
      removed: removed,
      instances: instances,
      authored: authored
    };
  }

  static function sameEditableField(property:String, item:SceneObjectData, source:SceneObjectData):Bool {
    if (property == "rotation") return sameRotation(item.rotation, source.rotation);
    if (property == "hiddenBy") return HiddenByMasks.same(item.hiddenBy, source.hiddenBy);
    final a = readEditableField(item, property);
    final b = readEditableField(source, property);
    if (a is Float && b is Float) return Math.abs(a - b) < 1e-6;
    return a == b;
  }

  static function readEditableField(item:SceneObjectData, property:String):Null<Any> return switch property {
    case "label": item.label;
    case "x": item.x;
    case "y": item.y;
    case "z": item.z;
    case "rotation": item.rotation;
    case "collisionEnabled": item.collisionEnabled;
    case "dynamicBody": item.dynamicBody;
    case "mass": item.mass;
    case "materialId": item.materialId;
    case "visible": item.visible;
    case "hiddenBy": item.hiddenBy;
    default: null;
  };

  public static function addDeltas(result:Array<ProjectFieldOverride>,
      id:String,
      item:SceneObjectData,
      source:SceneObjectData,
      includePose:Bool):Void {
    for (property in EDITABLE_FIELDS) {
      if (!includePose && (switch property {
        case "x" | "y" | "z" | "rotation": true;
        default: false;
      })) {
        continue;
      }
      final value = readEditableField(item, property);
      if (property == "materialId" && value == null) continue;
      if (sameEditableField(property, item, source)) continue;
      result.push({
        targetId: id,
        property: property,
        kind: if (property == "hiddenBy") "text-list" else if (property == "rotation") "vector" else if (value is Bool)
          "boolean" else if (value is String) "text" else "number",
        value: value
      });
    }
    if (Math.abs(item.red - source.red) >= 1e-6
      || Math.abs(item.green - source.green) >= 1e-6 || Math.abs(item.blue - source.blue) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.baseColor",
        kind: "vector",
        value: [item.red, item.green, item.blue]
      });
    }
    final appearance = item.appearance ?? Appearances.neutral();
    final baselineAppearance = source.appearance ?? Appearances.neutral();
    if (appearance.finish != baselineAppearance.finish) {
      result.push({
        targetId: id,
        property: "visual.finish",
        kind: "text",
        value: appearance.finish
      });
    }
    if (Math.abs(appearance.metallic - baselineAppearance.metallic) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.metallic",
        kind: "number",
        value: appearance.metallic
      });
    }
    if (Math.abs(appearance.roughness - baselineAppearance.roughness) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.roughness",
        kind: "number",
        value: appearance.roughness
      });
    }
  }

  static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) {
      if (Math.abs(left[index] - right[index]) >= 1e-6) return false;
    }
    return true;
  }

  /** `target` as a scene document saved at `destination` refers to it. */
  public static function relativeReference(destination:String, target:String):String {
    final folder = Path.of(destination).parent()?.toString() ?? "";
    final from = LaunchPaths.normalize(FileAccess.canonical(folder).toString()).split("/");
    final to = LaunchPaths.normalize(target).split("/");
    if (from.length == 0 || to.length == 0 || from[0] != to[0]) return target;
    var index = 0;
    while (index < from.length && index < to.length && from[index] == to[index]) index++;
    final result:Array<String> = [];
    for (_ in index...from.length) result.push("..");
    for (part in to.slice(index)) result.push(part);
    return result.length == 0 ? "." : result.join("/");
  }
}
