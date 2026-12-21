package toolpathkit.motion;

import nativekit.scene.GeometryData;
import processkit.session.SimulationAssemblyParts.SimulationAssemblyPart;
import stockkit.CutFrame;
import stockkit.CutMotion;
import stockkit.CutMove;
import stockkit.Stock;
import stockkit.StockColoring;
import stockkit.StockLattice;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.geometry.Point3;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

/**
 * The stock on a simulated machine, cut by the tool as the machine actually moves. Each call to
 * `follow` reads where the tool tip is now and cuts the straight segment from where it was, so the
 * stock records the motion the simulation produced, following error included, not the program.
 *
 * Coordinates are metres in the stock part's frame shifted to its preview centre, the frame its scene
 * geometry uses, so meshes go to the scene unchanged. The spindle part's origin is the gauge line and
 * its +Z runs up the spindle axis; the loaded tool's tip hangs its length below the gauge line. When the
 * stock turns under the spindle (an indexed rotary axis), each segment is cut in the spindle's frame as
 * the stock sees it then.
 */
class MachiningStock {
  /** Grey of stock the tool has not touched, and of cut surfaces, as RGBA. */
  static inline final UNTOUCHED = 0xB4B9BFFF;
  static inline final CUT = 0xE3E6EAFF;
  /** Against a target: surfaces within tolerance, stock left on, and cuts into the part. */
  static inline final ON_TARGET = 0x6FB66FFF;
  static inline final LEFTOVER = 0xE0C040FF;
  static inline final GOUGE = 0xD04040FF;
  /** Deviation below this counts as on target, in metres. */
  public static inline final TOLERANCE = 0.00002;
  /**
	 * Contact below this volume (cubic metres, a thousandth of a cubic millimetre) is the ray stock's
	 * numerical grazing where a move ends at a surface, not a rapid or holder entering the stock.
	 */
  static inline final CONTACT_VOLUME = 1e-12;
  /** Tool motion shorter than this since the last cut is left for the next one, in metres. */
  static inline final MIN_SEGMENT = 1e-6;

  public final stock:Stock;
  /** The finished part on the same lattice, when the job has one. */
  public final target:Null<Stock>;
  /**
   * The finished part's surface area in square metres, 0 without one: what the job machines, so its surface
   * times `TOLERANCE` bounds the volume a cut within tolerance can leave missing from the target.
   */
  public final targetArea:Float;
  /** Contours the stock on its own thread, from snapshots, as it is cut. */
  final meshes:StockMeshes;
  /** The tool in the spindle; nothing cuts until one is loaded. */
  var tool:Null<Tool> = null;
  final stockPart:SimulationAssemblyPart;
  final spindlePart:SimulationAssemblyPart;
  final center:Array<Float>;
  var last:Null<Point3> = null;
  /** Volume removed so far, in cubic metres. */
  public var removed(default, null):Float = 0.0;
  /** Segments that rapid moves cut, and segments whose shank or holder met the stock. */
  public var rapidContacts(default, null):Int = 0;
  /** What those segments cut, in cubic metres. */
  public var rapidVolume(default, null):Float = 0.0;
  public var collisions(default, null):Int = 0;

  /**
	 * `minimum` and `maximum` bound the stock in its part's frame and `center` is that part's preview
	 * centre, in metres. The stock is `stockMesh` (in the part's frame, metres) when given, else that
	 * box. `spacing` is the stock's ray spacing.
	 */
  public function new(minimum:Array<Float>,
      maximum:Array<Float>,
      center:Array<Float>,
      spacing:Float,
      stockPart:SimulationAssemblyPart,
      spindlePart:SimulationAssemblyPart,
      ?targetMesh:{positions:Array<Float>, indices:Array<Int>},
      ?stockMesh:{positions:Array<Float>, indices:Array<Int>}) {
    this.stockPart = stockPart;
    this.spindlePart = spindlePart;
    this.center = center.copy();
    var low = [for (axis in 0...3) minimum[axis] - center[axis]];
    var high = [for (axis in 0...3) maximum[axis] - center[axis]];
    var lattice = StockLattice.covering(low[0], low[1], low[2], high[0], high[1], high[2], spacing);
    // The raw stock is the stock part's own solid when its mesh is known, else its bounding box.
    stock = stockMesh == null ? Stock.box(lattice,
      low[0], low[1], low[2], high[0], high[1], high[2]) : Stock.fromTriangles(lattice,
      [for (index in 0...stockMesh.positions.length) stockMesh.positions[index] - center[index % 3]],
      stockMesh.indices);
    if (targetMesh == null) {
      target = null;
      targetArea = 0.0;
      meshes = new StockMeshes(stock, BySource(_ -> CUT, UNTOUCHED));
    } else {
      // The target is given in the stock part's frame; the stock lives shifted to its centre.
      var positions = [for (index in 0...targetMesh.positions.length) targetMesh.positions[index] - center[index % 3]];
      var finished = Stock.fromTriangles(lattice, positions, targetMesh.indices);
      target = finished;
      targetArea = meshArea(targetMesh.positions, targetMesh.indices);
      meshes = new StockMeshes(stock, ByDeviation(finished, TOLERANCE, ON_TARGET, LEFTOVER, GOUGE));
    }
  }

