package materia.bim.examples;

import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.LiveModel;
import materia.cad.parametric.Element;
import materia.cad.parametric.InstanceElement;

/** Four instances of one window blueprint hosted on two level-driven walls. */
class RepeatedHostedWindows implements std.Disposable {
  public final live:LiveModel;
  public final firstWall:Element;
  public final secondWall:Element;
  public final windows:Array<InstanceElement>;

  public function new() {
    final assembly = Assembly("wall", "Wall", 200, [Layer("core", "Masonry", 200)]);
    final northOpenings = [
      Opening("win-1", "Window 1", "window", 900, 1000, 1200, 900, 80),
      Opening("win-2", "Window 2", "window", 3500, 1000, 1200, 900, 80)
    ];
    final southOpenings = [
      Opening("win-3", "Window 3", "window", 900, 1000, 1200, 900, 80),
      Opening("win-4", "Window 4", "window", 3500, 1000, 1200, 900, 80)
    ];
    final northWall = Wall("north", "North wall", "", "", "", assembly, 0, 0, false, 6000, northOpenings, 0, 0);
    final southWall = Wall("south", "South wall", "", "", "", assembly, 0, 5000, false, 6000, southOpenings, 0, 0);
    final storey = Storey("ground", "Ground", 0, 3000, 3000, [], [], [], [northWall, southWall]);
    final building = switch Building.create("repeated-windows", "Repeated Windows", [storey]) {
      case Ok(b): b;
      case Err(e): throw Exception(e);
    };
    live = LiveModel(building);
    firstWall = live.element("north");
    secondWall = live.element("south");
    windows = [];
    for (id in ["win-1", "win-2", "win-3", "win-4"]) {
      final inst = live.element(id) as? InstanceElement ?? throw Exception("Expected window instance " + id);
      windows.push(inst);
    }
  }

  public function close():Void live.close();
  public function dispose():Void close();
}
