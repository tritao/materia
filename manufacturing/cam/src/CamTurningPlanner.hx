package materia.cam;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cam.CamToolCatalog.CamCatalogTool;
import materia.jobs.MachiningJobExtension.MachiningJobOperation;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.tool.Tool;
import std.Result;

/** A straight run of a turned silhouette, in millimetres: from the front end (`zHigh`) to the back end (`zLow`). */
struct CamProfilePiece {
  public final zLow:Float;
  public final zHigh:Float;
  /** Radius at `zLow`. */
  public final rBack:Float;
  /** Radius at `zHigh`. */
  public final rFront:Float;

  public function radiusAt(z:Float):Float
    return rFront + (rBack - rFront) * (zHigh - z) / (zHigh - zLow);

  /** Appends `piece` behind the others, joining it to the last one when they are one straight line. */
  public static function append(pieces:Array<CamProfilePiece>, piece:CamProfilePiece):Void {
    if (pieces.length > 0) {
      final prior = pieces[pieces.length - 1];
      final slope = (prior.rFront - prior.rBack) / (prior.zHigh - prior.zLow);
      final next = (piece.rFront - piece.rBack) / (piece.zHigh - piece.zLow);
      if (Math.abs(prior.rBack - piece.rFront) < 1e-6 && Math.abs(slope - next) < 1e-6) {
        pieces[pieces.length - 1] = CamProfilePiece(piece.zLow, prior.zHigh, piece.rBack, prior.rFront);
        return;
      }
    }
    pieces.push(piece);
  }
}

/** A recess of the outer silhouette with a wall on both sides. */
struct CamTurningGroove {
  public final zLow:Float;
  public final zHigh:Float;
  /** Radius of the lower wall. */
  public final rim:Float;
  public final floor:Float;
  /** The silhouette pieces the recess spans. */
  public final first:Int;
  public final last:Int;
}

/** The outer and inner silhouettes of an axisymmetric solid, front to back, in work millimetres. */
struct CamTurningProfile {
  public final outer:Array<CamProfilePiece>;
  /** Bore radius along the same span; zero where the part is solid to the axis. */
  public final inner:Array<CamProfilePiece>;
  public final front:Float;
  public final back:Float;

  /** The largest outer radius strictly between `low` and `high`; zero clear of the part. */
  public function maxOuter(low:Float, high:Float):Float {
    var radius = 0.0;
    for (piece in outer) {
      final from = Math.max(piece.zLow, low);
      final to = Math.min(piece.zHigh, high);
      if (to - from <= 1e-6) continue;
      radius = Math.max(radius, Math.max(piece.radiusAt(from), piece.radiusAt(to)));
    }
    return radius;
  }

  public function grooves():Array<CamTurningGroove> {
    final found:Array<CamTurningGroove> = [];
    for (wall in 1...outer.length) {
      final rise = outer[wall].rFront;
      if (rise <= outer[wall - 1].rBack + 1e-6) continue;
      var highest = 0.0;
      var lowest = Math.POSITIVE_INFINITY;
      var index = wall - 1;
      while (index >= 1) {
        final piece = outer[index];
        highest = Math.max(highest, Math.max(piece.rFront, piece.rBack));
        lowest = Math.min(lowest, Math.min(piece.rFront, piece.rBack));
        final rim = Math.min(outer[index - 1].rBack, rise);
        if (highest >= rise - 1e-6) break;
        if (piece.rFront < outer[index - 1].rBack - 1e-6 && highest < rim - 1e-6) {
          found.push(CamTurningGroove(outer[wall - 1].zLow, piece.zHigh, rim, lowest, index, wall - 1));
          break;
        }
        index--;
      }
    }
    return found;
  }

  /** The outer silhouette with its grooves filled to their rims: what roughing and finishing follow. */
  public function bridged():Array<CamProfilePiece> {
    final pieces = outer.copy();
    var limit = pieces.length;
    final found = grooves();
    for (i in 0...found.length) {
      final groove = found[found.length - 1 - i];
      if (groove.last >= limit) continue;
      final rest = pieces.slice(groove.last + 1);
      pieces.truncate(groove.first);
      pieces.push(CamProfilePiece(groove.zLow, groove.zHigh, groove.rim, groove.rim));
      for (piece in rest) pieces.push(piece);
      limit = groove.first;
    }
    final joined:Array<CamProfilePiece> = [];
    for (piece in pieces) CamProfilePiece.append(joined, piece);
    return joined;
  }
}

