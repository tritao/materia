package bimkit.examples;

import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.geometry.LiveModel;
import cadkit.parametric.Element;
import cadkit.parametric.InstanceElement;

/** Four instances of one window blueprint hosted on two level-driven walls. */
class RepeatedHostedWindows implements std.Disposable {
  public final live:LiveModel;
  public final firstWall:Element;
  public final secondWall:Element;
  public final windows:Array<InstanceElement>;

  public function new() {
    final assembly = new Assembly("wall", "Wall", 200, [new Layer("core", "Masonry", 200)]);
    final northOpenings = [
      new Opening("win-1", "Window 1", "window", 900, 1000, 1200, 900, 80),
      new Opening("win-2", "Window 2", "window", 3500, 1000, 1200, 900, 80)
    ];
    final southOpenings = [
      new Opening("win-3", "Window 3", "window", 900, 1000, 1200, 900, 80),
      new Opening("win-4", "Window 4", "window", 3500, 1000, 1200, 900, 80)
    ];
    final northWall = new Wall("north", "North wall", "", "", "", assembly, 0, 0, false, 6000, northOpenings, 0, 0);
    final southWall = new Wall("south", "South wall", "", "", "", assembly, 0, 5000, false, 6000, southOpenings, 0, 0);
    final storey = new Storey("ground", "Ground", 0, 3000, 3000, [], [], [], [northWall, southWall]);
    final building = switch Building.create("repeated-windows", "Repeated Windows", [storey]) {
      case Ok(b): b;
      case Err(e): throw new Exception(e);
    };
    live = new LiveModel(building);
    firstWall = live.element("north");
    secondWall = live.element("south");
    windows = [];
    for (id in ["win-1", "win-2", "win-3", "win-4"]) {
      final inst = live.element(id) as? InstanceElement ?? throw new Exception("Expected window instance " + id);
      windows.push(inst);
    }
  }

  public function close():Void live.close();
  public function dispose():Void close();
}
