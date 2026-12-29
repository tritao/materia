package materia.toolpath.motion;

import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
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
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import nativekit.sim.SimSession;

/** Axis-to-joint binding for a declarative CNC machining job. */
struct DeclarativeCncAxis {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Stock blank dimensions (mm) and material for a declarative CNC machining job. */
struct DeclarativeCncStock {
  public final label:String;
  public final material:String;
  public final xMm:Float;
  public final yMm:Float;
  public final zMm:Float;
  public final originMm:Array<Float>;
}

/** Cutting tool definition (mm, rpm) for a declarative CNC machining job. */
struct DeclarativeCncTool {
  public final id:String;
  public final label:String;
  public final diameterMm:Float;
  public final flutes:Int;
  public final rpm:Float;
}

/** Cutting operation (mm, mm/min) for a declarative CNC machining job. */
struct DeclarativeCncOperation {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final toolId:String;
  public final feedrateMmMin:Float;
  public final depthMm:Float;
  public final stepdownMm:Null<Float>;
  public final boundsXMm:Null<Float>;
  public final boundsYMm:Null<Float>;
}

/** Pure domain specification for running a declarative `.job.hxon` machining job in Play Mode. */
struct DeclarativeCncJob {
  public final label:String;
  public final spindleOccurrence:Null<String>;
  public final axes:Array<DeclarativeCncAxis>;
  public final stock:DeclarativeCncStock;
  public final tools:Array<DeclarativeCncTool>;
  public final operations:Array<DeclarativeCncOperation>;
}

private typedef CncSegment = {
  final from:Vec3;
  final to:Vec3;
  final speedMps:Float;
  final kind:MoveKind;
  final toolId:String;
  final opId:String;
  final opIndex:Int;
  final line:Int;
}

private typedef BoundJoint = {
  final axis:String;
  final index:Int;
  final lower:Float;
  final upper:Float;
}

/**
 * Live Play Mode & MuJoCo executor for declarative `.job.hxon` machining jobs on ADR-006 assemblies.
 *
 * Synthesizes 3D cutting toolpaths from declarative operations (`facing`, `pocket`, `drill`, `profile`),
 * removes volumetric material from a real `materia.stock.Stock` blank on every simulation tick, and drives
 * all bound kinematic joints (`j_x_axis`, `j_y_axis`, `j_z_axis`) on the simulated `AssemblyRobot`.
 */
class DeclarativeCncPlayer implements SessionMember {
  static inline final MM_TO_M = 0.001;
  static inline final DEFAULT_SPACING_M = 0.002;
  static inline final RAPID_SPEED_MPS = 0.15;
  static inline final STOCK_REFRESH_S = 0.1;
  static inline final UNTOUCHED_RGBA = 0xB4B9BFFF;
  static inline final CUT_RGBA = 0xE3E6EAFF;

  public final stock:Stock;
  public final initialVolume:Float;
  public var remainingVolume:Float {
    get return disposed ? 0.0 : stock.volume();
  }
  public private(set) var removedVolume:Float = 0.0;
  public private(set) var completedSegments:Int = 0;
  public var totalSegments:Int {
    get return segments.length;
  }
  public var progress:Float {
    get return segments.length == 0 ? 1.0 : completedSegments / segments.length;
  }
  public private(set) var activeOperationId:Null<String> = null;
  public private(set) var activeToolId:Null<String> = null;
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var failure:Null<String> = null;
  public private(set) var finished:Bool = false;
  public private(set) var jointCommandsSent:Int = 0;
  public private(set) var tipPosition:Vec3;

  final meshes:StockMeshes;
  final initialSnapshot:StockSnapshot;
  final toolsById = Map<String, Tool>();
  final segments:Array<CncSegment>;
  final boundJoints:Array<BoundJoint>;
  final stockSizeM:Array<Float>;
  final gcodeSource:String;
  var segIndex:Int = 0;
  var segOffsetM:Float = 0.0;
  var shownAt:Float = Math.NEGATIVE_INFINITY;
  var disposed:Bool = false;

  public function new(public final job:DeclarativeCncJob, final robot:AssemblyRobot, final session:SimSession,
      _context:Null<SessionBuildContext>) {

    final sx = Math.max(0.005, job.stock.xMm * MM_TO_M);
    final sy = Math.max(0.005, job.stock.yMm * MM_TO_M);
    final sz = Math.max(0.002, job.stock.zMm * MM_TO_M);
    stockSizeM = [sx, sy, sz];

    final maxSpan = Math.max(sx, sy);
    final spacing = Math.max(DEFAULT_SPACING_M, maxSpan / 120.0);
    final lattice = StockLattice.covering(0.0, 0.0, 0.0, sx, sy, sz, spacing);
    stock = Stock.box(lattice, 0.0, 0.0, 0.0, sx, sy, sz);
    initialSnapshot = stock.snapshot();
    initialVolume = stock.volume();
    meshes = StockMeshes(stock, BySource(_ -> CUT_RGBA, UNTOUCHED_RGBA));

    var toolNum = 1;
    for (t in job.tools) {
      final diaM = Math.max(0.0005, t.diameterMm * MM_TO_M);
      final fluteLen = Math.max(sz + 0.015, diaM * 4.0);
      toolsById.set(t.id, Tool.shaped(toolNum++, fluteLen, CutterProfile.flat(diaM, fluteLen), t.flutes));
    }

    final built = buildToolpath(job, sx, sy, sz);
    segments = built.segments;
    gcodeSource = built.gcode;
    boundJoints = resolveBoundJoints(job, robot);
    tipPosition = segments.length > 0 ? segments[0].from : Vec3(0.0, 0.0, sz);
  }

