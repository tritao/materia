package materia.bim.examples;

import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.LiveModel;
import materia.cad.parametric.Element;
import materia.cad.parametric.InstanceElement;

/** Small two-storey building fixture built on `materia.bim.core.Building` + `LiveModel`. */
class BimBuildingFixture implements std.Disposable {
  public final live:LiveModel;
  public final project:Element;
  public final site:Element;
  public final building:Element;
  public final groundStorey:Element;
  public final upperStorey:Element;
  public final groundWalls:Array<Element>;
  public final upperWalls:Array<Element>;
  public final windows:Array<InstanceElement>;
  public final doors:Array<InstanceElement>;
  public final slabs:Array<Element>;
  public final spaces:Array<Element>;

  public function new() {
    final ext = Assembly("ext", "Exterior", 200, [Layer("masonry", "Masonry", 200)]);
    final part = Assembly("part", "Partition", 100, [Layer("stud", "Stud", 100)]);

    final lobby = Space("lobby", "Lobby", "entry", {x: 0, y: 0, width: 6000, depth: 5000});
    final office = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 5000});

    final win1 = Opening("win-1", "North Window 01", "window", 900, 1200, 1400, 900, 80);
    final win2 = Opening("win-2", "North Window 02", "window", 3600, 1200, 1400, 900, 80);
    final door1 = Opening("door-1", "Lobby Door", "door", 900, 900, 2100, 0, 55);
    final door2 = Opening("door-2", "Upper Door", "door", 3000, 900, 2100, 0, 55);

    final gNorth = Wall("g-north", "North Exterior Wall", "lobby", "north", "", ext, 0, 4800, false, 6000,
      [win1, win2], 0, 0);
    final gSouth = Wall("g-south", "South Exterior Wall", "lobby", "south", "", ext, 0, 0, false, 6000, [], 0, 0);
    final gInt = Wall("g-int", "Ground Interior Wall", "lobby", "north", "", part, 1500, 2400, false, 3000,
      [door1], 0, 0);
    final uNorth = Wall("u-north", "Upper North Wall", "office", "north", "", ext, 0, 4800, false, 6000, [], 0, 0);
    final uSouth = Wall("u-south", "Upper South Wall", "office", "south", "", ext, 0, 0, false, 6000, [door2], 0,
      0);

    final ground = Storey("ground", "Ground Storey", 0, 3200, 3000, [lobby], [],
      [Slab("g-slab", lobby, 200)], [gNorth, gSouth, gInt]);
    final upper = Storey("upper", "Upper Storey", 3200, 3000, 3000, [office], [],
      [Slab("u-slab", office, 200)], [uNorth, uSouth]);

    final snapshot = switch Building.create("studio-demo", "Studio Building", [ground, upper]) {
      case Ok(b): b;
      case Err(e): throw Exception(e);
    };
    live = LiveModel(snapshot);
    project = live.element(":project");
    site = live.element(":site");
    building = live.element("studio-demo");
    groundStorey = live.element("ground");
    upperStorey = live.element("upper");
    spaces = [live.element("lobby"), live.element("office")];
    groundWalls = [live.element("g-north"), live.element("g-south"), live.element("g-int")];
    upperWalls = [live.element("u-north"), live.element("u-south")];
    slabs = [live.element("g-slab"), live.element("u-slab")];
    windows = [
      live.element("win-1") as? InstanceElement ?? throw Exception("Expected win-1 instance"),
      live.element("win-2") as? InstanceElement ?? throw Exception("Expected win-2 instance")
    ];
    doors = [
      live.element("door-1") as? InstanceElement ?? throw Exception("Expected door-1 instance"),
      live.element("door-2") as? InstanceElement ?? throw Exception("Expected door-2 instance")
    ];
  }

  public function close():Void live.close();
  public function dispose():Void close();
}
