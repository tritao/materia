package materia.cam;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cam.CamMillingPlanner.CamOpCut;
import materia.cam.CamMillingPlanner.CamPlannedOp;
import materia.cam.CamSetupFrame.CamJobFrame;
import materia.cam.CamSetupFrame.CamJobPart;
import materia.cam.CamSurface.CamGuidePoint;
import materia.cam.CamWaterline.CamWaterlineTool;
import materia.jobs.MachiningJobExtension.MachiningJobOperation;
import materia.spatial.Vec3;
import materia.toolpath.setup.Fixture;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterZone;
import std.Result;

/** A rectangle in work XY, millimetres. */
private struct CamFootprint {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
}

/**
 * Plans the 3D milling operations: waterline roughing and finishing, and parallel passes dropped onto the surface.
 * `CamWaterline` and `CamSurface` take solids in work millimetres; every solid built here is closed before returning,
 * so a planned operation holds only toolpath data (work metres).
 */
internal class Cam3dPlanner {
  static inline final MM:Float = 0.001;
  static inline final EPSILON:Float = 1e-6;
  static inline final ROUGH_ALLOWANCE:Float = 0.25;
  static inline final SURFACE_DEFLECTION:Float = 0.01;
  /** Extra room round a clamp's keep-out, millimetres. */
  static inline final FIXTURE_MARGIN:Float = 0.05;
  static inline final MAX_PASSES:Int = 10000;

  public static function planOp(op:MachiningJobOperation, cut:CamOpCut, frame:CamJobFrame, part:Null<CamJobPart>,
      fixtures:Array<Fixture>):Result<CamPlannedOp, String> {
    if (part == null) return Err("machines the part surface, but the job declares no part");
    final type = cut.choice.cutting.type;
    if (type != "flat" && type != "ball" && type != "face_mill")
      return Err('a $type tool cannot do ${op.kind}; use a flat or ball end mill');
    return switch op.kind {
      case "waterline_rough": planWaterline(cut, frame, part, fixtures, true);
      case "waterline_finish": planWaterline(cut, frame, part, fixtures, false);
      case "surface_parallel": planParallel(cut, frame, part, fixtures);
      default: Err('Unknown operation kind "${op.kind}"');
    };
  }

  /** The cutter radius, its length out of the holder and the holder radius, millimetres, from the tool's shape. */
  static function cutterOf(cut:CamOpCut):CamWaterlineTool {
    final profile = cut.choice.tool.profile();
    final radius = profile.cuttingDiameter() / 2;
    var holder = radius;
    for (segment in profile.segments) {
      if (CutterProfile.zoneOf(segment) == CutterZone.Holder)
        holder = Math.max(holder, Math.max(CutterProfile.startOf(segment).r, CutterProfile.endOf(segment).r));
    }
    return CamWaterlineTool(radius: radius / MM, stickout: profile.fluteLength() / MM, holderRadius: holder / MM);
  }

  /** A job Z (mm) in work millimetres. */
  static inline function workZ(frame:CamJobFrame, z:Float):Float return z - frame.originZ;

  /** The part's lowest point, work millimetres. */
  static function partFloor(part:CamJobPart, frame:CamJobFrame):Float
    return part.shape.bounds().get_min().get_z() * part.mmPerUnit - frame.originZ;

  /** A copy of the part in work millimetres, which the caller closes. */
  static function workShape(part:CamJobPart, frame:CamJobFrame):Shape {
    final unit = part.mmPerUnit;
    final moved = part.shape.translate(Vector(-frame.originX / unit, -frame.originY / unit,
      -frame.originZ / unit).native());
    if (unit == 1.0) return moved;
    defer moved.close();
    return moved.scale(unit);
  }

  static function boxPart(minX:Float, maxX:Float, minY:Float, maxY:Float, minZ:Float, maxZ:Float):Part {
    final box = Part.box(maxX - minX, maxY - minY, maxZ - minZ, Min, Min, Min);
    defer box.close();
    return box.translated(Vector(minX, minY, minZ));
  }

  /** How far from a clamp the tool axis stays: the holder's radius when the clamp stands as high as the holder. */
  static function fixtureRadius(fixture:Fixture, tool:CamWaterlineTool, floor:Float):Float
    return fixture.maxZ / MM > floor + tool.stickout ? tool.holderRadius : tool.radius;

