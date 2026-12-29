package materia.bim.core;

/** The space kept in a wall for an electrical board or a telecom cabinet. The supplier's box must fit inside it. */
struct ServiceBox {
  public final id:String;
  public final label:String;
  public final level:String;
  public final x:Int;
  public final y:Int;
  /** Underside in world height, like the service points. */
  public final z:Int;
  public final width:Int;
  public final depth:Int;
  public final height:Int;
  /** Module spaces for breakers. Zero for a telecom cabinet. */
  public final spaces:Int;

  public function holds(px:Float, py:Float, pz:Float):Bool
    return px >= x && px <= x + width && py >= y && py <= y + depth && pz >= z && pz <= z + height;
}