  public function sourceText():String return gcodeSource;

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
      activeOperationId = seg.opId;
      activeToolId = seg.toolId;
      final dx = seg.to.x - seg.from.x;
      final dy = seg.to.y - seg.from.y;
      final dz = seg.to.z - seg.from.z;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (len < 1e-9) {
        tipPosition = seg.to;
        segIndex++;
        segOffsetM = 0.0;
        completedSegments = segIndex;
        continue;
      }
      final prevPos = interpolate(seg.from, seg.to, segOffsetM / len);
      final stepDist = Math.max(1e-6, seg.speedMps * remainingTime);
      final distLeft = len - segOffsetM;
      final advance = Math.min(distLeft, stepDist);
      final nextOffset = segOffsetM + advance;
      final nextPos = interpolate(seg.from, seg.to, nextOffset / len);
      remainingTime -= advance / Math.max(1e-6, seg.speedMps);

      if (seg.kind == MoveKind.Cut) {
        final tool = toolsById.get(seg.toolId);
        if (tool != null) {
          final report = stock.cut([
            CutMove(tool, CutMotion.Path(PathGeometry.Line(prevPos, nextPos)), seg.kind, seg.opIndex,
              Provenance(seg.line, 0, 0))
          ]);
          final vol = report.removedVolume();
          if (vol > 0.0) {
            removedVolume += vol;
            meshes.markChanged();
          }
        }
      }

