package app.editor;

import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import cadkit.ui.CadDocumentSession;
import haxeon.ui.properties.PropertyDescriptor;
import projectkit.scene.SceneObjectData;
import std.collections.ReadonlyArray;

/** The single list of kinds known to the editor: its own primitive, plus those workbenches contribute. */
class ObjectKindRegistry {
  static final builtin:Array<ObjectKindProvider> = [RectangleObjectKind()];

  /** Replaced and never edited, so a list being read stays whole. */
  @:processWide("replaced whole, and only on the editor's thread, so other threads read a complete list")
  static var providers = builtin;

  @:processWide("flipped once on the editor's thread when first queried")
  static var defaultsLoaded:Bool = false;

  static function ensureDefaults():Void {
    if (defaultsLoaded) return;
    defaultsLoaded = true;
    contribute(BuiltinWorkbenches.defaultObjectKindProviders());
  }

  /**
   * Adds the kinds a workbench defines, for the rest of the run. Each document has workbenches of its own, so a kind that
   * another document's workbench has added stays as it is. Throws, adding nothing, for a kind of the editor's own.
   */
  public static function contribute(kinds:Array<ObjectKindProvider>):Void {
    ensureDefaults();
    final added:Array<ObjectKindProvider> = [];
    for (kind in kinds) {
      final id = kind.id();
      final known = findRaw(id);
      if (known != kind && builtin.exists(item -> item.id() == id))
        throw Exception('Object kind "$id" is the editor\'s own');
      if (known == null && !added.exists(item -> item.id() == id)) added.push(kind);
    }
    if (added.length > 0) providers = providers.concat(added);
  }

  public static function all():ReadonlyArray<ObjectKindProvider> {
    ensureDefaults();
    return providers;
  }

  public static function find(id:String):Null<ObjectKindProvider> {
    ensureDefaults();
    return findRaw(id);
  }

  static function findRaw(id:String):Null<ObjectKindProvider> {
    for (provider in providers) {
      if (provider.id() == id) return provider;
    }
    return null;
  }

  public static function require(id:String):ObjectKindProvider {
    final provider = find(id);
    if (provider == null) throw "Unknown scene object kind: " + id;
    return provider;
  }

  public static function addMenuCommands(section:String):Array<String> {
    ensureDefaults();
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

  public function createCadSession(_graph:Null<String>, _width:Float, _height:Float,
      _depth:Float):Null<CadDocumentSession> return null;

  public function properties(scene:EditorScene, id:String, prefix:String):Array<PropertyDescriptor>
    return ScenePropertyProvider.common(scene, id, prefix, []);

  public function commands(_scene:EditorScene, _id:String):Array<String> return [];
}
