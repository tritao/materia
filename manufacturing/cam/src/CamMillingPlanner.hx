package materia.cam;

import CadKit;
import materia.cad.Edge;
import materia.cad.ElementNames;
import materia.cad.Face;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cam.CamJobCompiler.CamOpSummary;
import materia.cam.CamSetupFrame.CamJobFrame;
import materia.cam.CamSetupFrame.CamJobPart;
import materia.cam.CamToolCatalog.CamCatalogTool;
import materia.cam.CamToolCatalog.CamCutRecommendation;
import materia.jobs.MachiningJobExtension.MachiningJobOperation;
import materia.spatial.Vec3;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import std.Result;

internal struct CamToolChoice {
  public final tool:Tool;
  public final cutting:CamCatalogTool;
  public final recommendation:Null<CamCutRecommendation>;
  public final rpm:Null<Float>;
  /** The tool's number in the job's tool list. */
  public final number:Int;
}

/** Cutting values of one operation: millimetres and millimetres per minute. */
internal struct CamOpCut {
  public final op:MachiningJobOperation;
  public final choice:CamToolChoice;
  public final rpm:Float;
  public final feed:Float;
  public final plungeFeed:Float;
  public final stepdown:Float;
  public final stepover:Float;
}

/** The resolved geometry of one operation; `emit` appends its toolpath. */
internal struct CamPlannedOp {
  public final cut:CamOpCut;
  public final depthMm:Float;
  public final holes:Array<Vec3>;
  public final emit:(CamJob) -> Void;
}

internal struct CamBore {
  public final x:Float;
  public final y:Float;
  public final diameter:Float;
  public final bottom:Float;
  public final top:Float;
}

/** Reads 2.5D facing, pocket, profile and drilling geometry from the part and plans each operation's toolpath. */
internal class CamMillingPlanner {
  static inline final MM:Float = 0.001;
  static inline final EPSILON:Float = 1e-9;
  static inline final DRILL_POINT_ANGLE:Float = 118.0 * Math.PI / 180.0;
  static inline final CHAMFER_TIP_ANGLE:Float = Math.PI / 2;

  /**
    The shape of a milling or drilling tool, in metres: the cutting zone, a shank of the same diameter that sticks out
    a further `max(15mm, 2d)`, and a holder of radius `max(12mm, 1.5d)`, 40 mm tall. A tool whose flute length is
    unknown is given `Tool.DEFAULT_FLUTE_LENGTH`; flutes shorter than its tip are lengthened to cover it.
   **/
  public static function cutterProfile(type:String, diameter:Float, fluteLength:Null<Float>):CutterProfile {
    final radius = diameter / 2;
    final flute = fluteLength ?? Tool.DEFAULT_FLUTE_LENGTH;
    final cutting = switch type {
      case "ball": CutterProfile.ball(diameter, Math.max(flute, radius));
      case "drill": pointed(diameter, DRILL_POINT_ANGLE, flute);
      case "chamfer": pointed(diameter, CHAMFER_TIP_ANGLE, flute);
      default: CutterProfile.flat(diameter, flute);
    };
    return cutting.withShank(diameter, Math.max(15 * MM, 2 * diameter))
      .withHolder(2 * Math.max(12 * MM, 1.5 * diameter), 40 * MM);
  }

  static function pointed(diameter:Float, includedAngle:Float, flute:Float):CutterProfile
    return CutterProfile.vee(diameter, includedAngle,
      Math.max(flute, diameter / 2 / Math.tan(includedAngle / 2)));

  public static function newJob(frame:CamJobFrame, rpm:Float):CamJob
    return CamJob(frame.safeZ, rpm, Vec3(0.0, 0.0, frame.safeZ));

  public static function cutOf(op:MachiningJobOperation, choice:CamToolChoice):Result<CamOpCut, String> {
    final recommended = choice.recommendation;
    final rpm = choice.rpm ?? recommended?.rpm;
    var feed = op.feedrate;
    if (feed == null && rpm != null && recommended != null)
      feed = rpm * choice.cutting.flutes * recommended.chipLoadMm;
    if (rpm == null || feed == null) {
      return Err('Operation "${op.id}" needs an authored rpm and feedrate: the stock material has no cutting data');
    }
    final diameter = choice.cutting.diameter;
    final plunge = choice.cutting.type == "drill" ? feed : feed * 0.3;
    return Ok(CamOpCut(op, choice, rpm, feed, plunge,
      op.stepdown ?? recommended?.stepdownMm ?? diameter * 0.5,
      (op.stepover ?? recommended?.stepoverFraction ?? 0.45) * diameter));
  }

