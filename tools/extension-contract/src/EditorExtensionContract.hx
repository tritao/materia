package materia.extensions.contract;

import haxeon.plugins.PluginSdkGenerator;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;

/** Surface hit delivered to a runtime desktop `.hx` extension during a modal 3D viewport point pick. */
struct EditorPickedPoint {
  /** Identifier of the picked scene object, or `""` when hitting ground/background geometry. */
  public final objectId:String;

  /** World-space X coordinate of the picked point. */
  public final x:Float;

  /** World-space Y coordinate of the picked point. */
  public final y:Float;

  /** World-space Z coordinate of the picked point. */
  public final z:Float;
}

/** Typed summary of one scene item exposed to desktop `.hx` extensions via `materia.EditorHost`. */
struct EditorSceneObjectSummary {
  /** Unique scene object identifier. */
  public final id:String;

  /** User-visible display label. */
  public final label:String;

  /** Registered scene object kind (e.g. `"rectangle"`, `"cad-part"`). */
  public final kind:String;

  /** World-space X coordinate. */
  public final x:Float;

  /** World-space Y coordinate. */
  public final y:Float;

  /** World-space Z coordinate. */
  public final z:Float;

  /** Bounding width along X. */
  public final width:Float;

  /** Bounding height along Y. */
  public final height:Float;

  /** Bounding depth along Z. */
  public final depth:Float;

  /** Whether the object is currently visible in the viewport. */
  public final visible:Bool;
}

/** RGB+alpha color for declarative 3D viewport overlays. */
struct EditorOverlayColor {
  /** Red channel in `[0.0, 1.0]`. */
  public final red:Float;

  /** Green channel in `[0.0, 1.0]`. */
  public final green:Float;

  /** Blue channel in `[0.0, 1.0]`. */
  public final blue:Float;

  /** Opacity channel in `[0.0, 1.0]` (defaults to `1.0`). */
  public final alpha:Float = 1.0;
}

/** 3D world-space point or dimension vector for declarative viewport overlays. */
struct EditorOverlayVec3 {
  /** World-space X coordinate or width. */
  public final x:Float;

  /** World-space Y coordinate or height. */
  public final y:Float;

  /** World-space Z coordinate or depth. */
  public final z:Float;
}

/** Declarative 3D viewport overlay primitive submitted by a runtime desktop `.hx` extension. */
@:wire(tag = "kind")
enum EditorOverlayPrimitive {
  /** 3D segment from `start` to `end` with optional midpoint `label`. */
  @:name("line")
  Line(start:EditorOverlayVec3, end:EditorOverlayVec3, label:Null<String>, color:Null<EditorOverlayColor>,
    thickness:Null<Float>);

  /** Axis-aligned 3D wireframe box centered at `center` with `size` (`width`, `height`, `depth`) and optional top `label`. */
  @:name("box")
  Box(center:EditorOverlayVec3, size:EditorOverlayVec3, label:Null<String>, color:Null<EditorOverlayColor>,
    thickness:Null<Float>);

  /** 3D marker dot at `position` with optional `radius` and `label`. */
  @:name("point")
  Point(position:EditorOverlayVec3, radius:Null<Float>, label:Null<String>, color:Null<EditorOverlayColor>);

  /** Screen-space readout pill anchored at 3D world `position`. */
  @:name("label")
  Label(position:EditorOverlayVec3, text:String, color:Null<EditorOverlayColor>);
}

/** Typed desktop editor host RPC contract exposed to runtime `.hx` `EditorExtension` plugins. */
@:service
interface EditorExtensionHostService {
  /** Writes a diagnostic message to the editor console (and this extension's log buffer). */
  @:readOnly
  function log(message:String):Result<Bool, String>;

  /** Logs a failure and displays it in the editor status bar. */
  @:readOnly
  function reportFailure(message:String):Result<Bool, String>;

  /** Clears the active failure banner in the editor status bar. */
  @:readOnly
  function clearFailure():Result<Bool, String>;

  /** Executes a registered editor command by ID on the active `WorkbenchHost`. */
  function executeCommand(commandId:String):Result<Bool, String>;

  /** Returns the currently selected scene-tree key, or `""` when nothing is selected. */
  @:readOnly
  function selectedObjectId():Result<String, String>;

  /** Returns the number of objects in the active scene, or `0` when no scene is attached. */
  @:readOnly
  function sceneObjectCount():Result<Int, String>;

  /** Returns typed summaries of all objects in the active scene. */
  @:readOnly
  function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String>;

  /** Returns the typed summary for scene object `id`, or `null` if not found. */
  @:readOnly
  function sceneObject(id:String):Result<Null<EditorSceneObjectSummary>, String>;

  /** Reads one namespaced custom metadata entry on scene object `id`, or `null` when absent. */
  @:readOnly
  function objectMetadata(id:String, key:String):Result<Null<String>, String>;

  /** Selects scene object `id` in the active scene and requests a redraw. */
  function selectObject(id:String):Result<Bool, String>;

