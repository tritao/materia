package materia.motion.path;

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
  /**
   * Continuous bound on how far either station of a quintic is from this primitive on [from,to], metres. Controls are
   * six rows of six Bernstein ordinates, in the order of the coordinates. Infinity means no proof.
   */
  function stationErrorBound(control:Array<Array<Float>>, from:Float, to:Float):Float;
}