  public static function planOp(op:MachiningJobOperation, cut:CamOpCut, frame:CamJobFrame, part:Null<CamJobPart>,
      warnings:Array<String>):Result<CamPlannedOp, String> {
    return switch op.kind {
      case "facing": planFacing(cut, frame, part);
      case "pocket": planPocket(cut, frame, part);
      case "profile": planProfile(cut, frame, part);
      case "drill": planDrill(cut, frame, part, warnings);
      default: Err('Unknown operation kind "${op.kind}"');
    };
  }

  /** Millimetres per minute in metres per second. */
  static inline function speed(feed:Float):Float return feed * MM / 60.0;

  public static function selects(op:MachiningJobOperation):Bool return op.face != null || op.feature != null;

  static function partOf(part:Null<CamJobPart>):Result<CamJobPart, String>
    return part == null ? Err("selects part geometry, but the job declares no part") : Ok(part);

  static function workZ(part:CamJobPart, frame:CamJobFrame, z:Float):Float
    return (z * part.mmPerUnit - frame.originZ) * MM;

  /** Whether a face's creator tag belongs to `feature`, including its cutting tools and bolt-circle bores. */
  public static function createdBy(name:String, feature:String):Bool {
    final tag = ElementNames.creatorTag(name);
    final prefix = 'hxon-$feature';
    if (tag == prefix || tag == prefix + "-tool") return true;
    final bcPrefix = prefix + "-bc";
    if (!tag.startsWith(bcPrefix)) return false;
    final suffix = tag.split(bcPrefix).slice(1).join(bcPrefix);
    return Int.parse(suffix.replace("-tool", "")).isOk();
  }

