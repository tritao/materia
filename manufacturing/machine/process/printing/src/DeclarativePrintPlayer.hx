package materia.machine.process.printing;

import materia.process.session.AssemblyRobot;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.sim.SimSession;
import materia.sim.runtime.SessionMember;
import materia.spatial.Vec3;
import materia.toolpath.path.BeadSection;
import materia.toolpath.path.PrintFeature;
import materia.toolpath.path.Provenance;

/** Axis-to-joint binding for a declarative 3D print job. */
struct DeclarativePrintAxis {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Filament parameters for a declarative 3D print job. */
struct DeclarativePrintFilament {
  public final label:String;
  public final material:String;
  public final diameterMm:Float;
  public final nozzleTempC:Float;
  public final bedTempC:Float;
}

/** Extruder parameters for a declarative 3D print job. */
struct DeclarativePrintExtruder {
  public final label:String;
  public final nozzleDiameterMm:Float;
  public final layerHeightMm:Float;
  public final lineWidthMm:Float;
  public final printSpeedMmS:Float;
  public final travelSpeedMmS:Float;
}

/** Build volume parameters for a declarative 3D print job. */
struct DeclarativePrintBed {
  public final label:String;
  public final xMm:Float;
  public final yMm:Float;
  public final zMm:Float;
  public final originMm:Array<Float>;
}

/** Parametric printed region (mm) for a declarative 3D print job. */
struct DeclarativePrintRegion {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final xMm:Float;
  public final yMm:Float;
  public final heightMm:Float;
  public final walls:Int;
  public final infill:Float;
  public final originMm:Array<Float>;
}

/** Explicit linear print or travel move (mm) for a declarative 3D print job. */
struct DeclarativePrintMove {
  public final id:String;
  public final fromMm:Array<Float>;
  public final toMm:Array<Float>;
  public final extrude:Bool;
  public final layer:Int;
  public final feature:String;
}

/** Pure domain specification for running a declarative `printJob` `.job.hxon` in Play Mode. */
struct DeclarativePrintJob {
  public final label:String;
  public final axes:Array<DeclarativePrintAxis>;
  public final filament:DeclarativePrintFilament;
  public final extruder:DeclarativePrintExtruder;
  public final bed:DeclarativePrintBed;
  public final regions:Array<DeclarativePrintRegion>;
  public final moves:Array<DeclarativePrintMove>;
}

private typedef PrintSegment = {
  final from:Vec3;
  final to:Vec3;
  final speedMps:Float;
  final extrude:Bool;
  final layer:Int;
  final feature:PrintFeature;
  final line:Int;
}

private typedef BoundPrintJoint = {
  final axis:String;
  final index:Int;
  final lower:Float;
  final upper:Float;
}

/**
 * Live Play Mode & MuJoCo executor for declarative `printJob` overlays on ADR-006 printers.
 *
 * Slices declared regions/moves layer-by-layer, deposits real volumetric extruded filament beads
 * into `PrintingStock` (`materia.stock.Stock`), and actuates bound kinematic joints (`j_z_bed`, etc.)
 * on the simulated `AssemblyRobot`.
 */
class DeclarativePrintPlayer implements SessionMember {
  static inline final MM_TO_M = 0.001;
  static inline final DEFAULT_SPACING_M = 0.0001;
  static inline final STOCK_REFRESH_S = 0.1;

  public private(set) var stock:PrintingStock;
  public var depositedVolume:Float {
    get return disposed ? 0.0 : stock.deposited;
  }
  public var beadCount:Int {
    get return disposed ? 0 : stock.beads;
  }
  public private(set) var currentLayer:Int = 0;
  public final totalLayers:Int;
  public private(set) var completedSegments:Int = 0;
  public var totalSegments:Int {
    get return segments.length;
  }
  public var progress:Float {
    get return segments.length == 0 ? 1.0 : completedSegments / segments.length;
  }
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var filamentFedM:Float = 0.0;
  public private(set) var failure:Null<String> = null;
  public private(set) var finished:Bool = false;
  public private(set) var jointCommandsSent:Int = 0;
  public private(set) var nozzlePosition:Vec3;

  final segments:Array<PrintSegment>;
  final boundJoints:Array<BoundPrintJoint>;
  final featureByLine:Map<Int, PrintFeature>;
  final stockMin:Array<Float>;
  final stockMax:Array<Float>;
  final stockCenter:Array<Float>;
  final stockSpacing:Float;
  final filamentDiameterM:Float;
  final filamentAreaM2:Float;
  final layerHeightM:Float;
  final lineWidthM:Float;
  var segIndex:Int = 0;
  var segOffsetM:Float = 0.0;
  var primed:Bool = false;
  var shownAt:Float = Math.NEGATIVE_INFINITY;
  var disposed:Bool = false;