/** The bar in work millimetres: its radius and the Z of its two ends. */
struct CamTurningStock {
  public final radius:Float;
  public final front:Float;
  public final back:Float;
}

/** A selected face or feature's extent along the axis, work millimetres. */
struct CamTurningSpan {
  public final low:Float;
  public final high:Float;
}

/** How far back earlier operations of a setup turned the outside diameter, and the radial stock they left there. */
struct CamTurnedOutside {
  public final back:Float;
  public final left:Float;
}

/** What one turning operation is planned from. */
struct CamTurningRequest {
  public final op:MachiningJobOperation;
  public final profile:CamTurningProfile;
  public final stock:CamTurningStock;
  public final tool:Tool;
  public final cutting:CamCatalogTool;
  /** Spindle speed, feed per revolution and depth of one pass. */
  public final rpm:Float;
  public final feedPerRevolution:Float;
  public final stepdown:Float;
  public final clearance:Float;
  public final span:Null<CamTurningSpan>;
  public final turned:Null<CamTurnedOutside>;
}

/** A planned operation; `emit` appends its toolpath. Lengths are millimetres. */
struct CamTurningPlan {
  public final depthMm:Float;
  public final stepdownMm:Float;
  public final feedMmPerMin:Float;
  /** Depth of cut, feed per revolution and cutting diameter, for force and power estimates. */
  public final chipDepthMm:Float;
  public final chipFeedMm:Float;
  public final diameterMm:Float;
  public final warnings:Array<String>;
  public final emit:(CamTurningPath) -> Void;
  /** What this operation turns of the outside diameter. */
  public final turns:Null<CamTurnedOutside> = null;
}

/**
 * The moves of a turning setup. Points are `X` = radius, `Y` = 0, `Z` = axial, in metres; arguments are millimetres.
 * The tool parks outside the bar and ahead of it, and leaves radially before it moves along the axis.
 */
class CamTurningPath {
  public final ops:Array<ToolpathOp> = [];
  var radius:Float;
  var z:Float;
  var tool:Int = -1;
  var rpm:Float = -1;
  var span:Provenance = Provenance.cam(0);

  public function new(public final safeRadius:Float, public final safeZ:Float) {
    radius = safeRadius + 1;
    z = safeZ + 1;
  }

  public function begin(number:Int, speed:Float, provenance:Provenance):Void {
    span = provenance;
    home();
    if (number != tool) {
      if (tool >= 0) ops.push(ToolpathOp.Spindle(Off, 0.0, span));
      ops.push(ToolpathOp.ToolChange(number, span));
      ops.push(ToolpathOp.Spindle(Clockwise, speed, span));
    } else if (speed != rpm) {
      ops.push(ToolpathOp.Spindle(Clockwise, speed, span));
    }
    tool = number;
    rpm = speed;
  }

  public function home():Void {
    rapid(safeRadius, z);
    rapid(safeRadius, safeZ);
  }

  public function rapid(toRadius:Float, toZ:Float):Void move(Rapid, toRadius, toZ, 0.0);

  public function feed(toRadius:Float, toZ:Float, mmPerMin:Float):Void move(Cut, toRadius, toZ, mmPerMin);

  /** Cuts a synchronized pass: the carriage advances `pitch` for each spindle revolution. */
  public function thread(toRadius:Float, toZ:Float, pitch:Float):Void {
    ops.push(ToolpathOp.FeedPerRevolution("spindle", "z", pitch * 0.001, span));
    feed(toRadius, toZ, pitch * rpm);
    ops.push(ToolpathOp.FeedPerRevolution("spindle", "z", 0.0, span));
  }

  public function finish():Void {
    home();
    ops.push(ToolpathOp.Spindle(Off, 0.0, span));
  }

  function move(kind:MoveKind, toRadius:Float, toZ:Float, mmPerMin:Float):Void {
    if (Math.abs(toRadius - radius) < 1e-9 && Math.abs(toZ - z) < 1e-9) return;
    final geometry = PathGeometry.Line(Vec3(radius * 0.001, 0.0, z * 0.001), Vec3(toRadius * 0.001, 0.0, toZ * 0.001));
    ops.push(ToolpathOp.Move(kind, geometry, mmPerMin * 0.001 / 60.0, 0.0, span));
    radius = toRadius;
    z = toZ;
  }
}