  /**
   * The face with persistent name `name`. The short form `hxon-<id>:<role>`, without the parts in parentheses, also
   * finds a feature's face when only one carries it, including one its cutting tool left.
   */
  public static function namedFace(shape:Shape, name:String):Result<Int, String> {
    if (FaceTopologyQuery.resolveFace(shape, ByName(name)) is Ok(index)) return Ok(index);
    final nameParts = name.split(":");
    final found:Array<Int> = [];
    if (nameParts.length > 1 && nameParts[0] != "") {
      final head = nameParts[0];
      final tail = nameParts.slice(1).join(":");
      final prefixes = [name, '$head-tool:$tail'];
      for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final full = shape.elementName(CadKit.ShapeKind.Face, index);
        if (prefixes.exists(prefix -> full == prefix || full.startsWith(prefix + "("))) found.push(index);
      }
    }
    if (found.length == 1) return Ok(found[0]);
    return Err(found.length == 0 ? 'The face "$name" is not on this solid'
      : 'The face name "$name" matches ${found.length} faces; give the full name');
  }

  /** The upward flat face that `face` names, or the only one `feature` created. */
  static function flatFace(part:CamJobPart, op:MachiningJobOperation):Result<Int, String> {
    final name = op.face;
    if (name != null) {
      final index = try namedFace(part.shape, name);
      return isUpward(part.shape, index) ? Ok(index) : Err('face "$name" is not a flat face looking up (+Z)');
    }
    final feature = op.feature ?? "";
    final found:Array<Int> = [];
    for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      if (createdBy(part.shape.elementName(CadKit.ShapeKind.Face, index), feature) && isUpward(part.shape, index))
        found.push(index);
    }
    return found.length == 1 ? Ok(found[0])
      : Err('feature #$feature has ${found.length} flat faces looking up; select one with face');
  }

  static function isUpward(shape:Shape, index:Int):Bool {
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    return face.surfaceKind() == CadKit.SurfaceKind.Plane
      && Vector.fromNative(face.faceNormal()).normalized().z > 1.0 - 1e-6;
  }

  static function faceHeight(part:CamJobPart, frame:CamJobFrame, index:Int):Float {
    final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    return workZ(part, frame, face.center().get_z());
  }

  /** A copy of face `index` moved into work XY at height `level`, which the caller closes. */
  static function faceAt(part:CamJobPart, frame:CamJobFrame, index:Int, level:Float):Shape {
    final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    final z = face.center().get_z();
    return face.translate(Vector(-frame.originX / part.mmPerUnit, -frame.originY / part.mmPerUnit,
      level / MM / part.mmPerUnit - z).native());
  }

  /** The face's boundaries at height `level`, the outer one first. With `islandsOnly`, holes going down are left out. */
  static function boundaries(part:CamJobPart, frame:CamJobFrame, index:Int, level:Float,
      islandsOnly:Bool):Array<CamContour> {
    final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    final moved = faceAt(part, frame, index, level);
    defer moved.close();
    final contours:Array<CamContour> = [];
    final rising:Array<Bool> = [];
    var outer = 0;
    for (wireIndex in 0...moved.subshapeCount(CadKit.ShapeKind.Wire)) {
      final wire = moved.subshape(CadKit.ShapeKind.Wire, wireIndex);
      final edges = [for (i in 0...wire.subshapeCount(CadKit.ShapeKind.Edge))
        Edge(wire.subshape(CadKit.ShapeKind.Edge, i))];
      defer {
        for (edge in edges) edge.close();
        wire.close();
      }
      contours.push(CamContour.fromEdges(edges, part.unit));
      rising.push(!islandsOnly || wireRises(part.shape, face, wireIndex));
      if (Math.abs(contours[wireIndex].signedArea) > Math.abs(contours[outer].signedArea)) outer = wireIndex;
    }
    final result = [contours[outer]];
    for (i in 0...contours.length) {
      if (i != outer && rising[i]) result.push(contours[i]);
    }
    return result;
  }

  /** Whether a face next to this boundary of `face` reaches above it: an island's wall rather than a hole. */
  static function wireRises(shape:Shape, face:Shape, wireIndex:Int):Bool {
    final level = face.center().get_z();
    final wire = face.subshape(CadKit.ShapeKind.Wire, wireIndex);
    defer wire.close();
    for (i in 0...wire.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = wire.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      final neighbours = shape.ancestors(edge, CadKit.ShapeKind.Face);
      defer {
        for (neighbour in neighbours) neighbour.close();
      }
      for (neighbour in neighbours) {
        if (neighbour.bounds().get_max().get_z() > level + 1e-6) return true;
      }
    }
    return false;
  }

  static function rectangle(x:Float, y:Float, width:Float, height:Float, z:Float):CamContour {
    final w = width / 2;
    final h = height / 2;
    return CamContour([Vec3(x - w, y - h, z), Vec3(x + w, y - h, z), Vec3(x + w, y + h, z), Vec3(x - w, y + h, z)]);
  }

  static function boundsContour(cut:CamOpCut, frame:CamJobFrame):CamContour {
    final width = cut.op.boundsX;
    final height = cut.op.boundsY;
    return rectangle(frame.centreX, frame.centreY, width == null ? frame.sizeX : width * MM,
      height == null ? frame.sizeY : height * MM, frame.top);
  }

  static function planned(cut:CamOpCut, frame:CamJobFrame, target:Float, emit:(CamJob) -> Void,
      ?holes:Array<Vec3>):Result<CamPlannedOp, String> {
    if (target >= frame.top - EPSILON) return Err("has nothing to cut below the stock top; give a depth");
    return Ok(CamPlannedOp(cut, (frame.top - target) / MM, holes ?? [], emit));
  }

  static function planFacing(cut:CamOpCut, frame:CamJobFrame,
      part:Null<CamJobPart>):Result<CamPlannedOp, String> {
    final op = cut.op;
    var contour = boundsContour(cut, frame);
    var floor:Null<Float> = null;
    if (selects(op)) {
      final body = try partOf(part);
      final index = try flatFace(body, op);
      floor = faceHeight(body, frame, index);
      contour = boundaries(body, frame, index, frame.top, false)[0];
    }
    final depth = op.depth;
    final target = depth != null ? frame.top - depth * MM : floor;
    if (target == null) return Err("needs a depth");
    var lowX = contour.vertices[0].x;
    var lowY = contour.vertices[0].y;
    var highX = lowX;
    var highY = lowY;
    for (vertex in contour.vertices) {
      lowX = Math.min(lowX, vertex.x);
      lowY = Math.min(lowY, vertex.y);
      highX = Math.max(highX, vertex.x);
      highY = Math.max(highY, vertex.y);
    }
    return planned(cut, frame, target, job -> {
      job.surface(Vec3(lowX, lowY, frame.top), Vec3(highX, highY, frame.top), cut.choice.tool, target,
        speed(cut.feed), cut.stepover * MM,
        {stepDown: cut.stepdown * MM, plungeFeed: speed(cut.plungeFeed), featureRef: op.id});
    });
  }

  static function planPocket(cut:CamOpCut, frame:CamJobFrame,
      part:Null<CamJobPart>):Result<CamPlannedOp, String> {
    final op = cut.op;
    var contours = [boundsContour(cut, frame)];
    var floor:Null<Float> = null;
    if (selects(op)) {
      final body = try partOf(part);
      final index = try flatFace(body, op);
      floor = faceHeight(body, frame, index);
      contours = boundaries(body, frame, index, frame.top, true);
    }
    final depth = op.depth;
    final target = depth != null ? frame.top - depth * MM : floor;
    if (target == null) return Err("needs a depth");
    return planned(cut, frame, target, job -> {
      job.pocketContours(contours[0], contours.slice(1), cut.choice.tool, target, speed(cut.feed), cut.stepover * MM,
        {stepDown: cut.stepdown * MM, plungeFeed: speed(cut.plungeFeed), featureRef: op.id});
    });
  }

  static function planProfile(cut:CamOpCut, frame:CamJobFrame,
      part:Null<CamJobPart>):Result<CamPlannedOp, String> {
    final op = cut.op;
    var contours = [boundsContour(cut, frame)];
    var through:Null<Float> = null;
    var side = op.side;
    if (selects(op)) {
      final body = try partOf(part);
      final index = try flatFace(body, op);
      through = workZ(body, frame, body.shape.bounds().get_min().get_z());
      contours = boundaries(body, frame, index, frame.top, false);
    } else {
      side = side ?? "outside";
    }
    final depth = op.depth;
    final target = depth != null ? frame.top - depth * MM : through;
    if (target == null) return Err("needs a depth");
    // Without a side, holes are cut inside before the outer boundary releases the part.
    final cuts:Array<{contour:CamContour, side:String}> = [];
    final holes = contours.slice(1);
    if (side == null) {
      for (hole in holes) cuts.push({contour: hole, side: "inside"});
      cuts.push({contour: contours[0], side: "outside"});
    } else if (side == "inside" && holes.length > 0) {
      for (hole in holes) cuts.push({contour: hole, side: "inside"});
    } else {
      cuts.push({contour: contours[0], side: side});
    }
    return planned(cut, frame, target, job -> {
      for (item in cuts) {
        job.profile(item.contour, cut.choice.tool, target, speed(cut.feed), item.side, cut.stepdown * MM,
          {plungeFeed: speed(cut.plungeFeed), featureRef: op.id});
      }
    });
  }

  static function planDrill(cut:CamOpCut, frame:CamJobFrame, part:Null<CamJobPart>,
      warnings:Array<String>):Result<CamPlannedOp, String> {
    final op = cut.op;
    final diameter = cut.choice.cutting.diameter;
    final depth = op.depth;
    final holes:Array<Vec3> = [];
    var target:Null<Float> = depth == null ? null : frame.top - depth * MM;
    if (selects(op)) {
      final body = try partOf(part);
      final bores = try boresOf(body, op);
      var bottom = Math.POSITIVE_INFINITY;
      for (bore in bores) {
        final size = bore.diameter * body.mmPerUnit;
        if (diameter > size + 0.01) return Err('tool Ø${diameter} mm does not fit the Ø${size.roundTo(3)} mm hole');
        if (diameter < size - 0.05)
          warnings.push('Operation "${op.id}": tool Ø${diameter} mm leaves the Ø${size.roundTo(3)} mm hole undersize');
        holes.push(Vec3((bore.x * body.mmPerUnit - frame.originX) * MM,
          (bore.y * body.mmPerUnit - frame.originY) * MM, frame.top));
        // With a depth, each hole is drilled that far below its own mouth.
        final floor = depth == null ? workZ(body, frame, bore.bottom) : workZ(body, frame, bore.top) - depth * MM;
        if (depth == null && Math.abs(floor - bottom) > 1e-7 && Math.isFinite(bottom))
          return Err("selects holes of different depths; drill them in separate operations or give a depth");
        if (depth != null && Math.isFinite(bottom) && Math.abs(floor - bottom) > 1e-7)
          return Err("selects holes starting at different heights; drill them in separate operations");
        bottom = floor;
      }
      target = bottom;
    } else {
      final width = op.boundsX;
      final height = op.boundsY;
      if (width != null && height != null && width > diameter && height > diameter) {
        holes.push(Vec3(frame.centreX - width * MM / 2, frame.centreY - height * MM / 2, frame.top));
        holes.push(Vec3(frame.centreX + width * MM / 2, frame.centreY - height * MM / 2, frame.top));
        holes.push(Vec3(frame.centreX + width * MM / 2, frame.centreY + height * MM / 2, frame.top));
        holes.push(Vec3(frame.centreX - width * MM / 2, frame.centreY + height * MM / 2, frame.top));
      } else {
        holes.push(Vec3(frame.centreX, frame.centreY, frame.top));
      }
    }
    if (target == null) return Err("needs a depth");
    final end = target;
    final peck = (frame.top - end) / MM > diameter * 1.5 ? (op.stepdown ?? Math.max(1.0, diameter * 0.75)) : 0.0;
    return planned(cut, frame, end, job -> {
      job.drill(holes, cut.choice.tool, end, Math.min(frame.safeZ, frame.top + MM), speed(cut.feed), op.id, peck * MM);
    }, holes);
  }

  /** The vertical bores `feature` cut, or the one cylindrical face `face` names, in part units. */
  static function boresOf(part:CamJobPart, op:MachiningJobOperation):Result<Array<CamBore>, String> {
    final indices:Array<Int> = [];
    final name = op.face;
    final feature = op.feature ?? "";
    if (name != null) {
      indices.push(try namedFace(part.shape, name));
    } else {
      for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        if (createdBy(part.shape.elementName(CadKit.ShapeKind.Face, index), feature)) indices.push(index);
      }
    }
    final bores:Array<CamBore> = [];
    for (index in indices) {
      final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) {
        if (name != null) return Err('face "$name" is not cylindrical');
        continue;
      }
      final axis = face.faceAxis();
      if (Math.abs(Vector.fromNative(axis.get_direction()).normalized().z) < 1.0 - 1e-6)
        return Err("selects a hole that is not vertical");
      final box = face.bounds();
      final x = axis.get_origin().get_x();
      final y = axis.get_origin().get_y();
      final bore = CamBore(x, y, axis.get_radius() * 2, box.get_min().get_z(), box.get_max().get_z());
      // Split faces and counterbores share an axis: the narrowest cylinder is the drilled bore.
      final same = bores.findIndex(other -> Math.abs(other.x - x) < 1e-6 && Math.abs(other.y - y) < 1e-6);
      if (same < 0) {
        bores.push(bore);
      } else {
        final other = bores[same];
        bores[same] = CamBore(x, y, Math.min(other.diameter, bore.diameter), Math.min(other.bottom, bore.bottom),
          Math.max(other.top, bore.top));
      }
    }
    return bores.length == 0 ? Err('feature #$feature has no holes on this body') : Ok(bores);
  }

  public static function summarize(plan:CamPlannedOp, seconds:Float, materialId:String,
      warnings:Array<String>):CamOpSummary {
    final cut = plan.cut;
    final op = cut.op;
    final diameter = cut.choice.cutting.diameter;
    final drilling = op.kind == "drill";
    var force = 0.0;
    var power = 0.0;
    final recommended = cut.choice.recommendation;
    if (recommended == null) {
      final warning = 'No cutting data for "$materialId": cutting force and power are not estimated';
      if (!warnings.contains(warning)) warnings.push(warning);
    } else {
      final kc = recommended.specificCuttingForceNPerMm2;
      // A drill's two lips each cut to the radius; a mill cuts one stepdown deep.
      final depthOfCut = drilling ? diameter / 2 : Math.min(cut.stepdown, plan.depthMm);
      force = MillingForces.peakToothForce(kc, cut.choice.tool, speed(cut.feed), cut.rpm, depthOfCut * MM);
      final width = op.kind == "profile" ? diameter : cut.stepover;
      final section = drilling ? Math.PI * diameter * diameter / 4 : width * depthOfCut;
      power = kc * section * cut.feed / 60.0 / 1000.0;
    }
    return CamOpSummary(op.id, op.label, op.kind, op.toolId, cut.rpm, cut.feed, plan.depthMm, cut.stepdown,
      seconds, force, power, plan.holes);
  }
}
