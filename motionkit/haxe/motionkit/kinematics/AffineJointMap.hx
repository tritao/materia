package motionkit.kinematics;

/**
  What a solver declares when its joint positions are an exact affine function of the tool position (a Cartesian,
  CoreXY or gantry machine): `joint[j] = offsets[j] + columns[0][j] * x + columns[1][j] * y + columns[2][j] * z`, with
  no tolerance of its own. The forward witness states tool position as an affine function of every joint vector,
  including independently rounded follower rows. It supplies the units and conditioning of a Cartesian lowering budget.
  Joints the position does not move (an extruder driven by path distance, the motor behind it) have zero columns.
**/
class AffineJointMap {
  /** The joints' positions with the tool at the origin. */
  public final offsets:Array<Float>;
  /** Per tool coordinate (x, y, z), each joint's position per metre. */
  public final columns:Array<Array<Float>>;
  /** Tool position at the joint-space reference `offsets`; evaluation stays centered there. */
  public final forwardOrigin:Array<Float>;
  /** Per tool coordinate, metres per joint unit, matching the solver's forward equations. */
  public final forwardRows:Array<Array<Float>>;

  public function new(offsets:Array<Float>,
      columns:Array<Array<Float>>,
      forwardOrigin:Array<Float>,
      forwardRows:Array<Array<Float>>) {
    if (offsets == null || offsets.length == 0 || columns == null || columns.length != 3
      || forwardOrigin == null || forwardOrigin.length != 3 || forwardRows == null || forwardRows.length
      != 3) throw "An affine joint map needs inverse and forward offsets and three coordinate rows";
    for (row in columns.concat(forwardRows)) if (row == null
      || row.length != offsets.length) throw "An affine joint map's rows must cover every joint";
    for (row in [offsets, forwardOrigin].concat(columns).concat(forwardRows)) for (value in row)
      if (!Math.isFinite(value)) throw "Affine joint maps need finite coefficients";
    this.offsets = offsets.copy();
    this.columns = [for (column in columns) column.copy()];
    this.forwardOrigin = forwardOrigin.copy();
    this.forwardRows = [for (row in forwardRows) row.copy()];
  }

  public function jointCount():Int return offsets.length;

  /** The rate of joint `joint` for a tool velocity. */
  public function rate(joint:Int,
      vx:Float, vy:Float,
      vz:Float):Float return columns[0][joint] * vx + columns[1][joint] * vy + columns[2][joint] * vz;

  public function forwardPosition(q:Array<Float>):Array<Float> {
    if (q == null || q.length != jointCount()) throw "Affine forward positions need every joint";
    return [for (axis in 0...3) {
      var value = forwardOrigin[axis];
      for (joint in 0...q.length) value += forwardRows[axis][joint] * (q[joint] - offsets[joint]);
      value;
    }];
  }
}