  /** Highlights the specified scene object IDs in the 3D viewport and requests a redraw. */
  function highlightObjects(ids:Array<String>):Result<Bool, String>;

  /** Clears active viewport object highlights and requests a redraw. */
  function clearHighlights():Result<Bool, String>;

  /** Replaces this extension's declarative 3D viewport overlays (`Line`, `Box`, `Point`, `Label`). */
  function setViewportOverlays(primitives:Array<EditorOverlayPrimitive>):Result<Bool, String>;

  /** Clears this extension's declarative 3D viewport overlays and requests a redraw. */
  function clearViewportOverlays():Result<Bool, String>;

  /** Starts an interactive modal 3D viewport point pick, invoking `onPickHandler` on each surface hit. */
  function beginPointPick(prompt:String, onPickHandler:String, ?onCancelHandler:String,
      ?continuous:Bool):Result<Bool, String>;

  /** Cancels any active 3D viewport point pick started by this extension. */
  function cancelPointPick():Result<Bool, String>;

  /** Returns whether a 3D viewport point pick started by this extension is currently active. */
  @:readOnly
  function isPointPickActive():Result<Bool, String>;

  /** Returns the most recent surface hit delivered to this extension's point pick session, or `null`. */
  @:readOnly
  function lastPickedPoint():Result<Null<EditorPickedPoint>, String>;

  /** Begins staging subsequent scene mutations in memory to commit as one undoable edit under `label`. */
  function beginSceneEditBatch(label:String):Result<Bool, String>;

  /** Commits the active scene edit batch as a single undoable scene edit; returns `false` if nothing changed. */
  function commitSceneEditBatch():Result<Bool, String>;

  /** Discards the active scene edit batch without modifying the scene or undo history. */
  function cancelSceneEditBatch():Result<Bool, String>;

  /** Creates a new object of registered `kind` at `(x, y, z)` inside an undoable scene edit and returns its ID. */
  function createObject(kind:String, label:String, x:Float, y:Float, z:Float):Result<String, String>;

  /** Duplicates scene object `id` inside an undoable scene edit and returns the new object's ID. */
  function duplicateObject(id:String):Result<String, String>;

  /** Renames scene object `id` to `label` inside an undoable scene edit. */
  function renameObject(id:String, label:String):Result<Bool, String>;

  /** Moves scene object `id` to world position `(x, y, z)` inside an undoable scene edit. */
  function setObjectTransform(id:String, x:Float, y:Float, z:Float):Result<Bool, String>;

  /** Sets scene object `id` dimensions `(width, height, depth)` inside an undoable scene edit. */
  function setObjectDimensions(id:String, width:Float, height:Float, depth:Float):Result<Bool, String>;

  /** Sets scene object `id` visibility inside an undoable scene edit. */
  function setObjectVisibility(id:String, visible:Bool):Result<Bool, String>;

  /** Sets scene object `id` RGB color (`0.0` to `1.0`) inside an undoable scene edit. */
  function setObjectColor(id:String, red:Float, green:Float, blue:Float):Result<Bool, String>;

  /** Sets (or removes when `value` is `null`) one namespaced metadata entry on `id` inside an undoable scene edit. */
  function setObjectMetadata(id:String, key:String, value:Null<String>):Result<Bool, String>;

  /** Deletes scene object `id` inside an undoable scene edit. */
  function deleteObject(id:String):Result<Bool, String>;

  /** Returns sorted names of typed domain RPC service methods registered on this host (e.g. `cad.*`, `aec.*`). */
  @:readOnly
  function availableDomainServices():Result<Array<String>, String>;

  /** Returns the active document label, or `""` when no document is attached. */
  @:readOnly
  function documentLabel():Result<String, String>;

  /** Returns whether modal dialogs or I/O currently block document edits. */
  @:readOnly
  function isDocumentBlocked():Result<Bool, String>;

  /** Requests a UI redraw on the active `WorkbenchHost`. */
  @:readOnly
  function invalidateView():Result<Bool, String>;

  /** Copies plain text to the host clipboard. */
  function copyToClipboard(text:String):Result<Bool, String>;

  /** Returns this extension's identifier. */
  @:readOnly
  function extensionId():Result<String, String>;
}

/**
 * Shared leaf contract for Materia runtime `.hx` extensions used by both the desktop host (`app-extensions`)
 * and headless/CLI tooling (`materia-extensions-runtime`).
 */
class EditorExtensionContract {
  /** Supported Materia runtime extension API version. */
  public static inline final API_VERSION = 1;

  /** Virtual module path for the generated `materia.EditorHost` RPC SDK. */
  public static final EDITOR_SDK_PATH = "materia/EditorHost.hx";

  /** Virtual module path for the shared dual-target `materia.Host` RPC SDK. */
  public static final COMMON_SDK_PATH = "materia/Host.hx";

  /** Virtual package name for generated per-domain typed RPC SDK modules (e.g. `materia.domains.Cad`). */
  public static inline final DOMAIN_SDK_PACKAGE = "materia.domains";