  public function new(public final job:DeclarativePrintJob, final robot:AssemblyRobot, final session:SimSession) {
    filamentDiameterM = Math.max(0.0005, job.filament.diameterMm * MM_TO_M);
    filamentAreaM2 = BeadSection.filamentArea(filamentDiameterM);
    layerHeightM = Math.max(0.00005, job.extruder.layerHeightMm * MM_TO_M);
    lineWidthM = Math.max(0.0001, job.extruder.lineWidthMm * MM_TO_M);

    final built = buildSegments(job, layerHeightM, lineWidthM);
    segments = built.segments;
    featureByLine = built.featureByLine;
    totalLayers = built.layers;
    stockMin = built.minBounds;
    stockMax = built.maxBounds;
    stockCenter = [
      (stockMin[0] + stockMax[0]) * 0.5,
      (stockMin[1] + stockMax[1]) * 0.5,
      (stockMin[2] + stockMax[2]) * 0.5
    ];
    final maxSpan = Math.max(stockMax[0] - stockMin[0], stockMax[1] - stockMin[1]);
    stockSpacing = Math.min(lineWidthM * 0.35, Math.max(DEFAULT_SPACING_M, maxSpan / 200.0));
    stock = PrintingStock(stockMin, stockMax, stockCenter, stockSpacing, filamentDiameterM, 0.0,
      line -> featureByLine.get(line));
    boundJoints = resolveBoundJoints(job, robot);
    nozzlePosition = segments.length > 0 ? segments[0].from : Vec3(0.0, 0.0, layerHeightM);
  }

  function createStock():PrintingStock {
    return PrintingStock(stockMin, stockMax, stockCenter, stockSpacing, filamentDiameterM, 0.0,
      line -> featureByLine.get(line));
  }

  public function feed():Void {
    if (disposed || failure != null || finished) return;
    if (segments.length == 0) {
      finished = true;
      return;
    }
    final dt = session.fixedTimestep();
    elapsedSeconds += dt;
    if (!primed) {
      final first = segments[0];
      stock.follow(first.from, 0.0, layerHeightM, dt, 0, Provenance(first.line, 0, 0));
      primed = true;
    }

    var remainingTime = dt;
    while (remainingTime > 1e-9 && segIndex < segments.length) {
      final seg = segments[segIndex];
      currentLayer = seg.layer;
      final dx = seg.to.x - seg.from.x;
      final dy = seg.to.y - seg.from.y;
      final dz = seg.to.z - seg.from.z;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (len < 1e-9) {
        nozzlePosition = seg.to;
        segIndex++;
        segOffsetM = 0.0;
        completedSegments = segIndex;
        continue;
      }
      final stepDist = Math.max(1e-6, seg.speedMps * remainingTime);
      final distLeft = len - segOffsetM;
      final advance = Math.min(distLeft, stepDist);
      final nextOffset = segOffsetM + advance;
      final nextPos = interpolate(seg.from, seg.to, nextOffset / len);
      final subDt = advance / Math.max(1e-6, seg.speedMps);
      remainingTime -= subDt;

      if (seg.extrude) {
        final dE = (lineWidthM * layerHeightM * advance) / filamentAreaM2;
        filamentFedM += dE;
        stock.follow(nextPos, filamentFedM, layerHeightM, subDt, segIndex, Provenance(seg.line, 0, 0));
      } else {
        stock.lift();
        stock.follow(nextPos, filamentFedM, layerHeightM, subDt, segIndex, Provenance(seg.line, 0, 0));
      }

      nozzlePosition = nextPos;
      if (nextOffset >= len - 1e-9) {
        segIndex++;
        segOffsetM = 0.0;
        completedSegments = segIndex;
      } else {
        segOffsetM = nextOffset;
      }
    }
    if (segIndex >= segments.length) finished = true;
    commandRobotJoints(nozzlePosition);
  }

  public function beforeReset():Void {}

  public function reset():Void {
    if (disposed) return;
    stock.dispose();
    stock = createStock();
    segIndex = 0;
    segOffsetM = 0.0;
    completedSegments = 0;
    currentLayer = 0;
    elapsedSeconds = 0.0;
    filamentFedM = 0.0;
    primed = false;
    failure = null;
    finished = false;
    jointCommandsSent = 0;
    shownAt = Math.NEGATIVE_INFINITY;
    nozzlePosition = segments.length > 0 ? segments[0].from : Vec3(0.0, 0.0, layerHeightM);
    commandRobotJoints(nozzlePosition);
  }

  public function present():Void {
    if (disposed) return;
    _ = stock.takePreview();
    final now = session.simulationTime();
    if (stock.hasChanged() && (now - shownAt >= STOCK_REFRESH_S || now < shownAt) && stock.refreshPreview()) {
      shownAt = now;
    }
  }

