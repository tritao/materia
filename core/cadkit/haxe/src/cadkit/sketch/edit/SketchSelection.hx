package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import std.collections.ReadonlyArray;

/** What is selected in a sketch: points, entities and constraints, each by id, in the order they were picked. */
class SketchSelection {
  private var pointList:Array<String> = [];
  private var entityList:Array<String> = [];
  private var constraintList:Array<String> = [];

  public function new() {}

  public function points():ReadonlyArray<String> return pointList;
  public function entities():ReadonlyArray<String> return entityList;
  public function constraints():ReadonlyArray<String> return constraintList;

  public function isEmpty():Bool
    return pointList.length == 0 && entityList.length == 0 && constraintList.length == 0;

  public function hasPoint(id:String):Bool return pointList.indexOf(id) >= 0;
  public function hasEntity(id:String):Bool return entityList.indexOf(id) >= 0;
  public function hasConstraint(id:String):Bool return constraintList.indexOf(id) >= 0;

  public function clear():Void {
    pointList = [];
    entityList = [];
    constraintList = [];
  }

  public function selectPoint(id:String, additive:Bool = false):Void {
    if (!additive) clear();
    toggleIn(pointList, id, additive);
  }

  public function selectEntity(id:String, additive:Bool = false):Void {
    if (!additive) clear();
    toggleIn(entityList, id, additive);
  }

  public function selectConstraint(id:String, additive:Bool = false):Void {
    if (!additive) clear();
    toggleIn(constraintList, id, additive);
  }

  /** Adds without toggling: for box and chain selection, where picking an item again must not remove it. */
  public function addPoint(id:String):Void addTo(pointList, id);
  public function addEntity(id:String):Void addTo(entityList, id);

  /** Drops ids the sketch no longer has (after an undo, say). */
  public function keepOnly(sketch:ConstrainedSketch):Void {
    var points = [for (point in sketch.points()) point.id], entities = [for (entity in sketch.entities()) entity.id];
    var constraints = [for (constraint in sketch.constraints()) constraint.id];
    pointList = [for (id in pointList) if (points.indexOf(id) >= 0) id];
    entityList = [for (id in entityList) if (entities.indexOf(id) >= 0) id];
    constraintList = [for (id in constraintList) if (constraints.indexOf(id) >= 0) id];
  }

  public function describe():String
    return "points=" + pointList.join(",") + " entities=" + entityList.join(",") + " constraints="
      + constraintList.join(",");

  private static function toggleIn(list:Array<String>, id:String, toggle:Bool):Void {
    var at = list.indexOf(id);
    if (at < 0)
      list.push(id);
    else if (toggle)
      list.splice(at, 1);
  }

  private static function addTo(list:Array<String>, id:String):Void {
    if (list.indexOf(id) < 0)
      list.push(id);
  }
}