  static function meshArea(positions:Array<Float>, indices:Array<Int>):Float {
    var area = 0.0, k = 0;
    while (k + 2 < indices.length) {
      var a = 3 * indices[k], b = 3 * indices[k + 1], c = 3 * indices[k + 2];
      var ux = positions[b] - positions[a],
        uy = positions[b + 1] - positions[a + 1],
        uz = positions[b + 2] - positions[a + 2];
      var vx = positions[c] - positions[a],
        vy = positions[c + 1] - positions[a + 1],
        vz = positions[c + 2] - positions[a + 2];
      var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      area += Math.sqrt(nx * nx + ny * ny + nz * nz) / 2;
      k += 3;
    }
    return area;
  }

  /** Puts `next` in the spindle. The tip jumps with the tool's length, so cutting starts afresh. */
  public function load(next:Null<Tool>):Void {
    tool = next;
    last = null;
  }

  /**
	 * Cuts from where the tool tip was at the last call to where it is now. `kind`, `opIndex` and
	 * `provenance` describe the program move under way, for diagnostics and picking.
	 */
  public function follow(kind:MoveKind, opIndex:Int, provenance:Provenance):Void {
    var loaded = tool;
    if (loaded == null) return;
    var tip = toolTip(loaded);
    var start = last;
    last = tip;
    if (start == null) return;
    var dx = tip.x - start.x, dy = tip.y - start.y, dz = tip.z - start.z;
    if (Math.sqrt(dx * dx + dy * dy + dz * dz) < MIN_SEGMENT) {
      last = start;
      return;
    }
    var report = stock.cut([new CutMove(loaded, motion(start, tip), kind, opIndex, provenance)]);
    var volume = report.removedVolume();
    if (volume > 0) meshes.markChanged();
    removed += volume;
    for (outcome in report.rapidContacts(CONTACT_VOLUME)) {
      rapidContacts++;
      rapidVolume += outcome.removed;
    }
    collisions += report.collisions(CONTACT_VOLUME).length;
  }

  /** Whether the stock changed since the last refresh started. */
  public function hasChanged():Bool return meshes.hasChanged();

  /** Starts contouring the stock as it is now, unless a refresh is under way; returns whether it started. */
  public function refreshPreview():Bool return meshes.refresh();

  /**
	 * The chunks finished refreshes rebuilt, as geometry by chunk index, or null when none finished.
	 * `previewChunks` is how many chunks the stock shows as.
	 */
  public function takePreview():Null<Map<Int, GeometryData>> return meshes.take();

  public function previewChunks():Int return meshes.chunks();

  /** The whole stock as it is now, as one mesh: waits for its contouring. */
  public function geometry():GeometryData return meshes.geometry();

  /** The tip of `loaded`, its length below the gauge line, in the stock's frame. */
  function toolTip(loaded:Tool):Point3 {
    var stockPose = stockPart.pose(), spindlePose = spindlePart.pose();
    var down = rotate(spindlePose.rotation, [0.0, 0.0, -loaded.length]);
    var local = inverseRotate(stockPose.rotation,
      [for (axis in 0...3) spindlePose.position[axis] + down[axis] - stockPose.position[axis]]);
    return new Point3(local[0] - center[0], local[1] - center[1], local[2] - center[2]);
  }

  /**
   * The straight cut from `start` to `tip` (stock frame): as it is while the spindle stands along the stock's +Z,
   * else in the spindle's axes as the stock sees them now, about the stock frame's origin.
   */
  function motion(start:Point3, tip:Point3):CutMotion {
    var stockPose = stockPart.pose(), spindlePose = spindlePart.pose();
    function axis(v:Array<Float>):Point3 {
      var local = inverseRotate(stockPose.rotation, rotate(spindlePose.rotation, v));
      return new Point3(local[0], local[1], local[2]);
    }
    var z = axis([0.0, 0.0, 1.0]);
    if (z.z > 1 - 1e-9) return CutMotion.Path(PathGeometry.Line(start, tip));
    var frame = new CutFrame(new Point3(0, 0, 0), axis([1.0, 0.0, 0.0]), axis([0.0, 1.0, 0.0]), z);
    function inFrame(p:Point3):Point3
      return new Point3(p.x * frame.x.x + p.y * frame.x.y + p.z * frame.x.z,
        p.x * frame.y.x + p.y * frame.y.y + p.z * frame.y.z,
        p.x * frame.z.x + p.y * frame.z.y + p.z * frame.z.z);
    return CutMotion.Framed(PathGeometry.Line(inFrame(start), inFrame(tip)), frame);
  }

  static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    var x = q[0], y = q[1], z = q[2], w = q[3];
    var tx = 2 * (y * v[2] - z * v[1]), ty = 2 * (z * v[0] - x * v[2]), tz = 2 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx];
  }

  static function inverseRotate(q:Array<Float>, v:Array<Float>):Array<Float> return rotate([-q[0], -q[1], -q[2], q[3]],
    v);

  /**
	 * How the stock compares with the target: stock left on the part and material cut from it, in
	 * cubic metres, taking each from the grid that sees the most of it (Z sees floors, X and Y walls).
	 */
  public function deviation():{leftover:Float, gouge:Float} {
    var finished = target;
    if (finished == null) throw "The machining job has no target part";
    var leftover = 0.0, gouge = 0.0;
    for (comparison in stock.compareAll(finished)) {
      leftover = Math.max(leftover, comparison.leftoverVolume());
      gouge = Math.max(gouge, comparison.gougeVolume());
    }
    return {leftover: leftover, gouge: gouge};
  }

  public function dispose():Void {
    // The worker reads the target while it contours: stop it first.
    meshes.dispose();
    stock.dispose();
    if (target != null) target.dispose();
  }
}
