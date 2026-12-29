package materia.toolpath.setup;

/** A rectangular clamp or other forbidden volume in work coordinates, metres. */
class Fixture {

  public function new(public final name:String, public final minX:Float, public final maxX:Float,
      public final minY:Float, public final maxY:Float, public final minZ:Float, public final maxZ:Float) {
    if (name == null || name == "" || !Math.isFinite(minX) || !Math.isFinite(maxX)
      || !Math.isFinite(minY) || !Math.isFinite(maxY) || !Math.isFinite(minZ) || !Math.isFinite(maxZ)
      || minX >= maxX || minY >= maxY || minZ >= maxZ) {
      throw "CAM fixture needs a name and ordered finite bounds";
    }
  }
}
