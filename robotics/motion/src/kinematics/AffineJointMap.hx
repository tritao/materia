package materia.motion.kinematics;

/** The path coordinates an `AffineJointMap` is over. */
enum AffineCoordinates {
  /** The tool's position (x, y, z): a point path. */
  ToolPoint;
  /** A ruled path's two stations' points (A's x, y, z, then B's): a hot wire's line through two faces (FC-D2). */
  RuledStations;
}

/**
  What a solver declares when its joint positions are an exact affine function of the path's coordinates (a Cartesian,
  CoreXY or gantry machine's tool position; a hot-wire cutter's two stations' points):
  `joint[j] = offsets[j] + sum over c of columns[c][j] * coordinate[c]`, with no tolerance of its own. For tool-point
  maps, the forward witness states tool position as an affine function of every joint vector, including independently
  rounded follower rows, supplying the units and conditioning of a Cartesian lowering budget. Joints the position does
  not move (an extruder driven by path distance, the motor behind it) have zero columns.
 **/
class AffineJointMap {
  /** The joints' positions with the tool at the origin. */
  public final offsets:Array<Float>;
  /** Per path coordinate, each joint's position per metre. */
  public final columns:Array<Array<Float>>;
  /** Tool position at the joint-space reference `offsets`; evaluation stays centered there (tool-point maps). */
  public final forwardOrigin:Array<Float>;
  /** Per tool coordinate, metres per joint unit, matching the solver's forward equations (tool-point maps). */
  public final forwardRows:Array<Array<Float>>;
  /** What the columns are over: three for a tool point, six for a ruled path's stations. */
  public final coordinates:AffineCoordinates;

  public function new(offsets:Array<Float>,
      columns:Array<Array<Float>>,
      ?forwardOrigin:Array<Float>,
      ?forwardRows:Array<Array<Float>>,
      coordinates:AffineCoordinates = ToolPoint) {
    final count = switch coordinates {
      case ToolPoint: 3;
      case RuledStations: 6;
    };
    if (offsets == null || offsets.length == 0 || columns == null
      || columns.length != count) {
      throw 'An affine joint map needs offsets and $count coordinate columns';
    }
    final origin = forwardOrigin ?? [];
    final rows = forwardRows ?? [];
    if (coordinates == ToolPoint && (origin.length != 3
      || rows.length != 3)) {
      throw "An affine joint map needs inverse and forward offsets and three coordinate rows";
    }
    if (coordinates == RuledStations && ((origin.length != 0
      && origin.length != 6) || (rows.length != 0 && rows.length != 6))) {
      throw "Ruled affine forward witness must either be omitted or cover all six station coordinates";
    }
    for (row in columns.concat(rows)) {
      if (row == null
        || row.length != offsets.length) {
        throw "An affine joint map's rows must cover every joint";
      }
    }
    for (row in [offsets, origin].concat(columns).concat(rows)) {
      for (value in row) {
        if (!Math.isFinite(value)) throw "Affine joint maps need finite coefficients";
      }
    }
    this.offsets = offsets.copy();
    this.columns = [for (column in columns) column.copy()];
    this.forwardOrigin = origin.copy();
    this.forwardRows = [for (row in rows) row.copy()];
    this.coordinates = coordinates;
  }

  public function jointCount():Int return offsets.length;

  /** Map coordinates, or their derivatives without position offsets. */
  public function mapCoordinates(values:Array<Float>, positions:Bool = false):Array<Float> {
    if (values == null || values.length != columns.length) throw "Affine coordinates do not match their map";
    for (value in values) {
      if (!Math.isFinite(value)) throw "Affine coordinates must be finite";
    }
    return [for (joint in 0...offsets.length) {
      var value = positions ? offsets[joint] : 0.0;
      for (coordinate in 0...values.length) value += columns[coordinate][joint] * values[coordinate];
      value;
    }];
  }

  /** The rate of joint `joint` for a tool velocity (a tool-point map). */
  public function rate(joint:Int, vx:Float, vy:Float, vz:Float):Float {
    if (coordinates != ToolPoint) throw "A tool velocity's rate needs a tool-point map";
    return columns[0][joint] * vx + columns[1][joint] * vy + columns[2][joint] * vz;
  }

  public function forwardPosition(q:Array<Float>):Array<Float> {
    if (coordinates != ToolPoint) throw "Affine forwardPosition requires a tool-point map";
    if (q == null || q.length != jointCount()) throw "Affine forward positions need every joint";
    return [for (axis in 0...3) {
      var value = forwardOrigin[axis];
      for (joint in 0...q.length) value += forwardRows[axis][joint] * (q[joint] - offsets[joint]);
      value;
    }];
  }
}
