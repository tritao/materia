package materia.toolpath.motion;

import materia.process.session.StockPoseSource;
import materia.spatial.Vec3;
import materia.stock.CutFrame;
import materia.stock.CutMotion;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockColoring;
import materia.stock.StockLattice;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;
import nativekit.scene.GeometryData;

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
class MachiningStock implements std.Disposable {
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
  final center:Array<Float>;
  var last:Null<Vec3> = null;
  /** Volume removed so far, in cubic metres. */
  public private(set) var removed:Float = 0.0;
  /** Segments that rapid moves cut, and segments whose shank or holder met the stock. */
  public private(set) var rapidContacts:Int = 0;
  /** What those segments cut, in cubic metres. */
  public private(set) var rapidVolume:Float = 0.0;
  public private(set) var collisions:Int = 0;

  /**
   * `minimum` and `maximum` bound the stock in its part's frame and `center` is that part's preview
   * centre, in metres. The stock is `stockMesh` (in the part's frame, metres) when given, else that
   * box. `spacing` is the stock's ray spacing.
   */
  public function new(minimum:Array<Float>,
      maximum:Array<Float>,
      center:Array<Float>,
      spacing:Float,
      final stockPart:StockPoseSource,
      final spindlePart:StockPoseSource,
      ?meshData:{
        ?targetMesh:{positions:Array<Float>, indices:Array<Int>},
        ?stockMesh:{positions:Array<Float>, indices:Array<Int>}
      }) {
    final targetMesh = meshData?.targetMesh;
    final stockMesh = meshData?.stockMesh;
    this.center = center.copy();
    final low = [for (axis in 0...3) minimum[axis] - center[axis]];
    final high = [for (axis in 0...3) maximum[axis] - center[axis]];
    final lattice = StockLattice.covering(low[0], low[1], low[2], high[0], high[1], high[2], spacing);
    // The raw stock is the stock part's own solid when its mesh is known, else its bounding box.
    stock = stockMesh == null ? Stock.box(lattice,
      low[0], low[1], low[2], high[0], high[1], high[2]) : Stock.fromTriangles(lattice,
      [for (index in 0...stockMesh.positions.length) stockMesh.positions[index] - center[index % 3]],
      stockMesh.indices);
    if (targetMesh == null) {
      target = null;
      targetArea = 0.0;
      meshes = StockMeshes(stock, BySource(_ -> CUT, UNTOUCHED));
    } else {
      // The target is given in the stock part's frame; the stock lives shifted to its centre.
      final positions =
        [for (index in 0...targetMesh.positions.length) targetMesh.positions[index] - center[index % 3]];
      final finished = Stock.fromTriangles(lattice, positions, targetMesh.indices);
      target = finished;
      targetArea = meshArea(targetMesh.positions, targetMesh.indices);
      meshes = StockMeshes(stock, ByDeviation(finished, TOLERANCE, ON_TARGET, LEFTOVER, GOUGE));
    }
  }

  static function meshArea(positions:Array<Float>, indices:Array<Int>):Float {
    var area = 0.0;
    var k = 0;
    while (k + 2 < indices.length) {
      final a = 3 * indices[k];
      final b = 3 * indices[k + 1];
      final c = 3 * indices[k + 2];
      final ux = positions[b] - positions[a];
      final uy = positions[b + 1] - positions[a + 1];
      final uz = positions[b + 2] - positions[a + 2];
      final vx = positions[c] - positions[a];
      final vy = positions[c + 1] - positions[a + 1];
      final vz = positions[c + 2] - positions[a + 2];
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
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
    final loaded = tool;
    if (loaded == null) return;
    final tip = toolTip(loaded);
    final start = last;
    last = tip;
    if (start == null) return;
    final dx = tip.x - start.x;
    final dy = tip.y - start.y;
    final dz = tip.z - start.z;
    if (Math.sqrt(dx * dx + dy * dy + dz * dz) < MIN_SEGMENT) {
      last = start;
      return;
    }
    final report = stock.cut([CutMove(loaded, motion(start, tip), kind, opIndex, provenance)]);
    final volume = report.removedVolume();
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
  function toolTip(loaded:Tool):Vec3 {
    final stockPose = stockPart.pose();
    final spindlePose = spindlePart.pose();
    final down = rotate(spindlePose.rotation, [0.0, 0.0, -loaded.length]);
    final local = inverseRotate(stockPose.rotation,
      [for (axis in 0...3) spindlePose.position[axis] + down[axis] - stockPose.position[axis]]);
    return Vec3(local[0] - center[0], local[1] - center[1], local[2] - center[2]);
  }

  /**
   * The straight cut from `start` to `tip` (stock frame): as it is while the spindle stands along the stock's +Z,
   * else in the spindle's axes as the stock sees them now, about the stock frame's origin.
   */
  function motion(start:Vec3, tip:Vec3):CutMotion {
    final stockPose = stockPart.pose();
    final spindlePose = spindlePart.pose();
    function axis(v:Array<Float>):Vec3 {
      final local = inverseRotate(stockPose.rotation, rotate(spindlePose.rotation, v));
      return Vec3(local[0], local[1], local[2]);
    }
    final z = axis([0.0, 0.0, 1.0]);
    if (z.z > 1 - 1e-9) return CutMotion.Path(PathGeometry.Line(start, tip));
    final frame = CutFrame(Vec3(0, 0, 0), axis([1.0, 0.0, 0.0]), axis([0.0, 1.0, 0.0]), z);
    function inFrame(p:Vec3):Vec3
      return Vec3(p.x * frame.x.x + p.y * frame.x.y + p.z * frame.x.z,
        p.x * frame.y.x + p.y * frame.y.y + p.z * frame.y.z,
        p.x * frame.z.x + p.y * frame.z.y + p.z * frame.z.z);
    return CutMotion.Framed(PathGeometry.Line(inFrame(start), inFrame(tip)), frame);
  }

  static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    final tx = 2 * (y * v[2] - z * v[1]);
    final ty = 2 * (z * v[0] - x * v[2]);
    final tz = 2 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx];
  }

  static function inverseRotate(q:Array<Float>, v:Array<Float>):Array<Float> return rotate([-q[0], -q[1], -q[2], q[3]],
    v);

  /**
   * How the stock compares with the target: stock left on the part and material cut from it, in
   * cubic metres, taking each from the grid that sees the most of it (Z sees floors, X and Y walls).
   */
  public function deviation():{leftover:Float, gouge:Float} {
    final finished = target;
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
    target?.dispose();
  }
}