  /**
   * The clamps as one solid in work millimetres, or null without any. The setup check grows a clamp's box into a box,
   * while a waterline rounds its corners; each is widened so that the rounded path stays outside the check's corners.
   */
  static function fixtureSolid(fixtures:Array<Fixture>, tool:CamWaterlineTool, floor:Float):Null<Part> {
    if (fixtures.length == 0) return null;
    final boxes:Array<Part> = [];
    defer {
      for (box in boxes) box.close();
    }
    for (fixture in fixtures) {
      final pad = (1 - Math.sqrt(0.5)) * fixtureRadius(fixture, tool, floor) + FIXTURE_MARGIN;
      boxes.push(boxPart(fixture.minX / MM - pad, fixture.maxX / MM + pad, fixture.minY / MM - pad,
        fixture.maxY / MM + pad, fixture.minZ / MM, fixture.maxZ / MM));
    }
    return Part.fuseAll(boxes);
  }

  static function planWaterline(cut:CamOpCut, frame:CamJobFrame, part:CamJobPart, fixtures:Array<Fixture>,
      rough:Bool):Result<CamPlannedOp, String> {
    final op = cut.op;
    final top = frame.top / MM;
    final bottom = frame.bottom / MM;
    final zStart = op.zStart;
    final zEnd = op.zEnd;
    final upper = zStart == null ? top : Math.min(top, workZ(frame, zStart));
    final lower = zEnd == null ? Math.max(bottom, partFloor(part, frame)) : workZ(frame, zEnd);
    final stepdown = cut.stepdown;
    if (!(stepdown > 0)) return Err("needs a positive stepdown");
    if (lower >= upper - EPSILON) return Err("has nothing to cut between z_start and z_end");
    if (lower < bottom - EPSILON) return Err("z_end is below the stock bottom");
    if ((upper - lower) / stepdown > MAX_PASSES) return Err("needs too many levels; give a larger stepdown");
    final levels:Array<Float> = [];
    var index = 1;
    while (upper - index * stepdown > lower + EPSILON) {
      levels.push(upper - index * stepdown);
      index++;
    }
    levels.push(lower);

    final tool = cutterOf(cut);
    final solid = workShape(part, frame);
    defer solid.close();
    final stock = boxPart((frame.centreX - frame.sizeX / 2) / MM, (frame.centreX + frame.sizeX / 2) / MM,
      (frame.centreY - frame.sizeY / 2) / MM, (frame.centreY + frame.sizeY / 2) / MM, bottom, top);
    defer stock.close();
    final held = fixtureSolid(fixtures, tool, lower);
    defer held?.close();
    final defaultAllowance = rough ? ROUGH_ALLOWANCE : 0.0;
    final spec:CamWaterline.CamWaterlineSpec = {
      part: solid,
      fixture: held?.shape,
      stock: stock.shape,
      top: top,
      levels: levels,
      tool: tool,
      allowance: op.allowance ?? defaultAllowance
    };
    final cutLevels = rough ? CamWaterline.clear(spec, cut.stepover) : CamWaterline.finish(spec);
    if (!cutLevels.exists(level -> level.loops.length > 0)) return Err("has nothing the cutter can reach");
    return Ok(CamPlannedOp(cut, top - lower, [], job -> {
      job.waterline(cutLevels, cut.choice.tool, speed(cut.feed), speed(cut.plungeFeed), op.id);
    }));
  }

  /** Millimetres per minute in metres per second. */
  static inline function speed(feed:Float):Float return feed * MM / 60.0;

  /** The pass spacing: the authored fraction of the diameter, else the one leaving `scallop`, else a default. */
  static function spacingOf(op:MachiningJobOperation, diameter:Float, ball:Bool):Result<Float, String> {
    final fraction = op.stepover;
    final scallop = op.scallop;
    if (scallop != null && !ball) return Err("scallop needs a ball-nose tool");
    if (fraction != null) return Ok(fraction * diameter);
    if (scallop == null) return Ok((ball ? 0.15 : 0.5) * diameter);
    final radius = diameter / 2;
    final height = Math.min(scallop, radius);
    return Ok((2 * Math.sqrt(2 * radius * height - height * height)).clamp(0.1 * radius, 0.9 * diameter));
  }

