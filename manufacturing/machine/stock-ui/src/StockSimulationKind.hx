package materia.machine.stock.ui;

import app.core.editor.ObjectKindProvider;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.machine.process.cnc.StockSimulationSession;
import materia.scene.Geometry;
import materia.scene.Material;
import materia.scene.NodeId;
import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import std.json.JsonObject;
import std.json.JsonValue;

/** Supplies additional inspector properties for stock simulations whose source matches a registered URI prefix. */
typedef StockSourcePropertyProvider = (SceneEditSurface, String, String,
  String) -> Array<PropertyDescriptor>;

/** Scene-scoped registry of live stock simulations, disposed automatically with `scene.extensions`. */
class StockSimulationStore implements std.Disposable {
  public static final SCENE_KEY = ExtensionKey<StockSimulationStore>("materia.machine.stock-simulations",
    raw -> raw as? StockSimulationStore);

  static inline final MIN_DEMO_WIDTH = 0.015;
  static inline final MAX_DEMO_WIDTH = 0.5;
  static inline final MIN_DEMO_HEIGHT = 0.015;
  static inline final MAX_DEMO_HEIGHT = 0.5;
  static inline final MIN_DEMO_DEPTH = 0.005;
  static inline final MAX_DEMO_DEPTH = 0.2;

  public final sessions:Map<String, StockSimulationSession> = Map();
  /** The overlay nodes' resources by object, for the sessions shown. */
  public final overlays:Map<String, StockSimulationOverlay> = Map();
  /** The source URI or job path each session was made for; absent for the demo of an object without one. */
  final sources:Map<String, String> = Map();
  /** Sessions already built for a source URI or job path, waiting for their object to be made or updated. */
  final offered:Map<String, StockSimulationSession> = Map();
  /** One standalone custom-program session waiting for its object to be made. */
  var offeredStandalone:Null<StockSimulationSession> = null;
  /** Pluggable source resolvers keyed by URI prefix (e.g. `"millwork://"`). */
  final sourceResolvers:Map<String, (String) -> Null<StockSimulationSession>> = Map();
  /** Pluggable inspector property providers keyed by source URI prefix. */
  final sourcePropertyProviders:Map<String, StockSourcePropertyProvider> = Map();

  public function new() {}

  /** Registers a resolver for source URIs starting with `prefix` (e.g. `"millwork://"`), tried before file loading. */
  public function registerSourceResolver(prefix:String, escaping resolve:(String) -> Null<StockSimulationSession>):Void
    sourceResolvers.set(prefix, resolve);

  /** Registers extra inspector properties for stock simulation objects whose source starts with `prefix`. */
  public function registerSourcePropertyProvider(prefix:String, escaping provider:StockSourcePropertyProvider):Void
    sourcePropertyProviders.set(prefix, provider);

