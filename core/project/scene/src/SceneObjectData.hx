package materia.project.scene;

import materia.project.Appearance;

/** Portable scene data. Native node handles are deliberately not persisted. */
class SceneObjectData {
  public var id:String = "";
  public var label:String = "";
  public var type:String = "";
  public var x:Float = 0.0;
  public var y:Float = 0.0;
  public var z:Float = 0.0;
  public var width:Float = 0.0;
  public var height:Float = 0.0;
  public var depth:Float = 0.0;
  public var collisionEnabled:Bool = false;
  public var dynamicBody:Bool = false;
  public var mass:Float = 0.0;
  public var red:Float = 0.0;
  public var green:Float = 0.0;
  public var blue:Float = 0.0;
  public var appearance:Null<Appearance> = null;
  public var materialId:Null<String> = null;
  public var visible:Bool = true;
  /** Tree groups suppress rendering without overwriting this object's own visible flag. */
  public var hiddenBy:Null<Array<String>> = null;
  public var rotation:Null<Array<Float>> = null;
  public var cadGraph:Null<String> = null;
  public var meshSnapshot:Null<String> = null;
  public var sketchDraft:Null<String> = null;
  /** Domain-owned string metadata keyed by namespaced ID (e.g. `"materia.stock.source"`, `"materia.human.worker"`). */
  public var extensions:Null<Map<String, String>> = null;

  public function new() {}

  /** Returns a deep copy of this scene record, optionally under `newId`. */
  public function clone(?newId:String):SceneObjectData {
    return SceneObjectData {
      id = newId ?? id,
      label,
      type,
      x,
      y,
      z,
      width,
      height,
      depth,
      collisionEnabled,
      dynamicBody,
      mass,
      red,
      green,
      blue,
      appearance,
      materialId,
      visible,
      hiddenBy = hiddenBy?.copy(),
      rotation = rotation?.copy(),
      cadGraph,
      meshSnapshot,
      sketchDraft,
      extensions = SceneObjectData.copyExtensions(extensions)
    };
  }

  /** Returns the string value stored under `key`, or `null` when absent. */
  public function extension(key:String):Null<String> return extensions?.get(key);

  /** Stores `value` under `key`, or removes `key` (clearing the map when empty) when `value` is `null`. */
  public function setExtension(key:String, value:Null<String>):Void {
    if (value == null) {
      final current = extensions;
      if (current == null) return;
      current.remove(key);
      var hasAny = false;
      for (_ in current.keys()) {
        hasAny = true;
        break;
      }
      if (!hasAny) extensions = null;
      return;
    }
    final target = extensions ?? {
      final created = Map<String, String>();
      extensions = created;
      created;
    };
    target.set(key, value);
  }

  /** Returns a shallow copy of `source`, normalizing an empty map to `null`. */
  public static function copyExtensions(source:Null<Map<String, String>>):Null<Map<String, String>> {
    if (source == null) return null;
    var copy:Null<Map<String, String>> = null;
    for (key => value in source) {
      final target = copy ?? {
        final created = Map<String, String>();
        copy = created;
        created;
      };
      target.set(key, value);
    }
    return copy;
  }

  /** Value equality for nullable extension maps, treating `null` and an empty map as equal. */
  public static function sameExtensions(a:Null<Map<String, String>>, b:Null<Map<String, String>>):Bool {
    var countA = 0;
    if (a != null) {
      for (key => value in a) {
        countA++;
        if (b == null || b.get(key) != value) return false;
      }
    }
    var countB = 0;
    if (b != null) {
      for (_ in b.keys()) countB++;
    }
    return countA == countB;
  }
}
