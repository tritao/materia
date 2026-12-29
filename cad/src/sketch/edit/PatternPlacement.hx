package materia.cad.sketch.edit;

/** Rigid transform of a seed instance, shared by ghost geometry and committed copies. */
class PatternPlacement {
  public final cosine:Float;
  public final sine:Float;
  public final dx:Float;
  public final dy:Float;

  public function new(x:Float, y:Float, angle:Float, index:Int) {
    cosine = Math.cos(angle * index);
    sine = Math.sin(angle * index);
    dx = angle == 0 ? x * index : x - x * cosine + y * sine;
    dy = angle == 0 ? y * index : y - x * sine - y * cosine;
  }

  public inline function x(a:Float, b:Float):Float return a * cosine - b * sine + dx;
  public inline function y(a:Float, b:Float):Float return a * sine + b * cosine + dy;
  public function point(at:Array<Float>):Array<Float> return [x(at[0], at[1]), y(at[0], at[1])];
}
