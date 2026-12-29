package materia.bim.core;

/** A straight row of standard base cabinets authored against a wall baseline. */
struct CabinetRun {
  public final id:String;
  public final label:String;
  public final along:Int;
  public final count:Int;
  public final positiveSide:Bool;
}
