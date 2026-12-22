package motionkit.path;

/**
 * A straight wire through two physical station points. Coordinates are
 * [Ax,Ay,Az,Bx,By,Bz] in the motion frame; derivatives use common path
 * distance. Each side advances at constant arc-length fraction within a
 * primitive. The pose is A with tool Z along B-A, free about that axis.
 */
interface RuledPathPrimitive extends PosePrimitive {
  function stationCoordinatesAt(distance:Float):Array<Float>;
  function stationRatesAt(distance:Float):Array<Float>;
  function stationSecondAt(distance:Float):Array<Float>;
  /** Both station trajectories are straight, including a stationary side. */
  function stationsLinear():Bool;
}