  /** Extra inspector properties supplied by any provider matching `source`. */
  public function sourceProperties(scene:SceneEditSurface, id:String, source:String,
      prefix:String):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    for (uriPrefix => provider in sourcePropertyProviders) {
      if (source.startsWith(uriPrefix)) {
        for (descriptor in provider(scene, id, source, prefix)) result.push(descriptor);
      }
    }
    return result;
  }

  /** Disposes active sessions and overlays while retaining registered source resolvers for subsequent undo/redo. */
  public function clearSessions():Void {
    for (overlay in overlays) overlay.dispose();
    overlays.clear();
    for (session in sessions) session.dispose();
    sessions.clear();
    for (session in offered) session.dispose();
    offered.clear();
    offeredStandalone?.dispose();
    offeredStandalone = null;
    sources.clear();
  }

  public function dispose():Void {
    clearSessions();
    sourceResolvers.clear();
    sourcePropertyProviders.clear();
  }

  /** Makes `session` object `id`'s simulation and takes it over; a job's stays whatever the object's size. */
  public function attach(id:String, session:StockSimulationSession, ?source:String):Void {
    final previous = sessions.get(id);
    if (previous != session) previous?.dispose();
    sessions.set(id, session);
    remember(id, source);
  }

  /** Takes `session` over until an object asks for `source`, so the program is not compiled twice. */
  public function offer(source:String, session:StockSimulationSession):Void {
    offered.get(source)?.dispose();
    offered.set(source, session);
  }

  /** Disposes the offered session no object took. */
  public function withdraw(source:String):Void {
    offered.get(source)?.dispose();
    offered.remove(source);
  }

  /** Takes `session` over until the next standalone stock-simulation object is created. */
  public function offerStandalone(session:StockSimulationSession):Void {
    offeredStandalone?.dispose();
    offeredStandalone = session;
  }

  /** Disposes any unclaimed standalone session offered by `offerStandalone`. */
  public function withdrawStandalone():Void {
    offeredStandalone?.dispose();
    offeredStandalone = null;
  }

  /**
    Object `id`'s simulation. With a `source`, checks offered sessions, registered URI prefix resolvers, then `load`.
    When none produces a session, falls back to the built-in demo clamped to its valid block bounds so oversized
    unresolved objects never throw during scene reconciliation.
   **/
  @:borrowed public function getOrCreate(id:String, width:Float, height:Float, depth:Float, ?source:String,
      ?load:(String) -> Null<StockSimulationSession>):StockSimulationSession {
    final clampedW = demoWidth(width);
    final clampedH = demoHeight(height);
    final clampedD = demoDepth(depth);
    final existing = sessions.get(id);
    if (existing != null && sources.get(id) == source && (existing.job != null || existing.customProgram
      || (existing.width == clampedW && existing.height == clampedH && existing.depth == clampedD))) {
      return existing;
    }
    var created:Null<StockSimulationSession> = null;
    if (source != null) {
      created = offered.get(source);
      offered.remove(source);
      if (created == null) {
        var matchedResolver = false;
        for (uriPrefix => resolver in sourceResolvers) {
          if (source.startsWith(uriPrefix)) {
            matchedResolver = true;
            created = resolver(source);
            break;
          }
        }
        if (created == null && !matchedResolver && load != null) created = load(source);
      }
    } else if (offeredStandalone != null) {
      created = offeredStandalone;
      offeredStandalone = null;
    }
    final session = created ?? StockSimulationSession(clampedW, clampedH, clampedD);
    existing?.dispose();
    sessions.set(id, session);
    remember(id, source);
    return session;
  }

  static function clampDemo(value:Float, min:Float, max:Float, fallback:Float):Float
    return Math.isFinite(value) ? value.clamp(min, max) : fallback;

  static function demoWidth(width:Float):Float return clampDemo(width, MIN_DEMO_WIDTH, MAX_DEMO_WIDTH, 0.06);
  static function demoHeight(height:Float):Float return clampDemo(height, MIN_DEMO_HEIGHT, MAX_DEMO_HEIGHT, 0.04);
  static function demoDepth(depth:Float):Float return clampDemo(depth, MIN_DEMO_DEPTH, MAX_DEMO_DEPTH, 0.02);

  public function remove(id:String):Void {
    overlays.get(id)?.dispose();
    overlays.remove(id);
    sessions.get(id)?.dispose();
    sessions.remove(id);
    sources.remove(id);
  }

  public function prune(keep:(String) -> Bool):Void {
    for (id in [for (key in sessions.keys()) key]) {
      if (!keep(id)) remove(id);
    }
  }

  function remember(id:String, source:Null<String>):Void {
    if (source == null) sources.remove(id);
    else sources.set(id, source);
  }
}

/**
  The nodes showing a session's toolpath and clamps under its object's node,
  with the geometry and material they own. The scene destroys the nodes with
  their object; `dispose` releases the rest.
 **/
class StockSimulationOverlay implements std.Disposable {
  public final nodes:Array<NodeId> = [];
  public final geometries:Array<Geometry> = [];

  /** The store owns the session; this only records which one is shown. */
  public function new(@:borrowed public final session:StockSimulationSession, public final parent:NodeId,
      public final material:Material) {}

  public function dispose():Void {
    for (geometry in geometries) geometry.dispose();
    geometries.truncate(0);
    material.dispose();
  }
}

