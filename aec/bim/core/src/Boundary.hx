package materia.bim.core;

enum Face {
  South;
  East;
  North;
  West;
}

/** One span oriented west to east or south to north. A null neighbor denotes exposure. */
struct Boundary {
  public final levelId:String;
  public final owner:String;
  public final face:Face;
  public final neighbor:Null<String>;
  public final x1:Int;
  public final y1:Int;
  public final x2:Int;
  public final y2:Int;
  public function lengthMm():Int return x1 == x2 ? y2 - y1 : x2 - x1;
}
