package materia.bim.core;

/** A low steel frame made in the workshop with its pipes behind it. It stands in front of a wall. */
struct ServiceFrame {
  public final id:String;
  public final label:String;
  public final level:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final height:Int;
  /** Height of the storey, so the frame stands on its floor structure. */
  public final elevation:Int;
  /** Side facing the room, where the steel stands. The pipes run in the rest of the depth. */
  public final face:Boundary.Face;
  public final profile:String;
  /** Largest distance between post centres. */
  public final spacing:Int;
  /** Undersides of the rails between the bottom and the top one. */
  public final rails:Array<Int>;

  public function alongX():Bool return face == North || face == South;
  public function run():Int return alongX() ? width : depth;
  public function reach():Int return alongX() ? depth : width;

  public function holds(px:Float, py:Float, pz:Float):Bool
    return px >= x && px <= x + width && py >= y && py <= y + depth && pz >= elevation && pz <= elevation + height;
}