  public function dispose(?releases:Array<() -> Void>):Void {
    if (disposed) return;
    disposed = true;
    final cleanup = () -> stock.dispose();
    if (releases == null) cleanup();
    else releases.push(cleanup);
  }

  function commandRobotJoints(tip:Vec3):Void {
    if (boundJoints.length == 0) return;
    final targets:Array<JointTarget> = [];
    for (bound in boundJoints) {
      final raw = switch bound.axis {
        case "x": tip.x;
        case "y": tip.y;
        case "z": -tip.z;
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

  static function resolveBoundJoints(job:DeclarativePrintJob, robot:AssemblyRobot):Array<BoundPrintJoint> {
    final result:Array<BoundPrintJoint> = [];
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

  static function parseFeature(name:String):PrintFeature {
    return switch name.toLowerCase() {
      case "external": PrintFeature.ExternalPerimeter;
      case "perimeter": PrintFeature.Perimeter;
      case "infill": PrintFeature.Infill;
      case "solid": PrintFeature.SolidInfill;
      case "top": PrintFeature.TopSolidInfill;
      case "skirt": PrintFeature.Skirt;
      default: PrintFeature.Perimeter;
    };
  }

  static function buildSegments(job:DeclarativePrintJob, layerH:Float, lineW:Float):{
    segments:Array<PrintSegment>,
    featureByLine:Map<Int, PrintFeature>,
    layers:Int,
    minBounds:Array<Float>,
    maxBounds:Array<Float>
  } {
    final segments:Array<PrintSegment> = [];
    final featureByLine = Map<Int, PrintFeature>();
    final printSpeed = Math.max(0.005, job.extruder.printSpeedMmS * MM_TO_M);
    final travelSpeed = Math.max(0.01, job.extruder.travelSpeedMmS * MM_TO_M);
    var lineNum = 1;
    var maxLayer = 0;
    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = 0.0;
    var maxZ = layerH;

    function expand(p:Vec3):Void {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.z > maxZ) maxZ = p.z;
    }

    function addSeg(from:Vec3, to:Vec3, extrude:Bool, layer:Int, feature:PrintFeature):Void {
      expand(from);
      expand(to);
      if (layer > maxLayer) maxLayer = layer;
      final ln = lineNum++;
      featureByLine.set(ln, feature);
      segments.push({
        from: from,
        to: to,
        speedMps: extrude ? printSpeed : travelSpeed,
        extrude: extrude,
        layer: layer,
        feature: feature,
        line: ln
      });
    }

    for (region in job.regions) {
      final ox = region.originMm[0] * MM_TO_M;
      final oy = region.originMm[1] * MM_TO_M;
      final oz = region.originMm[2] * MM_TO_M;
      final rx = region.xMm * MM_TO_M;
      final ry = region.yMm * MM_TO_M;
      final rh = region.heightMm * MM_TO_M;
      final layerCount = Math.max(1.0, Math.ceil(rh / layerH)).toInt();
      for (l in 0...layerCount) {
        final layerNum = l + 1;
        final zTop = oz + layerNum * layerH;
        for (w in 0...region.walls) {
          final inset = (w + 0.5) * lineW;
          final hx = rx * 0.5 - inset;
          final hy = ry * 0.5 - inset;
          if (hx <= 0.0002 || hy <= 0.0002) break;
          final feat = w == 0 ? PrintFeature.ExternalPerimeter : PrintFeature.Perimeter;
          final p0 = Vec3(ox - hx, oy - hy, zTop);
          final p1 = Vec3(ox + hx, oy - hy, zTop);
          final p2 = Vec3(ox + hx, oy + hy, zTop);
          final p3 = Vec3(ox - hx, oy + hy, zTop);
          addSeg(p0, p1, true, layerNum, feat);
          addSeg(p1, p2, true, layerNum, feat);
          addSeg(p2, p3, true, layerNum, feat);
          addSeg(p3, p0, true, layerNum, feat);
        }
      }
    }

    for (mv in job.moves) {
      final from = Vec3(mv.fromMm[0] * MM_TO_M, mv.fromMm[1] * MM_TO_M, mv.fromMm[2] * MM_TO_M);
      final to = Vec3(mv.toMm[0] * MM_TO_M, mv.toMm[1] * MM_TO_M, mv.toMm[2] * MM_TO_M);
      addSeg(from, to, mv.extrude, mv.layer, parseFeature(mv.feature));
    }

    if (!Math.isFinite(minX)) {
      minX = -0.01;
      maxX = 0.01;
      minY = -0.01;
      maxY = 0.01;
    }
    final pad = 0.003;
    return {
      segments: segments,
      featureByLine: featureByLine,
      layers: maxLayer,
      minBounds: [minX - pad, minY - pad, Math.min(0.0, minZ) - 0.001],
      maxBounds: [maxX + pad, maxY + pad, maxZ + 0.002]
    };
  }
}