/**
 * Plans lathe operations from the exact silhouette of an axisymmetric solid whose axis is +Z, with the front of the
 * part toward +Z. The programmed point is the insert's theoretical tip (no nose radius compensation); a grooving
 * insert's is its chuck-side corner.
 */
class CamTurningPlanner {
  static inline final EPSILON:Float = 1e-6;
  static inline final CURVE_SAMPLES:Int = 128;
  /** The section half-plane's angle about the axis, chosen away from the seams revolved faces usually have. */
  static inline final SECTION_ANGLE:Float = 0.3;

  /**
   * The silhouette of `shape`, whose axis is the Z line through (`axisX`, `axisY`), in millimetres. `originZ` is the
   * work zero's Z. The shape is borrowed.
   */
  public static function profileOf(shape:Shape, mmPerUnit:Float, axisX:Float, axisY:Float,
      originZ:Float):Result<CamTurningProfile, String> {
    final x = axisX / mmPerUnit;
    final y = axisY / mmPerUnit;
    try checkAxisymmetric(shape, x, y);
    final ux = Math.cos(SECTION_ANGLE);
    final uy = Math.sin(SECTION_ANGLE);
    final section = shape.section(Vector(x, y, 0).native(), Vector(-uy, ux, 0).native());
    defer section.close();
    final segments:Array<CamProfilePiece> = [];
    final levels:Array<Float> = [];
    for (index in 0...section.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = section.subshape(CadKit.ShapeKind.Edge, index);
      defer edge.close();
      final count = edge.curveKind() == CadKit.CurveKind.Line ? 1 : CURVE_SAMPLES;
      var priorRadius = 0.0;
      var priorZ = 0.0;
      for (step in 0...(count + 1)) {
        final point = edge.positionAt(step / count);
        final radius = ((point.get_x() - x) * ux + (point.get_y() - y) * uy) * mmPerUnit;
        final z = point.get_z() * mmPerUnit - originZ;
        if (step > 0) addSegment(segments, levels, priorRadius, priorZ, radius, z);
        priorRadius = radius;
        priorZ = z;
      }
    }
    if (segments.length == 0) return Err("the part has no silhouette about its axis");
    levels.sort((a, b) -> std.Comparison.compare(b, a));
    final outer:Array<CamProfilePiece> = [];
    final inner:Array<CamProfilePiece> = [];
    var high = levels[0];
    for (low in levels) {
      if (high - low <= EPSILON) continue;
      final middle = (high + low) / 2;
      final crossing = segments.filter(s -> s.zLow < middle && s.zHigh > middle);
      crossing.sort((a, b) -> std.Comparison.compare(a.radiusAt(middle), b.radiusAt(middle)));
      if (crossing.length == 0) return Err("the part is not one solid along its axis");
      final last = crossing[crossing.length - 1];
      CamProfilePiece.append(outer, CamProfilePiece(low, high, last.radiusAt(low), last.radiusAt(high)));
      final bore = crossing.length % 2 == 0 ? crossing[0] : null;
      CamProfilePiece.append(inner,
        CamProfilePiece(low, high, bore?.radiusAt(low) ?? 0.0, bore?.radiusAt(high) ?? 0.0));
      high = low;
    }
    return Ok(CamTurningProfile(outer, inner, outer[0].zHigh, outer[outer.length - 1].zLow));
  }

  public static function plan(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final op = request.op;
    if (op.zStart != null && (op.kind == "od_rough" || op.kind == "od_finish" || op.kind == "bore_turn")) {
      return Err('${op.kind} cuts in from the front of the bar; z_start applies to face_turn, groove and thread_turn');
    }
    return switch op.kind {
      case "face_turn": planFace(request);
      case "od_rough": planRough(request);
      case "od_finish": planFinish(request);
      case "groove": planGroove(request);
      case "bore_turn": planBore(request);
      case "thread_turn": planThread(request);
      default: Err('"${op.kind}" is not a turning operation');
    };
  }

