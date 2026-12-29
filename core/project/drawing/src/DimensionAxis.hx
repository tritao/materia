package materia.project.drawing;

/** Screen space baseline shared by the dimension label, hit test and input. */
struct DimensionAxis {
  public final x:Float;
  public final y:Float;
  public final horizontal:Bool;
  public final span:Float;

  public function centreX():Float return horizontal ? x + span / 2 : x;
  public function centreY():Float return horizontal ? y : y - span / 2;

  public function resized(pixels:Float, fromEnd:Bool):DimensionAxis {
    final shift = fromEnd ? span - pixels : 0.0;
    return DimensionAxis(x + (horizontal ? shift : 0), y - (horizontal ? 0 : shift), horizontal, pixels);
  }

  public function hit(px:Float, py:Float, minimum:Float):Bool {
    final dx = Math.abs(px - centreX());
    final dy = Math.abs(py - centreY());
    return span >= minimum && (horizontal ? dy : dx) <= 11
      && (horizontal ? dx : dy) <= Math.min(42, span / 2);
  }
}