  /** Canonical built-in core capabilities recognized by Materia desktop and headless extension hosts. */
  public static final CORE_CAPABILITIES:ReadonlyArray<String> = [
    "part.read",
    "scene.read",
    "scene.write",
    "scene.overlay",
    "scene.pick",
    "commands.execute",
    "clipboard.write"
  ];

  static final CACHED_EDITOR_SDK_SOURCE:String = buildEditorSdkSource();

  static final CACHED_COMMON_SDK_SOURCE:String = buildCommonSdkSource();

  /** Generates the typed `materia.EditorHost` virtual SDK source from `EditorExtensionHostService`. */
  public static function generateEditorSdkSource():String return CACHED_EDITOR_SDK_SOURCE;

  /** Generates the shared dual-target `materia.Host` virtual SDK (`extensionId`, `log`, `callService`). */
  public static function generateCommonSdkSource():String return CACHED_COMMON_SDK_SOURCE;

  static function buildEditorSdkSource():String {
    final methods = ServiceDispatch.of<EditorExtensionHostService>(EditorExtensionHostContractStub());
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "EditorHost",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, methods);
  }

  static function buildCommonSdkSource():String {
    final all = ServiceDispatch.of<EditorExtensionHostService>(EditorExtensionHostContractStub());
    final common = [for (m in all) if (m.name == "extensionId" || m.name == "log") m];
    return PluginSdkGenerator.generate({
      packageName: "materia",
      className: "Host",
      apiVersion: API_VERSION,
      includeGenericCall: true
    }, common);
  }
}

private class EditorExtensionHostContractStub implements EditorExtensionHostService {
  public function new() {}

  public function log(_message:String):Result<Bool, String> return Ok(true);

  public function reportFailure(_message:String):Result<Bool, String> return Ok(true);

  public function clearFailure():Result<Bool, String> return Ok(true);

  public function executeCommand(_commandId:String):Result<Bool, String> return Ok(false);

  public function selectedObjectId():Result<String, String> return Ok("");

  public function sceneObjectCount():Result<Int, String> return Ok(0);

  public function listSceneObjects():Result<Array<EditorSceneObjectSummary>, String> return Ok([]);

  public function sceneObject(_id:String):Result<Null<EditorSceneObjectSummary>, String> return Ok(null);

  public function objectMetadata(_id:String, _key:String):Result<Null<String>, String> return Ok(null);

  public function selectObject(_id:String):Result<Bool, String> return Ok(false);

  public function highlightObjects(_ids:Array<String>):Result<Bool, String> return Ok(false);

  public function clearHighlights():Result<Bool, String> return Ok(false);

  public function setViewportOverlays(_primitives:Array<EditorOverlayPrimitive>):Result<Bool, String> return Ok(false);

  public function clearViewportOverlays():Result<Bool, String> return Ok(false);

  public function beginPointPick(_prompt:String, _onPickHandler:String, ?_onCancelHandler:String,
      ?_continuous:Bool):Result<Bool, String> return Ok(false);

  public function cancelPointPick():Result<Bool, String> return Ok(false);

  public function isPointPickActive():Result<Bool, String> return Ok(false);

  public function lastPickedPoint():Result<Null<EditorPickedPoint>, String> return Ok(null);

  public function beginSceneEditBatch(_label:String):Result<Bool, String> return Ok(false);

  public function commitSceneEditBatch():Result<Bool, String> return Ok(false);

  public function cancelSceneEditBatch():Result<Bool, String> return Ok(false);

  public function createObject(_kind:String, _label:String, _x:Float, _y:Float,
      _z:Float):Result<String, String> return Ok("");

  public function duplicateObject(_id:String):Result<String, String> return Ok("");

  public function renameObject(_id:String, _label:String):Result<Bool, String> return Ok(false);

  public function setObjectTransform(_id:String, _x:Float, _y:Float, _z:Float):Result<Bool, String> return Ok(false);

  public function setObjectDimensions(_id:String, _width:Float, _height:Float,
      _depth:Float):Result<Bool, String> return Ok(false);

  public function setObjectVisibility(_id:String, _visible:Bool):Result<Bool, String> return Ok(false);

  public function setObjectColor(_id:String, _red:Float, _green:Float,
      _blue:Float):Result<Bool, String> return Ok(false);

  public function setObjectMetadata(_id:String, _key:String, _value:Null<String>):Result<Bool, String> return Ok(false);

  public function deleteObject(_id:String):Result<Bool, String> return Ok(false);

  public function availableDomainServices():Result<Array<String>, String> return Ok([]);

  public function documentLabel():Result<String, String> return Ok("");

  public function isDocumentBlocked():Result<Bool, String> return Ok(false);

  public function invalidateView():Result<Bool, String> return Ok(true);

  public function copyToClipboard(_text:String):Result<Bool, String> return Ok(false);

  public function extensionId():Result<String, String> return Ok("");
}