/**
  A block of stock cut by a machining program with StockKit. Its inspector
  scrubs the program, switches between colouring by operation and by
  deviation from the finished part, and names the operation and G-code line
  of the last surface picked in the viewport.
 **/
class StockSimulationKind implements ObjectKindProvider {
  public static inline final KIND = StockSimulationSession.KIND;
  /** SceneObjectData extension key storing a `.job.hxon` path or pluggable source URI (e.g. `"millwork://sheet/1"`). */
  public static inline final SOURCE_EXTENSION_KEY = "materia.stock.source";

  public static function sourceOf(extensions:Null<Map<String, String>>):Null<String>
    return extensions?.get(SOURCE_EXTENSION_KEY);

  /** Persistence validator for `stock-simulation`, including legacy `"job_path"` migration into `SOURCE_EXTENSION_KEY`. */
  public static function validator():SceneObjectValidator return {kinds: [KIND],
    decode: (raw, record, _context) -> {
      final legacyJobPath = optionalText(raw, "job_path");
      if (legacyJobPath != null) {
        if (legacyJobPath.trim() == "" || containsNul(legacyJobPath)) {
          throw "Invalid stock simulation job path";
        }
        if (record.extension(SOURCE_EXTENSION_KEY) == null) {
          record.setExtension(SOURCE_EXTENSION_KEY, legacyJobPath);
        }
      }
      final stockSource = record.extension(SOURCE_EXTENSION_KEY);
      if (stockSource != null && stockSource.trim() == "") {
        throw "Invalid stock simulation source";
      }
    },
      rejectForeign: (raw, record, _context) -> {
    final legacyJobPath = optionalText(raw, "job_path");
    if (legacyJobPath != null) {
      throw "Invalid stock simulation job path";
    }
    if (record.extension(SOURCE_EXTENSION_KEY) != null) {
      throw "Invalid stock simulation source";
    }
  }
  };

  static function optionalText(value:JsonObject, name:String):Null<String> {
    final raw = value.field(name);
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final result = raw.asText();
    if (result == null) throw 'Scene field must be text: $name';
    return result;
  }

  static function containsNul(value:String):Bool {
    for (code in value.codePoints()) {
      if (code == 0) return true;
    }
    return false;
  }

