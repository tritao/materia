package machinekit.ui;

import app.core.editor.ObjectKindProvider;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import machinekit.process.cnc.StockSimulationSession;
import projectkit.scene.SceneObjectData;

/**
 * Minimal scene capability for stock-simulation objects, implemented directly by `app.ui.EditorScene`.
 */
interface StockSimulationSceneSurface extends SceneRenderHost {
  /** Whether the scene takes another object. */
  public function canCreate():Bool;
  public function createStockSimulation():Bool;
  public function setStockSimulationPosition(id:String, position:Int):Void;
  public function setStockSimulationColouring(id:String, mode:String):Void;
}

/** Scene-scoped registry of live stock simulations, disposed automatically with `scene.extensions`. */
class StockSimulationStore implements std.Disposable {
  public static final SCENE_KEY = ExtensionKey<StockSimulationStore>("machinekit.stock-simulations",
    raw -> raw as? StockSimulationStore);

  public final sessions:Map<String, StockSimulationSession> = Map();

  public function new() {}

  public function dispose():Void {
    for (session in sessions) session.dispose();
    sessions.clear();
  }

  /** Makes `session` object `id`'s simulation and takes it over; a job's stays whatever the object's size. */
  public function attach(id:String, session:StockSimulationSession):Void {
    final previous = sessions.get(id);
    if (previous != session) previous?.dispose();
    sessions.set(id, session);
  }

  @:borrowed public function getOrCreate(id:String, width:Float, height:Float,
      depth:Float):StockSimulationSession {
    final existing = sessions.get(id);
    if (existing != null && (existing.job != null
      || (existing.width == width && existing.height == height && existing.depth == depth))) {
      return existing;
    }
    final created = StockSimulationSession(width, height, depth);
    existing?.dispose();
    sessions.set(id, created);
    return created;
  }

  public function prune(keep:(String) -> Bool):Void {
    for (id in [for (key in sessions.keys()) key]) {
      if (!keep(id)) {
        final session = sessions.get(id);
        session?.dispose();
        sessions.remove(id);
      }
    }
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
    final stockScene = scene as? StockSimulationSceneSurface;
    if (stockScene == null) return scene.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    final session = StockSimulationRenderContributor.sessionFor(stockScene, id);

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
          stockScene.setStockSimulationPosition(id, position);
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
          stockScene.setStockSimulationColouring(id, mode);
        default:
          throw "Colour by operation or deviation";
      }, colouring));

    result.push(readOnly(prefix + "stock-picked", "Picked surface", () -> {
      final simulation = StockSimulationRenderContributor.sessionFor(stockScene, id);
      final move = simulation.picked;
      return move == null ? "Click the stock to name the move that cut it" : simulation.describe(move);
    }));
    result.push(readOnly(prefix + "stock-program", "Program", () -> {
      final simulation = StockSimulationRenderContributor.sessionFor(stockScene, id);
      return '${simulation.moveCount()} moves, ${simulation.gcode.length} G-code lines';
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
