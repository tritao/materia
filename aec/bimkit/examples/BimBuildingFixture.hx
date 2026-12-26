package bimkit.examples;

import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.geometry.LiveModel;
import cadkit.parametric.Element;
import cadkit.parametric.InstanceElement;

/** Small two-storey building fixture built on `bimkit.core.Building` + `LiveModel`. */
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
    final ext = new Assembly("ext", "Exterior", 200, [new Layer("masonry", "Masonry", 200)]);
    final part = new Assembly("part", "Partition", 100, [new Layer("stud", "Stud", 100)]);

    final lobby = new Space("lobby", "Lobby", "entry", 0, 0, 6000, 5000);
    final office = new Space("office", "Office", "work", 0, 0, 6000, 5000);

    final win1 = new Opening("win-1", "North Window 01", "window", 900, 1200, 1400, 900, 80);
    final win2 = new Opening("win-2", "North Window 02", "window", 3600, 1200, 1400, 900, 80);
    final door1 = new Opening("door-1", "Lobby Door", "door", 900, 900, 2100, 0, 55);
    final door2 = new Opening("door-2", "Upper Door", "door", 3000, 900, 2100, 0, 55);

    final gNorth = new Wall("g-north", "North Exterior Wall", "lobby", "north", "", ext, 0, 4800, false, 6000,
      [win1, win2], 0, 0);
    final gSouth = new Wall("g-south", "South Exterior Wall", "lobby", "south", "", ext, 0, 0, false, 6000, [], 0, 0);
    final gInt = new Wall("g-int", "Ground Interior Wall", "lobby", "north", "", part, 1500, 2400, false, 3000,
      [door1], 0, 0);
    final uNorth = new Wall("u-north", "Upper North Wall", "office", "north", "", ext, 0, 4800, false, 6000, [], 0, 0);
    final uSouth = new Wall("u-south", "Upper South Wall", "office", "south", "", ext, 0, 0, false, 6000, [door2], 0,
      0);

    final ground = new Storey("ground", "Ground Storey", 0, 3200, 3000, [lobby], [],
      [new Slab("g-slab", lobby, 200)], [gNorth, gSouth, gInt]);
    final upper = new Storey("upper", "Upper Storey", 3200, 3000, 3000, [office], [],
      [new Slab("u-slab", office, 200)], [uNorth, uSouth]);

    final snapshot = switch Building.create("studio-demo", "Studio Building", [ground, upper]) {
      case Ok(b): b;
      case Err(e): throw new Exception(e);
    };
    live = new LiveModel(snapshot);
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
      live.element("win-1") as? InstanceElement ?? throw new Exception("Expected win-1 instance"),
      live.element("win-2") as? InstanceElement ?? throw new Exception("Expected win-2 instance")
    ];
    doors = [
      live.element("door-1") as? InstanceElement ?? throw new Exception("Expected door-1 instance"),
      live.element("door-2") as? InstanceElement ?? throw new Exception("Expected door-2 instance")
    ];
  }

  public function close():Void live.close();
  public function dispose():Void close();
}
