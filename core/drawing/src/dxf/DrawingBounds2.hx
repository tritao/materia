package materia.drawing.dxf;

/** Derived 2D drawing bounds in millimetres. */
class DrawingBounds2 {
  public private(set) var minX:Float = Math.POSITIVE_INFINITY;
  public private(set) var minY:Float = Math.POSITIVE_INFINITY;
  public private(set) var maxX:Float = Math.NEGATIVE_INFINITY;
  public private(set) var maxY:Float = Math.NEGATIVE_INFINITY;

  public function new() {}

  public function include(x:Float, y:Float):Void {
    minX = Math.min(minX, x);
    minY = Math.min(minY, y);
    maxX = Math.max(maxX, x);
    maxY = Math.max(maxY, y);
  }
}