      tipPosition = nextPos;
      if (nextOffset >= len - 1e-9) {
        segIndex++;
        segOffsetM = 0.0;
        completedSegments = segIndex;
      } else {
        segOffsetM = nextOffset;
      }
    }
    if (segIndex >= segments.length) finished = true;
    commandRobotJoints(tipPosition);
  }

  public function beforeReset():Void {}

  public function reset():Void {
    if (disposed) return;
    stock.restore(initialSnapshot);
    meshes.markChanged();
    segIndex = 0;
    segOffsetM = 0.0;
    completedSegments = 0;
    removedVolume = 0.0;
    elapsedSeconds = 0.0;
    activeOperationId = null;
    activeToolId = null;
    failure = null;
    finished = false;
    jointCommandsSent = 0;
    shownAt = Math.NEGATIVE_INFINITY;
    tipPosition = segments.length > 0 ? segments[0].from : Vec3(0.0, 0.0, stockSizeM[2]);
    commandRobotJoints(tipPosition);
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

  function commandRobotJoints(tip:Vec3):Void {
    if (boundJoints.length == 0) return;
    final targets:Array<JointTarget> = [];
    for (bound in boundJoints) {
      final raw = switch bound.axis {
        case "x": tip.x - stockSizeM[0] * 0.5;
        case "y": tip.y - stockSizeM[1] * 0.5;
        case "z": tip.z - stockSizeM[2];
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

  static function resolveBoundJoints(job:DeclarativeCncJob, robot:AssemblyRobot):Array<BoundJoint> {
    final result:Array<BoundJoint> = [];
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

  static function interpolate(a:Vec3, b:Vec3, t:Float):Vec3 {
    final u = Math.max(0.0, Math.min(1.0, t));
    return Vec3(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u, a.z + (b.z - a.z) * u);
  }

  static function buildToolpath(job:DeclarativeCncJob, sx:Float, sy:Float, sz:Float):{
    segments:Array<CncSegment>,
    gcode:String
  } {
    final segments:Array<CncSegment> = [];
    final lines:Array<String> = ['; Declarative CNC Job: ${job.label}', "G90 G21"];
    final toolDiaById = Map<String, Float>();
    for (t in job.tools) toolDiaById.set(t.id, Math.max(0.001, t.diameterMm * MM_TO_M));

    final clearanceZ = sz + 0.005;
    final cx = sx * 0.5;
    final cy = sy * 0.5;
    var cursor:Null<Vec3> = null;
    var opIdx = 0;

    function pushMove(to:Vec3, speed:Float, kind:MoveKind, toolId:String, opId:String):Void {
      final from = cursor ?? to;
      if (cursor != null) {
        final g = kind == MoveKind.Cut ? "G1" : "G0";
        final lineNum = lines.length + 1;
        lines.push('$g X${(to.x * 1000.0).roundTo(2)} Y${(to.y * 1000.0).roundTo(2)} Z${(to.z * 1000.0).roundTo(2)}');
        segments.push({
          from: from,
          to: to,
          speedMps: speed,
          kind: kind,
          toolId: toolId,
          opId: opId,
          opIndex: opIdx,
          line: lineNum
        });
      }
      cursor = to;
    }

    for (op in job.operations) {
      final dia = toolDiaById.get(op.toolId) ?? 0.006;
      final feedMps = Math.max(0.001, (op.feedrateMmMin / 60.0) * MM_TO_M);
      final depth = Math.min(sz, Math.max(0.0005, op.depthMm * MM_TO_M));
      final stepdown = Math.max(0.0005, (op.stepdownMm ?? op.depthMm) * MM_TO_M);
      final bx = Math.min(sx, Math.max(dia, (op.boundsXMm ?? job.stock.xMm) * MM_TO_M));
      final by = Math.min(sy, Math.max(dia, (op.boundsYMm ?? job.stock.yMm) * MM_TO_M));
      lines.push('; Operation ${op.id}: ${op.label} (${op.kind})');

      switch op.kind {
        case "facing":
          final stepover = Math.max(dia * 0.7, 0.002);
          final x0 = Math.max(0.0, cx - bx * 0.5);
          final x1 = Math.min(sx, cx + bx * 0.5);
          final y0 = Math.max(dia * 0.5, cy - by * 0.5 + dia * 0.5);
          final y1 = Math.min(sy - dia * 0.5, cy + by * 0.5 - dia * 0.5);
          var zCut = sz - stepdown;
          while (zCut >= sz - depth - 1e-6) {
            final zTarget = Math.max(sz - depth, zCut);
            if (cursor == null) {
              cursor = Vec3(x0, y0, zTarget);
            } else {
              pushMove(Vec3(x0, y0, clearanceZ), RAPID_SPEED_MPS, MoveKind.Rapid, op.toolId, op.id);
              pushMove(Vec3(x0, y0, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            }
            var y = y0;
            var dir = 1;
            while (y <= y1 + 1e-6) {
              final endX = dir > 0 ? x1 : x0;
              pushMove(Vec3(endX, y, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
              y += stepover;
              if (y <= y1 + 1e-6) {
                pushMove(Vec3(endX, Math.min(y, y1), zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
              }
              dir = -dir;
            }
            zCut -= stepdown;
          }
        case "pocket":
          final hx = Math.max(dia * 0.5, bx * 0.5 - dia * 0.5);
          final hy = Math.max(dia * 0.5, by * 0.5 - dia * 0.5);
          var zCut = sz - stepdown;
          while (zCut >= sz - depth - 1e-6) {
            final zTarget = Math.max(sz - depth, zCut);
            pushMove(Vec3(cx - hx, cy - hy, clearanceZ), RAPID_SPEED_MPS, MoveKind.Rapid, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy - hy, zTarget), feedMps * 0.5, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx + hx, cy - hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx + hx, cy + hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy + hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy - hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            zCut -= stepdown;
          }
        case "drill":
          final hx = bx * 0.5;
          final hy = by * 0.5;
          final holes = [
            Vec3(cx - hx, cy - hy, 0.0),
            Vec3(cx + hx, cy - hy, 0.0),
            Vec3(cx + hx, cy + hy, 0.0),
            Vec3(cx - hx, cy + hy, 0.0)
          ];
          final zBottom = Math.max(0.0, sz - depth);
          for (h in holes) {
            pushMove(Vec3(h.x, h.y, clearanceZ), RAPID_SPEED_MPS, MoveKind.Rapid, op.toolId, op.id);
            pushMove(Vec3(h.x, h.y, zBottom), feedMps * 0.6, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(h.x, h.y, clearanceZ), RAPID_SPEED_MPS, MoveKind.Retract, op.toolId, op.id);
          }
        default:
          // profile
          final hx = bx * 0.5;
          final hy = by * 0.5;
          var zCut = sz - stepdown;
          while (zCut >= sz - depth - 1e-6) {
            final zTarget = Math.max(sz - depth, zCut);
            pushMove(Vec3(cx - hx, cy - hy, clearanceZ), RAPID_SPEED_MPS, MoveKind.Rapid, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy - hy, zTarget), feedMps * 0.5, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx + hx, cy - hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx + hx, cy + hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy + hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            pushMove(Vec3(cx - hx, cy - hy, zTarget), feedMps, MoveKind.Cut, op.toolId, op.id);
            zCut -= stepdown;
          }
      }
      opIdx++;
    }
    lines.push("M30");
    return {segments: segments, gcode: lines.join("\n")};
  }
}
