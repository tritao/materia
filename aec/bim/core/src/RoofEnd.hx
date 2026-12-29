package materia.bim.core;

/** A full straight eave between two convex corners. A room on that eave
    anchors its treatment independently of coordinates and face ordering. */
struct RoofEnd {
  public final owner:String;
  public final face:String;
  public final horizontal:Bool;
  public final at:Float;
  public final start:Float;
  public final end:Float;
  public final gableId:Null<String>;

  public final slope:Null<SlopeSpec>;
  public final eave:Null<EaveSpec> = null;

  public function x():Float return horizontal ? (start + end) / 2 : at;
  public function y():Float return horizontal ? at : (start + end) / 2;
}

struct GableSpec {
  public final id:String;
  public final owner:String;
  public final face:String;
}

struct SlopeSpec {
  public final id:String;
  public final owner:String;
  public final face:String;
  public final pitch:Int;
}

struct EaveSpec {
  public final id:String;
  public final owner:String;
  public final face:String;
  public final overhang:Int;
}