  /** The XY extent of the passes: the authored bounds, else the selected faces, else the part and a cutter radius. */
  static function footprintOf(op:MachiningJobOperation, frame:CamJobFrame, part:CamJobPart,
      radius:Float):Result<CamFootprint, String> {
    final width = op.boundsX;
    final height = op.boundsY;
    var found:CamFootprint;
    if (CamMillingPlanner.selects(op)) {
      final indices:Array<Int> = [];
      final name = op.face;
      if (name != null) {
        indices.push(try CamMillingPlanner.namedFace(part.shape, name));
      } else {
        final feature = op.feature ?? "";
        for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
          if (CamMillingPlanner.createdBy(part.shape.elementName(CadKit.ShapeKind.Face, index), feature))
            indices.push(index);
        }
      }
      if (indices.length == 0) return Err('feature #${op.feature} has no faces on this body');
      var minX = Math.POSITIVE_INFINITY;
      var maxX = Math.NEGATIVE_INFINITY;
      var minY = Math.POSITIVE_INFINITY;
      var maxY = Math.NEGATIVE_INFINITY;
      for (index in indices) {
        final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
        defer face.close();
        final box = face.bounds();
        minX = Math.min(minX, box.get_min().get_x() * part.mmPerUnit - frame.originX);
        maxX = Math.max(maxX, box.get_max().get_x() * part.mmPerUnit - frame.originX);
        minY = Math.min(minY, box.get_min().get_y() * part.mmPerUnit - frame.originY);
        maxY = Math.max(maxY, box.get_max().get_y() * part.mmPerUnit - frame.originY);
      }
      found = CamFootprint(minX, maxX, minY, maxY);
    } else {
      final box = part.shape.bounds();
      found = CamFootprint(box.get_min().get_x() * part.mmPerUnit - frame.originX - radius,
        box.get_max().get_x() * part.mmPerUnit - frame.originX + radius,
        box.get_min().get_y() * part.mmPerUnit - frame.originY - radius,
        box.get_max().get_y() * part.mmPerUnit - frame.originY + radius);
    }
    // An authored size is centred on the stock, as for the 2.5D operations.
    final centreX = frame.centreX / MM;
    final centreY = frame.centreY / MM;
    return Ok(CamFootprint(width == null ? found.minX : centreX - width / 2,
      width == null ? found.maxX : centreX + width / 2, height == null ? found.minY : centreY - height / 2,
      height == null ? found.maxY : centreY + height / 2));
  }

  /** The stretch of the line `origin + t direction` within [low, high] on one axis; null when it misses. */
  static function slab(origin:Float, direction:Float, low:Float, high:Float):Null<{from:Float, to:Float}> {
    if (Math.abs(direction) < 1e-12) {
      return origin >= low && origin <= high ? {from: Math.NEGATIVE_INFINITY, to: Math.POSITIVE_INFINITY} : null;
    }
    final a = (low - origin) / direction;
    final b = (high - origin) / direction;
    return {from: Math.min(a, b), to: Math.max(a, b)};
  }

  /** The stretch of the line `(x, y) + t (dx, dy)` within `area` widened by `grow`; null when it misses. */
  static function inside(x:Float, y:Float, dx:Float, dy:Float, area:CamFootprint,
      grow:Float = 0.0):Null<{
        from:Float,
        to:Float
      }> {
    final a = slab(x, dx, area.minX - grow, area.maxX + grow);
    final b = slab(y, dy, area.minY - grow, area.maxY + grow);
    if (a == null || b == null) return null;
    final from = Math.max(a.from, b.from);
    final to = Math.min(a.to, b.to);
    return to - from > EPSILON ? {from: from, to: to} : null;
  }

  /**
   * Zig-zag guide lines `spacing` apart at most, `angle` radians from +X, covering `area` and leaving out what would
   * bring the tool or its holder over a clamp.
   */
  static function guidesOf(area:CamFootprint, angle:Float, spacing:Float, fixtures:Array<Fixture>,
      tool:CamWaterlineTool, floor:Float):Result<Array<Array<CamGuidePoint>>, String> {
    final dx = Math.cos(angle);
    final dy = Math.sin(angle);
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (x in [area.minX, area.maxX]) {
      for (y in [area.minY, area.maxY]) {
        final offset = y * dx - x * dy;
        low = Math.min(low, offset);
        high = Math.max(high, offset);
      }
    }
    if ((high - low) / spacing > MAX_PASSES) return Err("needs too many passes; give a larger stepover");
    final count = Math.max(1, Math.ceil((high - low) / spacing)).toInt();
    final guides:Array<Array<CamGuidePoint>> = [];
    for (line in 0...count + 1) {
      // The outermost lines of a turned raster only graze a corner; pull them just inside.
      final offset = (low + (high - low) * line / count).clamp(low + 1e-4, high - 1e-4);
      final x = -dy * offset;
      final y = dx * offset;
      final within = inside(x, y, dx, dy, area);
      if (within == null) continue;
      var pieces = [within];
      for (fixture in fixtures) {
        if (fixture.maxZ / MM <= floor) continue;
        final grow = fixtureRadius(fixture, tool, floor) + FIXTURE_MARGIN;
        final clamp = CamFootprint(fixture.minX / MM, fixture.maxX / MM, fixture.minY / MM, fixture.maxY / MM);
        final blocked = inside(x, y, dx, dy, clamp, grow);
        if (blocked == null) continue;
        final left:Array<{from:Float, to:Float}> = [];
        for (piece in pieces) {
          final before = Math.min(piece.to, blocked.from);
          final after = Math.max(piece.from, blocked.to);
          if (before - piece.from > EPSILON) left.push({from: piece.from, to: before});
          if (piece.to - after > EPSILON) left.push({from: after, to: piece.to});
        }
        pieces = left;
      }
      final forward = line % 2 == 0;
      if (!forward) pieces.reverse();
      for (piece in pieces) {
        final from = forward ? piece.from : piece.to;
        final to = forward ? piece.to : piece.from;
        guides.push([CamGuidePoint(x + dx * from, y + dy * from), CamGuidePoint(x + dx * to, y + dy * to)]);
      }
    }
    return Ok(guides);
  }

  static function planParallel(cut:CamOpCut, frame:CamJobFrame, part:CamJobPart,
      fixtures:Array<Fixture>):Result<CamPlannedOp, String> {
    final op = cut.op;
    final ball = cut.choice.cutting.type == "ball";
    final tool = cutterOf(cut);
    final spacing = try spacingOf(op, 2 * tool.radius, ball);
    if (!(spacing > 0)) return Err("needs a positive stepover");
    final allowance = op.allowance ?? 0.0;
    final zStart = op.zStart;
    final zEnd = op.zEnd;
    // Tip bounds are those of the finished path, which stands `allowance` above where the cutter touches the part.
    final floor = (zEnd == null ? partFloor(part, frame) : workZ(frame, zEnd)) - allowance;
    final ceiling = zStart == null ? Math.POSITIVE_INFINITY : workZ(frame, zStart) - allowance;
    final area = try footprintOf(op, frame, part, tool.radius);
    final guides = try guidesOf(area, CamJob.deg(op.angle ?? 0.0).value, spacing, fixtures, tool, floor);

    final solid = workShape(part, frame);
    defer solid.close();
    final surface = CamSurface(solid, ball ? Ball(tool.radius) : Flat(tool.radius), SURFACE_DEFLECTION);
    // A straight move across the corner where the tool leaves a round for a flat stands above it; a short step keeps that
    // below the cusp between passes.
    final step = Math.min(0.1, tool.radius / 10);
    final top = frame.top;
    final lift = allowance * MM;
    final paths:Array<CamSurface.CamSurfacePath> = [];
    var lowest = Math.POSITIVE_INFINITY;
    for (guide in guides) {
      final runs = surface.project(guide, step, floor - EPSILON, false, 0.0, 1e-4, ceiling + EPSILON);
      // `project` may turn a run round; put it, and the runs of one guide, back in the guide's direction.
      final ux = guide[1].x - guide[0].x;
      final uy = guide[1].y - guide[0].y;
      function along(point:Vec3):Float return point.x * ux + point.y * uy;
      runs.sort((a, b) -> std.Comparison.compare(Math.min(along(a.points[0]), along(a.points[a.points.length - 1])),
        Math.min(along(b.points[0]), along(b.points[b.points.length - 1]))));
      for (run in runs) {
        final points = [for (p in run.points) Vec3(p.x, p.y, p.z + lift)];
        if (along(points[points.length - 1]) < along(points[0])) points.reverse();
        for (p in points) lowest = Math.min(lowest, p.z);
        // What an earlier pass left is unknown: rapid no lower than over the stock top.
        paths.push(CamSurface.CamSurfacePath(points:, above: Math.max(0.0, top - points[0].z)));
      }
    }
    if (paths.length == 0) return Err("has no surface to finish within its bounds");
    final spaced = CamOpCut(op, cut.choice, cut.rpm, cut.feed, cut.plungeFeed, cut.stepdown, spacing);
    return Ok(CamPlannedOp(spaced, Math.max(0.0, (top - lowest) / MM), [], job -> {
      job.projection(paths, cut.choice.tool, speed(cut.feed), speed(cut.plungeFeed), op.id);
    }));
  }
}
