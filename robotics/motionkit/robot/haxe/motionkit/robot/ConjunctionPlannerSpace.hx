package motionkit.robot;

import motionkit.planner.PlannerSpace;

/** A `PlannerSpace` conjunction: a configuration or edge is clear iff it is clear in every member space. */
class ConjunctionPlannerSpace implements PlannerSpace {
  final spaces:Array<PlannerSpace>;

  public function new(spaces:Array<PlannerSpace>) {
    if (spaces.length == 0) throw "A conjunction planner space requires at least one state";
    this.spaces = spaces;
    var first = spaces[0];
    var low = first.lower();
    var high = first.upper();
    for (space in spaces) {
      if (space.dimension() != first.dimension()) throw "Planner spaces have different joint dimensions";
      var otherLow = space.lower();
      var otherHigh = space.upper();
      for (joint in 0...low.length) {
        if (low[joint] != otherLow[joint] || high[joint] != otherHigh[joint])
          throw "Planner spaces have different joint bounds";
      }
    }
  }

  public function dimension():Int return spaces[0].dimension();
  public function lower():Array<Float> return spaces[0].lower();
  public function upper():Array<Float> return spaces[0].upper();

  public function invalid(q:Array<Float>):Null<String> {
    for (space in spaces) {
      var failure = space.invalid(q);
      if (failure != null) return failure;
    }
    return null;
  }

  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    var clear = [for (_ in 0...count) true];
    for (space in spaces) {
      var checked = space.edgesClear(edges, count);
      for (index in 0...count) clear[index] = clear[index] && checked[index];
    }
    return clear;
  }
}