  static function checkAxisymmetric(shape:Shape, x:Float, y:Float):Result<Void, String> {
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final kind = face.surfaceKind();
      var round = false;
      if (kind == CadKit.SurfaceKind.Plane) {
        round = Math.abs(Vector.fromNative(face.faceNormal()).normalized().z) > 1.0 - EPSILON;
      } else if (kind == CadKit.SurfaceKind.Cylinder || kind == CadKit.SurfaceKind.Cone
        || kind == CadKit.SurfaceKind.Torus || kind == CadKit.SurfaceKind.Sphere) {
        final axis = face.faceAxis();
        final origin = axis.get_origin();
        round = Math.abs(origin.get_x() - x) < 1e-5 && Math.abs(origin.get_y() - y) < 1e-5
          && (kind == CadKit.SurfaceKind.Sphere
          || Math.abs(Vector.fromNative(axis.get_direction()).normalized().z) > 1.0 - EPSILON);
      }
      if (!round) return Err("the part is not turnable: a face is not round about the spindle (Z) axis");
    }
    return Ok();
  }

  /** Adds the part of a silhouette segment on the positive side of the axis. */
  static function addSegment(segments:Array<CamProfilePiece>, levels:Array<Float>, r0:Float, z0:Float, r1:Float,
      z1:Float):Void {
    if (r0 <= EPSILON && r1 <= EPSILON) return;
    var fromRadius = r0;
    var fromZ = z0;
    var toRadius = r1;
    var toZ = z1;
    if (r0 < 0) {
      fromZ = z0 + (z1 - z0) * (-r0) / (r1 - r0);
      fromRadius = 0;
    }
    if (r1 < 0) {
      toZ = z1 + (z0 - z1) * (-r1) / (r0 - r1);
      toRadius = 0;
    }
    levels.push(fromZ);
    levels.push(toZ);
    if (Math.abs(toZ - fromZ) <= EPSILON) return;
    segments.push(fromZ < toZ ? CamProfilePiece(fromZ, toZ, fromRadius, toRadius)
      : CamProfilePiece(toZ, fromZ, toRadius, fromRadius));
  }

  /**
   * The leading pieces whose radius never goes back against `side` (+1: an outside diameter that only grows toward
   * the chuck, -1: a bore that only narrows). A tool working from the front cannot reach behind a reversal.
   */
  static function reachable(pieces:Array<CamProfilePiece>, side:Float,
      warnings:Array<String>):Array<CamProfilePiece> {
    final kept:Array<CamProfilePiece> = [];
    var radius = pieces[0].rFront;
    for (piece in pieces) {
      if (side * (piece.rFront - radius) < -EPSILON || side * (piece.rBack - piece.rFront) < -EPSILON) {
        warnings.push('behind Z ${piece.zHigh.roundTo(3)} mm the diameter reverses; turn that from the other end');
        break;
      }
      kept.push(piece);
      radius = piece.rBack;
    }
    return kept;
  }

  /** Where a pass at `radius` from the front has to stop, keeping `allowance` off the silhouette. */
  static function passEnd(pieces:Array<CamProfilePiece>, radius:Float, allowance:Float, side:Float):Float {
    final limit = side * radius + 1e-9;
    for (piece in pieces) {
      final front = side * piece.rFront + allowance;
      final back = side * piece.rBack + allowance;
      if (front > limit) return piece.zHigh + allowance;
      if (back > limit) return piece.zHigh + (piece.zLow - piece.zHigh) * (side * radius - front) / (back - front);
    }
    return pieces[pieces.length - 1].zLow;
  }

  static function approachZ(request:CamTurningRequest):Float
    return Math.max(request.stock.front, request.profile.front) + Math.min(1.0, request.clearance);

  static function backLimit(request:CamTurningRequest):Float {
    final end = request.op.zEnd ?? request.span?.low;
    return end == null ? request.profile.back : Math.max(end, request.profile.back);
  }

  static function planned(request:CamTurningRequest, depth:Float, stepdown:Float, diameter:Float,
      warnings:Array<String>, emit:(CamTurningPath) -> Void,
      ?turns:CamTurnedOutside):Result<CamTurningPlan, String> {
    return Ok(CamTurningPlan(depth, stepdown, request.rpm * request.feedPerRevolution,
      Math.min(stepdown, Math.max(depth, 0.05)), request.feedPerRevolution, diameter, warnings, emit, turns));
  }

  static function planFace(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final profile = request.profile;
    final target = request.op.zEnd ?? request.span?.high ?? profile.front;
    if (target < profile.front - EPSILON) return Err("faces below the front of the part");
    final top = Math.max(request.op.zStart ?? request.stock.front, target);
    final feed = request.rpm * request.feedPerRevolution;
    final count = Math.ceil((top - target) / request.stepdown - 1e-6).max(1);
    final retract = Math.min(0.5, request.clearance);
    return planned(request, top - target, request.stepdown, request.stock.radius * 2, [], path -> {
      for (index in 1...(count + 1)) {
        final level = Math.max(target, top - index * request.stepdown);
        path.rapid(path.safeRadius, level);
        path.feed(0, level, feed);
        path.rapid(retract, level + retract);
        path.rapid(path.safeRadius, level + retract);
      }
    });
  }

  static function outsidePieces(request:CamTurningRequest,
      warnings:Array<String>):Result<Array<CamProfilePiece>, String> {
    final pieces = reachable(request.profile.bridged(), 1, warnings);
    for (piece in pieces) {
      if (Math.max(piece.rFront, piece.rBack) > request.stock.radius + EPSILON) {
        return Err('the Ø${(request.stock.radius * 2).roundTo(3)} mm bar is smaller than the part');
      }
    }
    return Ok(pieces);
  }

  static function planRough(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final warnings:Array<String> = [];
    final pieces = try outsidePieces(request, warnings);
    final allowance = request.op.allowance ?? 0.25;
    final stock = request.stock.radius;
    var smallest = stock;
    final wanted:Array<Float> = [];
    for (piece in pieces) {
      smallest = Math.min(smallest, Math.min(piece.rFront, piece.rBack) + allowance);
      // A level on every cylinder leaves exactly the allowance on it.
      if (Math.abs(piece.rFront - piece.rBack) < EPSILON) wanted.push(piece.rFront + allowance);
    }
    var level = stock - request.stepdown;
    while (level > smallest + EPSILON) {
      wanted.push(level);
      level -= request.stepdown;
    }
    wanted.push(smallest);
    final levels = wanted.filter(r -> r < stock - EPSILON);
    levels.sort((a, b) -> std.Comparison.compare(b, a));
    final start = approachZ(request);
    final end = backLimit(request);
    final feed = request.rpm * request.feedPerRevolution;
    final retract = Math.min(1.0, request.clearance);
    if (levels.length == 0) return Err("has no stock to rough off the diameter");
    return planned(request, stock - smallest, request.stepdown, stock * 2, warnings, path -> {
      var prior = stock;
      path.rapid(path.safeRadius, start);
      for (radius in levels) {
        if (prior - radius <= EPSILON) continue;
        final stop = Math.max(end, passEnd(pieces, radius, allowance, 1));
        if (stop >= start - EPSILON) continue;
        path.rapid(radius, start);
        path.feed(radius, stop, feed);
        path.rapid(radius + retract, stop + retract);
        path.rapid(radius + retract, start);
        prior = radius;
      }
    }, CamTurnedOutside(Math.max(end, pieces[pieces.length - 1].zLow), allowance));
  }

  static function planFinish(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final warnings:Array<String> = [];
    final pieces = try outsidePieces(request, warnings);
    final allowance = request.op.allowance ?? 0.0;
    final start = approachZ(request);
    final end = backLimit(request);
    final feed = request.rpm * request.feedPerRevolution;
    final retract = Math.min(1.0, request.clearance);
    var smallest = request.stock.radius;
    for (piece in pieces) smallest = Math.min(smallest, Math.min(piece.rFront, piece.rBack));
    if (request.turned == null && request.stock.radius - smallest > 1) {
      warnings.push('finishes ${(request.stock.radius - smallest).roundTo(3)} mm of stock without roughing first');
    }
    return planned(request, request.stock.radius - smallest, 0.25, request.profile.maxOuter(end,
      request.profile.front) * 2, warnings, path -> {
        var radius = pieces[0].rFront + allowance;
        var z = pieces[0].zHigh;
        path.rapid(path.safeRadius, start);
        path.rapid(radius, start);
        path.feed(radius, z, feed);
        for (piece in pieces) {
          if (piece.zHigh <= end + EPSILON) break;
          path.feed(piece.rFront + allowance, piece.zHigh, feed);
          z = Math.max(end, piece.zLow);
          radius = piece.radiusAt(z) + allowance;
          path.feed(radius, z, feed);
        }
        path.rapid(radius + retract, z + retract);
      }, CamTurnedOutside(Math.max(end, pieces[pieces.length - 1].zLow), allowance));
  }

  static function grooveSpans(request:CamTurningRequest):Result<Array<CamTurningSpan>, String> {
    final op = request.op;
    final width = op.grooveWidth;
    var high = op.zStart;
    var low = op.zEnd;
    if (high == null && low != null && width != null) high = low + width;
    if (low == null && high != null && width != null) low = high - width;
    if (high != null && low != null) return Ok([CamTurningSpan(low, high)]);
    if (high != null || low != null) return Err("a groove needs z_start and z_end, or one of them with groove_width");
    final span = request.span;
    if (span != null) return Ok([span]);
    final found = [for (groove in request.profile.grooves()) CamTurningSpan(groove.zLow, groove.zHigh)];
    return found.length > 0 ? Ok(found) : Err("the silhouette has no groove; give z_start and z_end");
  }

  static function planGroove(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final width = request.cutting.diameter;
    final allowance = request.op.allowance ?? 0.0;
    final cuts:Array<{z:Float, floor:Float, rim:Float}> = [];
    var deepest = 0.0;
    var diameter = 0.0;
    for (span in try grooveSpans(request)) {
      if (span.high - span.low < width - EPSILON) {
        return Err('the ${(span.high - span.low).roundTo(3)} mm groove is narrower than the ${width} mm insert');
      }
      // The lower wall: what turning leaves over the groove.
      final rim = Math.min(request.stock.radius, Math.min(request.profile.maxOuter(span.low - 0.01, span.low),
        request.profile.maxOuter(span.high, span.high + 0.01)));
      final last = span.high - width;
      final count = Math.ceil((last - span.low) / (width * 0.8) - 1e-6);
      for (index in 0...(count + 1)) {
        final z = count == 0 ? span.low : span.low + (last - span.low) * index / count;
        final floor = request.profile.maxOuter(z, z + width) + allowance;
        if (floor >= rim - EPSILON) continue;
        cuts.push({z: z, floor: floor, rim: rim});
        deepest = Math.max(deepest, rim - floor);
        diameter = Math.max(diameter, rim * 2);
      }
    }
    if (cuts.length == 0) return Err("has no recess to groove");
    final feed = request.rpm * request.feedPerRevolution;
    final peck = request.stepdown;
    final turned = request.turned;
    final gap = Math.min(1.0, request.clearance);
    return planned(request, deepest, peck, diameter, [], path -> {
      for (cut in cuts) {
        // Until the diameter has been turned here, only the bar's own radius is known to be clear.
        final surface = turned != null && cut.z >= turned.back - EPSILON
          ? Math.min(request.stock.radius, cut.rim + turned.left) : request.stock.radius;
        final clear = surface + gap;
        path.rapid(path.safeRadius, cut.z);
        path.rapid(clear, cut.z);
        var radius = surface;
        while (radius > cut.floor + EPSILON) {
          radius = Math.max(cut.floor, radius - peck);
          path.feed(radius, cut.z, feed);
          if (radius > cut.floor + EPSILON) path.rapid(radius + 0.5, cut.z);
        }
        path.rapid(clear, cut.z);
        path.rapid(path.safeRadius, cut.z);
      }
    });
  }

  static function planBore(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final warnings:Array<String> = [];
    if (request.profile.inner[0].rFront <= EPSILON) return Err("the part has no bore open at the front");
    final pieces = reachable(request.profile.inner, -1, warnings);
    final pilot = request.cutting.diameter / 2;
    final allowance = request.op.allowance ?? 0.0;
    var largest = 0.0;
    final wanted:Array<Float> = [];
    for (piece in pieces) {
      final narrowest = Math.min(piece.rFront, piece.rBack);
      if (narrowest > EPSILON && narrowest < pilot - EPSILON) {
        return Err('the Ø${(narrowest * 2).roundTo(3)} mm bore is too small for the Ø${pilot * 2} mm boring bar');
      }
      largest = Math.max(largest, Math.max(piece.rFront, piece.rBack) - allowance);
      if (Math.abs(piece.rFront - piece.rBack) < EPSILON) wanted.push(piece.rFront - allowance);
    }
    var level = pilot + request.stepdown;
    while (level < largest - EPSILON) {
      wanted.push(level);
      level += request.stepdown;
    }
    wanted.push(largest);
    final levels = wanted.filter(r -> r > pilot + EPSILON);
    levels.sort((a, b) -> std.Comparison.compare(a, b));
    if (levels.length == 0) return Err("has nothing to bore beyond the pilot hole");
    warnings.push('boring assumes a Ø${pilot * 2} mm pilot hole drilled beforehand');
    final start = approachZ(request);
    final end = backLimit(request);
    final feed = request.rpm * request.feedPerRevolution;
    return planned(request, largest - pilot, request.stepdown, largest * 2, warnings, path -> {
      var prior = pilot;
      path.rapid(path.safeRadius, start);
      for (radius in levels) {
        if (radius - prior <= EPSILON) continue;
        final stop = Math.max(end, passEnd(pieces, radius, allowance, -1));
        if (stop >= start - EPSILON) continue;
        final retract = Math.min(0.5, radius - prior);
        path.rapid(radius, start);
        path.feed(radius, stop, feed);
        path.rapid(radius - retract, stop + retract);
        path.rapid(radius - retract, start);
        prior = radius;
      }
    });
  }

  /** The front cylinder of the part, run out into the groove behind it when there is one. */
  static function threadSpan(request:CamTurningRequest, pitch:Float,
      warnings:Array<String>):Result<CamTurningSpan, String> {
    final op = request.op;
    final selected = request.span;
    final zStart = op.zStart ?? selected?.high;
    final zEnd = op.zEnd ?? selected?.low;
    if (zStart != null && zEnd != null) return Ok(CamTurningSpan(zEnd, zStart));
    for (piece in request.profile.outer) {
      if (Math.abs(piece.rFront - piece.rBack) > EPSILON || piece.zHigh - piece.zLow <= pitch) continue;
      var low = piece.zLow;
      final groove = request.profile.grooves().find(g -> Math.abs(g.zHigh - piece.zLow) < 1e-4);
      if (groove != null) {
        low -= Math.min(pitch, (groove.zHigh - groove.zLow) / 2);
      } else if (request.profile.maxOuter(piece.zLow - 0.01, piece.zLow) > piece.rBack + EPSILON) {
        low += pitch / 2;
        warnings.push("the thread ends at a shoulder without a relief groove");
      }
      return Ok(CamTurningSpan(zEnd ?? low, zStart ?? piece.zHigh));
    }
    return Err("the part has no cylinder to thread; give z_start and z_end");
  }

  static function planThread(request:CamTurningRequest):Result<CamTurningPlan, String> {
    final pitch = request.op.pitch;
    if (pitch == null) return Err("needs a thread pitch");
    final warnings:Array<String> = [];
    final range = try threadSpan(request, pitch, warnings);
    final major = request.profile.maxOuter(range.low, range.high);
    // ISO metric external thread: the root lies 0.6134 pitch below the major diameter.
    final depth = 0.6134 * pitch;
    if (range.high <= range.low || major <= depth) return Err("has no diameter to thread between its Z bounds");
    final lead = range.high + 2 * pitch;
    if (request.profile.maxOuter(range.high, lead) > major + EPSILON
      || (range.high < request.profile.front - EPSILON
      && request.profile.maxOuter(range.high + pitch, lead) > major - depth + EPSILON)) {
      return Err("has no room ahead of the thread to run in");
    }
    final turned = request.turned;
    final gap = Math.min(1.0, request.clearance);
    if (request.stock.radius > major + EPSILON
      && (turned == null || turned.back > range.low + EPSILON || turned.left >= gap)) {
      return Err("threads a bar not turned to size; turn the diameter with od_rough or od_finish first");
    }
    // Passes of equal chip area: each deeper one takes a thinner slice.
    final first = Math.min(request.stepdown, depth);
    final count = Math.ceil((depth / first) * (depth / first)).clamp(2, 40);
    final clear = major + gap;
    return Ok(CamTurningPlan(depth, first, pitch * request.rpm, first, pitch, major * 2, warnings, path -> {
      path.rapid(path.safeRadius, lead);
      // The last pass repeats the full depth to clean the flanks.
      for (index in 1...(count + 2)) {
        final radius = major - depth * Math.sqrt(Math.min(index, count) / count);
        path.rapid(clear, lead);
        path.rapid(radius, lead);
        path.thread(radius, range.low, pitch);
        path.rapid(clear, range.low);
      }
      path.rapid(path.safeRadius, range.low);
    }));
  }
}
