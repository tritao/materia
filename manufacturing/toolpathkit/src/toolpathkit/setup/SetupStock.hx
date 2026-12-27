package toolpathkit.setup;

/** Optional stock and clamp geometry for validating a placed setup. */
class SetupStock {
  public final fixtures:Array<Fixture>;
  /** Top plane of the sacrificial spoilboard, coincident with the stock bottom. */
  public final spoilboardPlane:Float;

  public function new(public final minX:Float,
      public final maxX:Float,
      public final minY:Float,
      public final maxY:Float,
      public final top:Float,
      public final bottom:Float,
      public final safeZ:Float,
      ?fixtures:Array<Fixture>,
      ?spoilboardPlane:Float,
      public final breakthroughAllowance:Float = 0.0) {
    for (value in [minX,
      maxX, minY, maxY, top, bottom, safeZ]) {
      if (!Math.isFinite(value)) throw "CAM setup needs finite bounds";
    }
    if (minX >= maxX || minY >= maxY
      || bottom >= top || safeZ < top) {
      throw "CAM setup needs ordered stock bounds and safe Z above stock";
    }
    final plane = spoilboardPlane ?? bottom;
    if (!Math.isFinite(plane) || !Math.isFinite(breakthroughAllowance)
      || breakthroughAllowance < 0 || Math.abs(plane - bottom) > 1e-9 || (breakthroughAllowance > 0
      && spoilboardPlane == null)) {
      throw "CAM breakthrough must remain above the declared spoilboard plane";
    }
    this.spoilboardPlane = plane;
    this.fixtures = fixtures?.copy() ?? [];
    for (fixture in this.fixtures) {
      if (fixture == null
        || safeZ <= fixture.maxZ) {
        throw "CAM safe Z must clear every fixture";
      }
    }
  }
}
