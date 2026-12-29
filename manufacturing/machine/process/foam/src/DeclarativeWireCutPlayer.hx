package materia.machine.process.foam;

import materia.process.session.AssemblyRobot;
import materia.process.session.SessionMember;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.spatial.Vec3;
import materia.stock.CutMotion;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockColoring;
import materia.stock.StockLattice;
import materia.stock.StockSnapshot;
import materia.stock.WireSweep;
import materia.toolpath.motion.StockMeshes;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;
import nativekit.sim.SimSession;

/** Tower axis-to-joint binding (`x`, `y`, `u`, `v`) for a declarative hot-wire foam cutting job. */
struct DeclarativeWireCutAxis {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Foam blank dimensions (mm) for a declarative hot-wire job. */
struct DeclarativeWireCutStock {
  public final label:String;
  public final material:String;
  public final xMm:Float;
  public final yMm:Float;
  public final spanMm:Float;
  public final originMm:Array<Float>;
}

/** Hot-wire process parameters (mm, °C, mm/min) for a declarative hot-wire job. */
struct DeclarativeWireCutWire {
  public final label:String;
  public final diameterMm:Float;
  public final temperatureC:Float;
  public final kerfMm:Float;
  public final feedrateMmMin:Float;
}

/** Synchronized 4-axis waypoint (`left = [x, y]`, `right = [u, v]` in mm). */
struct DeclarativeWireCutWaypoint {
  public final id:String;
  public final leftMm:Array<Float>;
  public final rightMm:Array<Float>;
}

/** Named 4-axis cut path for a declarative hot-wire job. */
struct DeclarativeWireCutPath {
  public final id:String;
  public final label:String;
  public final waypoints:Array<DeclarativeWireCutWaypoint>;
}

/** Pure domain specification for running a declarative `wireCutJob` `.job.hxon` in Play Mode. */
struct DeclarativeWireCutJob {
  public final label:String;
  public final axes:Array<DeclarativeWireCutAxis>;
  public final stock:DeclarativeWireCutStock;
  public final wire:DeclarativeWireCutWire;
  public final cuts:Array<DeclarativeWireCutPath>;
}

private typedef WireSegment = {
  final leftFrom:Vec3;
  final rightFrom:Vec3;
  final leftTo:Vec3;
  final rightTo:Vec3;
  final cutId:String;
  final line:Int;
}

private typedef BoundWireJoint = {
  final axis:String;
  final index:Int;
  final lower:Float;
  final upper:Float;
}

/**
 * Live Play Mode & MuJoCo executor for declarative 4-axis `wireCutJob` overlays on ADR-006 foam cutters.
 *
 * Advances synchronized left `(X, Y)` and right `(U, V)` tower coordinates along every declared cut path,
 * sweeps a real ruled `materia.stock.WireSweep` surface with kerf radius through a `materia.stock.Stock` EPS foam
 * block on every simulation tick, and actuates any bound kinematic tower joints on the `AssemblyRobot`.
 */
class DeclarativeWireCutPlayer implements SessionMember {
  static inline final MM_TO_M = 0.001;
  static inline final DEFAULT_SPACING_M = 0.0015;
  static inline final WIRE_SWEEP_TOLERANCE_M = 0.0002;
  static inline final STOCK_REFRESH_S = 0.1;
  static inline final FOAM_UNTOUCHED_RGBA = 0xE6ECF2FF;
  static inline final FOAM_CUT_RGBA = 0xCFE3F5FF;

  public final stock:Stock;
  public final initialVolume:Float;
  public var remainingVolume:Float {
    get return disposed ? 0.0 : stock.volume();
  }
  public private(set) var removedVolume:Float = 0.0;
  public private(set) var slabCount:Int = 0;
  public private(set) var completedSegments:Int = 0;
  public var totalSegments:Int {
    get return segments.length;
  }
  public var progress:Float {
    get return segments.length == 0 ? 1.0 : completedSegments / segments.length;
  }
  public private(set) var activeCutId:Null<String> = null;
  public private(set) var wireTemperatureC:Float;
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var failure:Null<String> = null;
  public private(set) var finished:Bool = false;
  public private(set) var jointCommandsSent:Int = 0;
  public private(set) var leftGuidePosition:Vec3;
  public private(set) var rightGuidePosition:Vec3;

