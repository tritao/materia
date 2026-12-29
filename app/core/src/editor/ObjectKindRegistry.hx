package app.core.editor;

import app.core.ui.SceneSurface;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.scene.SceneObjectData;
import std.collections.ReadonlyArray;

/** Per-host/per-scene registry of object kinds: the editor's own primitive, plus those workbenches contribute. */
class ObjectKindRegistry {
  static final rectangleKind:ObjectKindProvider = RectangleObjectKind();

  var providers:Array<ObjectKindProvider>;

  public function new(?initial:ReadonlyArray<ObjectKindProvider>) {
    providers = [rectangleKind];
    if (initial != null) contribute(initial);
  }

  /** The editor's built-in `"rectangle"` primitive kind. */
  public static function rectangle():ObjectKindProvider return rectangleKind;

  /**
   * Adds the kinds a workbench defines to this registry. A kind that another workbench already
   * contributed keeps its first registration. Throws, adding nothing, when attempting to replace
   * the editor's own built-in kind.
   */
  public function contribute(kinds:ReadonlyArray<ObjectKindProvider>):Void {
    final added:Array<ObjectKindProvider> = [];
    for (kind in kinds) {
      final id = kind.id();
      final known = find(id);
      if (known != kind && id == rectangleKind.id())
        throw Exception('Object kind "$id" is the editor\'s own');
      if (known == null && !added.exists(item -> item.id() == id)) added.push(kind);
    }
    if (added.length > 0) providers = providers.concat(added);
  }

  public function all():ReadonlyArray<ObjectKindProvider> return providers;

  public function find(id:String):Null<ObjectKindProvider> {
    for (provider in providers) {
      if (provider.id() == id) return provider;
    }
    return null;
  }

  public function require(id:String):ObjectKindProvider {
    final provider = find(id);
    if (provider == null) throw "Unknown scene object kind: " + id;
    return provider;
  }

  public function addMenuCommands(section:String):Array<String> {
    final result:Array<String> = [];
    for (provider in providers) {
      if (provider.addSection() == section && provider.addCommand() != "") {
        result.push(provider.addCommand());
      }
    }
    return result;
  }
}

private class RectangleObjectKind implements ObjectKindProvider {
  public function new() {}

  public function id():String return "rectangle";
  public function addSection():String return "Primitive";
  public function addLabel():String return "Rectangle";
  public function addCommand():String return "scene.create";
  public function isCad():Bool return false;
  public function supportsFaceHover():Bool return false;
  public function supportsEdgeHover():Bool return false;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return true;

  public function createDefaultRecord(id:String):SceneObjectData return SceneObjectData {
    id,
    label = "Rectangle",
    type = "rectangle",
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = 1.6,
    height = 1.2,
    depth = 0.1,
    collisionEnabled = true,
    dynamicBody = false,
    mass = 1.0,
    red = 0.22,
    green = 0.52,
    blue = 0.85,
    visible = true
  };

  public function properties(scene:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor>
    return scene.commonProperties(id, prefix, []);

  public function commands(_scene:SceneSurface, _id:String):Array<String> return [];
}