  /** Adds a stock simulation for `source` (a `.job.hxon` path or resolver URI), or the built-in demo / offered standalone session. */
  public static function createStockSimulation(scene:SceneEditSurface, ?source:String,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool
    return scene.createDefault(KIND, "stock", "Create stock simulation",
      record -> {
        if (source != null) record.setExtension(SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
      });

  /** Updates the source URI (and optionally dimensions and label) of an existing stock simulation object in one undoable edit. */
  public static function setStockSimulationSource(scene:SceneEditSurface, id:String, source:Null<String>,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool {
    final item = scene.objectRecord(id);
    if (item == null) throw 'Scene object "$id" does not exist';
    if (item.type != KIND) throw 'Scene object "$id" is not a stock simulation';
    final after = scene.records();
    for (record in after) {
      if (record.id == id) {
        record.setExtension(SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
        break;
      }
    }
    return scene.replaceRecordsWithUndo("Change stock simulation source", after, id, 256);
  }

  public static function setStockSimulationPosition(scene:SceneEditSurface, id:String, position:Int):Void
    StockSimulationRenderContributor.setPosition(scene, id, position);

  public static function setStockSimulationColouring(scene:SceneEditSurface, id:String, mode:String):Void
    StockSimulationRenderContributor.setColouring(scene, id, mode);

  public function new() {}

  public function id():String return StockSimulationSession.KIND;
  public function addSection():String return "Machining";
  public function addLabel():String return "Stock simulation";
  public function addCommand():String return "scene.create-stock-simulation";
  public function isCad():Bool return false;
  public function supportsFaceHover():Bool return false;
  public function supportsEdgeHover():Bool return false;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return false;

  public function createDefaultRecord(id:String):SceneObjectData return SceneObjectData {
    id,
    label = "Stock simulation",
    type = StockSimulationSession.KIND,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = 0.06,
    height = 0.04,
    depth = 0.02,
    collisionEnabled = false,
    dynamicBody = false,
    mass = 1.0,
    // White, so the per-vertex simulation colours show unchanged.
    red = 1.0,
    green = 1.0,
    blue = 1.0,
    visible = true
  };

  public function commands(_scene:SceneSurface, _id:String):Array<String> return [];

  public function properties(scene:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> {
    final stockScene = scene as? SceneEditSurface;
    if (stockScene == null) return scene.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    final session = StockSimulationRenderContributor.sessionFor(stockScene, id);
    final source = sourceOf(stockScene.sceneObject(id)?.extensions);
    if (source != null) {
      for (descriptor in StockSimulationRenderContributor.sourceProperties(stockScene, id, source, prefix))
        result.push(descriptor);
    }

    final timeline = options(false);
    timeline.minimum = 0;
    timeline.maximum = session.moveCount();
    timeline.step = 1;
    timeline.validator = (_, value) -> switch value {
      case PropertyValue.Int(_):
        null;
      default:
        "Timeline position requires a whole number of moves";
    };
    result.push(PropertyDescriptor(prefix + "stock-timeline", "Moves cut",
      PropertyType.Int, () -> PropertyValue.Int(StockSimulationRenderContributor.sessionFor(stockScene, id).position()),
      (_,
      value) -> switch value {
        case PropertyValue.Int(position):
          setStockSimulationPosition(stockScene, id, position);
        default:
          throw "Timeline position requires a whole number of moves";
      }, timeline));

    final colouring = options(false);
    colouring.options = [
      PropertyOption("operation", "Operation"),
      PropertyOption("deviation", "Deviation from part")
    ];
    colouring.validator = (_, value) -> switch value {
      case PropertyValue.Enum("operation" | "deviation"):
        null;
      default:
        "Colour by operation or deviation";
    };
    result.push(PropertyDescriptor(prefix + "stock-colouring", "Colour by",
      PropertyType.Enum, () -> PropertyValue.Enum(StockSimulationRenderContributor.sessionFor(stockScene, id).colorBy),
      (_,
      value) -> switch value {
        case PropertyValue.Enum(mode):
          setStockSimulationColouring(stockScene, id, mode);
        default:
          throw "Colour by operation or deviation";
      }, colouring));

    result.push(readOnly(prefix + "stock-picked", "Picked surface", () -> {
      final simulation = StockSimulationRenderContributor.sessionFor(stockScene, id);
      final move = simulation.picked;
      return move == null ? "Click stock to pick move" : simulation.describe(move);
    }));
    result.push(readOnly(prefix + "stock-program", "Program", () -> {
      final simulation = StockSimulationRenderContributor.sessionFor(stockScene, id);
      return '${simulation.moveCount()} moves · ${simulation.gcode.length} lines';
    }));
    result.push(readOnly(prefix + "stock-rapids",
      "Rapids through stock",
      () -> '${StockSimulationRenderContributor.sessionFor(stockScene, id).rapidContacts()}'));
    result.push(readOnly(prefix + "stock-contact",
      "Shank or holder contact",
      () -> '${StockSimulationRenderContributor.sessionFor(stockScene, id).collisions()} moves'));
    result.push(readOnly(prefix + "stock-gouge",
      "Deepest gouge",
      () -> '${Math.fround(StockSimulationRenderContributor.sessionFor(stockScene, id).deepestGouge() * 1e6) / 1000} mm'));
    return scene.commonProperties(id, prefix, result);
  }

  static function options(history:Bool):PropertyDescriptorOptions {
    final result = PropertyDescriptorOptions {category = "Simulation", recordHistory = history};
    return result;
  }

  static function readOnly(id:String, label:String, text:() -> String):PropertyDescriptor {
    final settings = options(false);
    settings.readOnly = true;
    return PropertyDescriptor(id,
      label,
      PropertyType.Text,
      () -> PropertyValue.Text(text()),
      (_, _) -> throw label + " is read-only",
      settings);
  }
}