  final meshes:StockMeshes;
  final initialSnapshot:StockSnapshot;
  final wireTool:Tool;
  final kerfRadiusM:Float;
  final feedMps:Float;
  final segments:Array<WireSegment>;
  final boundJoints:Array<BoundWireJoint>;
  var segIndex:Int = 0;
  var segFraction:Float = 0.0;
  var shownAt:Float = Math.NEGATIVE_INFINITY;
  var disposed:Bool = false;

  public function new(public final job:DeclarativeWireCutJob, final robot:AssemblyRobot, final session:SimSession) {
    wireTemperatureC = job.wire.temperatureC;
    kerfRadiusM = Math.max(0.00015, job.wire.kerfMm * 0.5 * MM_TO_M);
    feedMps = Math.max(0.001, (job.wire.feedrateMmMin / 60.0) * MM_TO_M);
    wireTool = Tool(0, 0.0, Math.max(0.0001, job.wire.diameterMm * MM_TO_M));

    // Stock block in foam-cutter coordinates: X = chord, Y = wire span, Z = vertical tower height.
    final sx = Math.max(0.01, job.stock.xMm * MM_TO_M);
    final span = Math.max(0.02, job.stock.spanMm * MM_TO_M);
    final sy = Math.max(0.01, job.stock.yMm * MM_TO_M);
    final maxSpan = Math.max(sx, span);
    final spacing = Math.min(kerfRadiusM * 3.0, Math.max(DEFAULT_SPACING_M, maxSpan / 200.0));
    final lattice = StockLattice.covering(0.0, 0.0, 0.0, sx, span, sy, spacing);
    stock = Stock.box(lattice, 0.0, 0.0, 0.0, sx, span, sy);
    initialSnapshot = stock.snapshot();
    initialVolume = stock.volume();
    meshes = StockMeshes(stock, BySource(_ -> FOAM_CUT_RGBA, FOAM_UNTOUCHED_RGBA));

    segments = buildSegments(job, span);
    boundJoints = resolveBoundJoints(job, robot);
    leftGuidePosition = segments.length > 0 ? segments[0].leftFrom : Vec3(0.0, 0.0, 0.0);
    rightGuidePosition = segments.length > 0 ? segments[0].rightFrom : Vec3(0.0, span, 0.0);
  }

  public function feed():Void {
    if (disposed || failure != null || finished) return;
    if (segments.length == 0) {
      finished = true;
      return;
    }
    final dt = session.fixedTimestep();
    elapsedSeconds += dt;
    var remainingTime = dt;
    while (remainingTime > 1e-9 && segIndex < segments.length) {
      final seg = segments[segIndex];
      activeCutId = seg.cutId;
      final leftLen = distance(seg.leftFrom, seg.leftTo);
      final rightLen = distance(seg.rightFrom, seg.rightTo);
      final maxLen = Math.max(leftLen, rightLen);
      if (maxLen < 1e-9) {
        leftGuidePosition = seg.leftTo;
        rightGuidePosition = seg.rightTo;
        segIndex++;
        segFraction = 0.0;
        completedSegments = segIndex;
        continue;
      }

      final prevL = interpolate(seg.leftFrom, seg.leftTo, segFraction);
      final prevR = interpolate(seg.rightFrom, seg.rightTo, segFraction);
      final fracStep = Math.max(1e-6, (feedMps * remainingTime) / maxLen);
      final fracLeft = 1.0 - segFraction;
      final advanceFrac = Math.min(fracLeft, fracStep);
      final nextFrac = segFraction + advanceFrac;
      final nextL = interpolate(seg.leftFrom, seg.leftTo, nextFrac);
      final nextR = interpolate(seg.rightFrom, seg.rightTo, nextFrac);
      remainingTime -= (advanceFrac * maxLen) / feedMps;

      final sweep = WireSweep(prevL, prevR, nextL, nextR, kerfRadiusM, WIRE_SWEEP_TOLERANCE_M);
      final report = stock.cut([
        CutMove(wireTool, CutMotion.Wire(sweep), MoveKind.Cut, segIndex, Provenance(seg.line, 0, 0))
      ]);
      slabCount++;
      final vol = report.removedVolume();
      if (vol > 0.0) {
        removedVolume += vol;
        meshes.markChanged();
      }

      leftGuidePosition = nextL;
      rightGuidePosition = nextR;
      if (nextFrac >= 1.0 - 1e-9) {
        segIndex++;
        segFraction = 0.0;
        completedSegments = segIndex;
      } else {
        segFraction = nextFrac;
      }
    }
    if (segIndex >= segments.length) finished = true;
    commandRobotJoints(leftGuidePosition, rightGuidePosition);
  }

