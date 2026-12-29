package materia.bim.core;

/** A ceiling frame's underside is measured above its storey datum, in mm. */
struct Ceiling {
  public final source:String;
  public final elevation:Int;
  public final lining:String;
  public final insulation:Int;
  public final direction:String;
  public function board():Float return if (lining == "gypsum") 12.5 else if (lining == "mgo") 12.0 else 0.0;
}
