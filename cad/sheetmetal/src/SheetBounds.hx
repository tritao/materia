package materia.cad.sheetmetal;

import materia.cad.modeling.Vector;

/** Derived bounds; never stored in the sheet graph. */
class SheetBounds {
  public private(set) var minX:Float = Math.POSITIVE_INFINITY;
  public private(set) var minY:Float = Math.POSITIVE_INFINITY;
  public private(set) var minZ:Float = Math.POSITIVE_INFINITY;
  public private(set) var maxX:Float = Math.NEGATIVE_INFINITY;
  public private(set) var maxY:Float = Math.NEGATIVE_INFINITY;
  public private(set) var maxZ:Float = Math.NEGATIVE_INFINITY;
  public function new() {}
  public function include(point:Vector):Void {
    minX = Math.min(minX, point.x);
    minY = Math.min(minY, point.y);
    minZ = Math.min(minZ, point.z);
    maxX = Math.max(maxX, point.x);
    maxY = Math.max(maxY, point.y);
    maxZ = Math.max(maxZ, point.z);
  }
}