  public function beforeReset():Void {}

  public function reset():Void {
    if (disposed) return;
    stock.restore(initialSnapshot);
    meshes.markChanged();
    segIndex = 0;
    segFraction = 0.0;
    completedSegments = 0;
    removedVolume = 0.0;
    slabCount = 0;
    elapsedSeconds = 0.0;
    activeCutId = null;
    failure = null;
    finished = false;
    jointCommandsSent = 0;
    shownAt = Math.NEGATIVE_INFINITY;
    final span = job.stock.spanMm * MM_TO_M;
    leftGuidePosition = segments.length > 0 ? segments[0].leftFrom : Vec3(0.0, 0.0, 0.0);
    rightGuidePosition = segments.length > 0 ? segments[0].rightFrom : Vec3(0.0, span, 0.0);
    commandRobotJoints(leftGuidePosition, rightGuidePosition);
  }

  public function present():Void {
    if (disposed) return;
    _ = meshes.take();
    final now = session.simulationTime();
    if (meshes.hasChanged() && (now - shownAt >= STOCK_REFRESH_S || now < shownAt) && meshes.refresh()) {
      shownAt = now;
    }
  }

  public function dispose(?releases:Array<() -> Void>):Void {
    if (disposed) return;
    disposed = true;
    final cleanup = () -> {
      meshes.dispose();
      initialSnapshot.dispose();
      stock.dispose();
    };
    if (releases == null) cleanup();
    else releases.push(cleanup);
  }

  function commandRobotJoints(left:Vec3, right:Vec3):Void {
    if (boundJoints.length == 0) return;
    final targets:Array<JointTarget> = [];
    for (bound in boundJoints) {
      final raw = switch bound.axis {
        case "x": left.x;
        case "y": left.z;
        case "u": right.x;
        case "v": right.z;
        default: 0.0;
      };
      final clamped = Math.max(bound.lower, Math.min(bound.upper, raw));
      targets.push(JointTarget.position(bound.index, clamped));
    }
    if (targets.length > 0) {
      robot.robot.submit(RobotCommand.JointTargets(targets, null));
      jointCommandsSent++;
    }
  }

  static function resolveBoundJoints(job:DeclarativeWireCutJob, robot:AssemblyRobot):Array<BoundWireJoint> {
    final result:Array<BoundWireJoint> = [];
    final joints = robot.model.joints;
    for (axis in job.axes) {
      final jointId = axis.joint;
      if (jointId == null) continue;
      for (idx in 0...joints.length) {
        final j = joints[idx];
        if (j.id == jointId) {
          result.push({axis: axis.name, index: idx, lower: j.limits.lower, upper: j.limits.upper});
          break;
        }
      }
    }
    return result;
  }

  static function distance(a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  static function interpolate(a:Vec3, b:Vec3, t:Float):Vec3 {
    final u = Math.max(0.0, Math.min(1.0, t));
    return Vec3(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u, a.z + (b.z - a.z) * u);
  }

  static function buildSegments(job:DeclarativeWireCutJob, spanM:Float):Array<WireSegment> {
    final out:Array<WireSegment> = [];
    var lineNum = 1;
    for (cut in job.cuts) {
      for (i in 0...(cut.waypoints.length - 1)) {
        final a = cut.waypoints[i];
        final b = cut.waypoints[i + 1];
        out.push({
          leftFrom: Vec3(a.leftMm[0] * MM_TO_M, 0.0, a.leftMm[1] * MM_TO_M),
          rightFrom: Vec3(a.rightMm[0] * MM_TO_M, spanM, a.rightMm[1] * MM_TO_M),
          leftTo: Vec3(b.leftMm[0] * MM_TO_M, 0.0, b.leftMm[1] * MM_TO_M),
          rightTo: Vec3(b.rightMm[0] * MM_TO_M, spanM, b.rightMm[1] * MM_TO_M),
          cutId: cut.id,
          line: lineNum++
        });
      }
    }
    return out;
  }
}
