package tests;

import app.persistence.SceneCodec;
import app.scene.EditorScene;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.ui.StockSimulationRenderContributor;

/** The editor's stock-simulation object: scrubbing, colouring, and picking back to G-code. */
class StockSimulationTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function apply(scene:EditorScene, label:String, value:PropertyValue):Void {
    for (descriptor in scene.properties()) {
      if (descriptor.label == label) {
        switch PropertyBinding(descriptor, scene.context()).apply(value) {
          case Rejected(message):
            throw 'Stock simulation property "$label" rejected the edit: $message';
          case Pending(_):
            throw 'An editor property edit stayed pending; scene edits commit at once';
          case Applied, Unchanged:
        }
        return;
      }
    }
    throw 'Missing stock simulation property: $label';
  }

  static function text(scene:EditorScene, label:String):String {
    for (descriptor in scene.properties()) {
      if (descriptor.label
        == label) {
        return switch descriptor.readValue() {
          case PropertyValue.Text(value):
            value;
          case PropertyValue.Int(value):
            '$value';
          case PropertyValue.Enum(value):
            value;
          default:
            throw 'Unexpected value for "$label"';
        };
      }
    }
    throw 'Missing stock simulation property: $label';
  }

  public static function main():Int {
    final scene = EditorScene([]);
    try {
      check(scene.stock.createStockSimulation(), "editor adds a stock simulation");
      final id = scene.selectedId;
      final created = scene.object(id);
      check(created != null && created.kind == StockSimulationSession.KIND, "the new object is a stock simulation");
      final simulation = StockSimulationRenderContributor.sessionFor(scene, id);
      check(simulation.moveCount() > 50, "the demo program has moves to simulate");
      check(text(scene, "Moves cut") == '${simulation.moveCount()}',
        "the simulation starts at the program's end");
      check(text(scene, "Rapids through stock") == "0", "the demo program never rapids through stock");
      check(text(scene, "Deepest gouge") == "0 mm", "the demo program does not gouge its part");

      // The block is 60 x 40 mm centred on the object; the pocket floor lies 15 mm left of
      // centre. Rays aim inside a column, off the mesh's quad edges.
      final pocketX = -0.0151;
      final pocketY = 0.0001;
      check(scene.selectAtRay(pocketX, pocketY, 1, 0, 0, -1) == id, "a ray onto the pocket floor hits the stock");
      final picked = text(scene, "Picked surface");
      check(picked.startsWith("Operation 1 · line "), 'the pocket floor names its operation: $picked');
      final lineText = picked.removePrefix("Operation 1 · line ").splitOnce(":")?.before ?? "";
      final line = (switch Int.parse(lineText.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      check(line != null && line > 1 && line <= simulation.gcode.length, "the picked line is in the program");
      final gAt = picked.find("G");
      check(gAt != null && !gAt.equals(picked.startIndex()), "the picked surface shows its G-code line");
      check(scene.selectAtRay(0.0001, 0.0001, 1, 0, 0, -1) == id, "a ray onto the boss hits the stock");
      check(text(scene, "Picked surface").startsWith("Click"),
        'the boss top is untouched stock: ${text(scene, "Picked surface")}');

      // Scrub back to the start: the same point is uncut.
      apply(scene, "Moves cut", PropertyValue.Int(0));
      check(simulation.position() == 0, "the timeline moves to the start");
      scene.selectAtRay(pocketX, pocketY, 1, 0, 0, -1);
      check(text(scene, "Picked surface").startsWith("Click"), "before any move the pocket is uncut stock");
      apply(scene, "Moves cut", PropertyValue.Int(simulation.moveCount()));

      apply(scene, "Colour by", PropertyValue.Enum("deviation"));
      check(simulation.colorBy == "deviation", "colouring switches to deviation");
      apply(scene, "Colour by", PropertyValue.Enum("operation"));

      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene)));
      {
        defer reopened.dispose();
        final loaded = reopened.object(id);
        check(loaded != null && loaded.kind == StockSimulationSession.KIND
          && StockSimulationRenderContributor.sessionFor(reopened, id).moveCount() == simulation.moveCount(),
          "a saved stock simulation reopens with the same program");
      }
      scene.dispose();
    } catch (error:Exception) {
      scene.dispose();
      println("Stock simulation test failed: " + '$error');
      return 1;
    }
    println("Stock simulation tests passed");
    return 0;
  }
}
