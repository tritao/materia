package camkit;

import CadKit;
import cadkit.Edge;
import cadkit.ElementNames;
import cadkit.Face;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.AssetStore;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.FaceTopologyQuery;
import cadkit.parametric.PartHxonExtension;
import camkit.CamToolCatalog.CamCatalogTool;
import camkit.CamToolCatalog.CamCutRecommendation;
import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import componentkit.extensions.MachiningJobExtension.MachiningJobOperation;
import componentkit.extensions.MachiningJobExtension.MachiningJobTool;
import materialkit.MaterialLibrary;
import spatialkit.LengthUnit;
import spatialkit.Vec3;
import std.Result;
import std.fs.Files;
import std.fs.Path;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.path.MoveKind;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.tool.Tool;

typedef CamJobCompileOptions = {
  /** Directory `part` paths are relative to; by default the job file's. */
  ?baseDir:String,
  /** Part source to compile instead of reading `part` from disk. */
  ?partSourceOverride:String,
  ?assetStore:AssetStore,
  /** Block kinds the part may use beyond the built-in ones, such as sheet metal. */
  ?extensions:Array<PartHxonExtension>
}

/** What one job operation compiled to. Depths are below the stock top; holes are in work coordinates, metres. */
struct CamOpSummary {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final toolId:String;
  public final rpm:Float;
  public final feedMmPerMin:Float;
  public final depthMm:Float;
  public final stepdownMm:Float;
  public final cycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final peakPowerW:Float;
  public final holes:Array<Vec3>;
}

/** A compiled machining job. It holds no CAD handles. */
struct CamCompiledJob {
  public final program:ToolpathProgram;
  public final setup:Setup;
  public final operations:Array<CamOpSummary>;
  public final totalCycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final peakPowerW:Float;
  public final materialId:String;
  public final warnings:Array<String>;
}

/** The stock and work zero in work coordinates (metres), plus the part when the job names one. */
private struct CamJobFrame {
  /** Work zero in job coordinates, millimetres. */
  public final originX:Float;
  public final originY:Float;
  public final originZ:Float;
  public final centreX:Float;
  public final centreY:Float;
  public final sizeX:Float;
  public final sizeY:Float;
  public final top:Float;
  public final bottom:Float;
  public final safeZ:Float;
}

/** The part body being cut; `shape` is borrowed from the open document. */
private struct CamJobPart {
  public final shape:Shape;
  public final unit:String;
  public final mmPerUnit:Float;
}

private struct CamToolChoice {
  public final tool:Tool;
  public final cutting:CamCatalogTool;
  public final recommendation:Null<CamCutRecommendation>;
  public final rpm:Null<Float>;
}

/** Cutting values of one operation: millimetres and millimetres per minute. */
private struct CamOpCut {
  public final op:MachiningJobOperation;
  public final choice:CamToolChoice;
  public final rpm:Float;
  public final feed:Float;
  public final plungeFeed:Float;
  public final stepdown:Float;
  public final stepover:Float;
}

/** The resolved geometry of one operation; `emit` appends its toolpath. */
private struct CamPlannedOp {
  public final cut:CamOpCut;
  public final depthMm:Float;
  public final holes:Array<Vec3>;
  public final emit:(CamJob) -> Void;
}

private struct CamBore {
  public final x:Float;
  public final y:Float;
  public final diameter:Float;
  public final bottom:Float;
  public final top:Float;
}

/**
 * Compiles a declarative `machiningJob` into an exact toolpath program.
 *
 * Job coordinates are the part's. The stock is centred on `stock.origin` in X and Y and rises from its Z; work zero is
 * `setup.origin`, by default the centre of the stock's top. `safe_z` is the clearance above the stock and every
 * fixture, and each operation is checked against the fixtures and the stock bottom before the program is returned.
 */
class CamJobCompiler {
  static inline final RAPID_METRES_PER_SECOND:Float = 0.05;
  static inline final MM:Float = 0.001;
  static inline final EPSILON:Float = 1e-9;

  public static function compile(job:MachiningJobAttachment,
      ?options:CamJobCompileOptions):Result<CamCompiledJob, String> {
    try {
      final partRef = job.part;
      if (partRef == null) return compileWith(job, null);
      final refParts = partRef.split("#");
      final file = refParts[0];
      final bodyName = refParts.length > 1 ? refParts.slice(1).join("#") : null;
      final source = options?.partSourceOverride ?? try readPart(job, file, options?.baseDir);
      final document = try DocumentHxon.parse(source, extensions: options?.extensions, assetStore: options?.assetStore)
        .mapErr(error -> 'Part "$file": $error');
      defer document.close();
      var shape:Null<Shape> = null;
      if (bodyName == null) {
        shape = document.result();
      } else {
        final body = document.bodies.find(item -> item.name == bodyName);
        if (body == null) {
          return Err('Part "$file" has no body "$bodyName" (bodies: ${document.bodies.map(b -> b.name).join(", ")})');
        }
        shape = body.output.currentShape();
      }
      if (shape == null) return Err('Part "$partRef" has no solid');
      final unit = document.part.length_unit;
      return compileWith(job, CamJobPart(shape, unit, LengthUnit.metresPerUnit(unit) * 1000.0));
    } catch (error:Exception) {
      return Err('${error.message}');
    }
  }

  static function readPart(job:MachiningJobAttachment, file:String, baseDir:Null<String>):Result<String, String> {
    var path = file;
    if (!Path.of(file).isAbsolute()) {
      final jobPath = job.path;
      var base = baseDir;
      if (base == null && jobPath != null) base = Path.of(jobPath).parent()?.toString();
      if (base == null) return Err('Part "$file" is relative: pass baseDir or open the job from a file');
      path = Path.of(base).join(file).toString();
    }
    return Files.readText(path).mapErr(error -> 'Failed to read part $path: $error');
  }

  static function compileWith(job:MachiningJobAttachment, part:Null<CamJobPart>):Result<CamCompiledJob, String> {
    final warnings:Array<String> = [];
    final frame = frameOf(job);
    final setup = setupOf(job, frame);
    final material = MaterialLibrary.resolve(job.stock.material);
    final materialId = material?.id ?? job.stock.material;
    final choices = Map<String, CamToolChoice>();
    for (index in 0...job.tools.length) {
      final declared = job.tools[index];
      final drilling = job.operations.exists(op -> op.toolId == declared.id && op.kind == "drill");
      choices.set(declared.id, try chooseTool(declared, index + 1, drilling, materialId));
    }

    final planned:Array<CamPlannedOp> = [];
    final summaries:Array<CamOpSummary> = [];
    for (op in job.operations) {
      final choice = choices.get(op.toolId);
      if (choice == null) return Err('Operation "${op.id}" references unknown tool #${op.toolId}');
      final plan = try planOp(op, try cutOf(op, choice), frame, part, warnings)
        .mapErr(error -> 'Operation "${op.id}": $error');
      // Each operation is emitted alone first, so that a collision names it and its time is its own.
      final alone = newJob(frame, plan.cut.rpm);
      var program:Null<ToolpathProgram> = null;
      try {
        plan.emit(alone);
        program = alone.finish(setup);
        setup.validate(program.ops, program.tools);
      } catch (error:Exception) {
        return Err('Operation "${op.id}": ${error.message}');
      }
      if (program == null) return Err('Operation "${op.id}" produced no toolpath');
      planned.push(plan);
      summaries.push(summarize(plan, program, materialId, warnings));
    }

    final camJob = newJob(frame, planned[0].cut.rpm);
    for (plan in planned) {
      camJob.withSpindleSpeed(plan.cut.rpm);
      plan.emit(camJob);
    }
    final program = camJob.finish(setup);
    var peakForce = 0.0;
    var peakPower = 0.0;
    for (summary in summaries) {
      peakForce = Math.max(peakForce, summary.peakForceN);
      peakPower = Math.max(peakPower, summary.peakPowerW);
    }
    return Ok(CamCompiledJob(program, setup, summaries, secondsOf(program), peakForce, peakPower, materialId,
      warnings));
  }

  static function newJob(frame:CamJobFrame, rpm:Float):CamJob
    return CamJob(frame.safeZ, rpm, Vec3(0.0, 0.0, frame.safeZ));

  static function frameOf(job:MachiningJobAttachment):CamJobFrame {
    final stock = job.stock;
    final origin = job.setup?.origin ?? [stock.origin[0], stock.origin[1], stock.origin[2] + stock.z];
    final top = (stock.origin[2] + stock.z - origin[2]) * MM;
    var highest = top;
    for (fixture in job.setup?.fixtures ?? []) highest = Math.max(highest, (fixture.maxZ - origin[2]) * MM);
    return CamJobFrame(origin[0], origin[1], origin[2], (stock.origin[0] - origin[0]) * MM,
      (stock.origin[1] - origin[1]) * MM, stock.x * MM, stock.y * MM, top, top - stock.z * MM,
      highest + (job.setup?.safeZ ?? 5.0) * MM);
  }

  static function setupOf(job:MachiningJobAttachment, frame:CamJobFrame):Setup {
    final fixtures = [for (f in job.setup?.fixtures ?? []) Fixture(f.name, (f.minX - frame.originX) * MM,
      (f.maxX - frame.originX) * MM, (f.minY - frame.originY) * MM, (f.maxY - frame.originY) * MM,
      (f.minZ - frame.originZ) * MM, (f.maxZ - frame.originZ) * MM)];
    final stock = SetupStock({
      minX: frame.centreX - frame.sizeX / 2,
      maxX: frame.centreX + frame.sizeX / 2,
      minY: frame.centreY - frame.sizeY / 2,
      maxY: frame.centreY + frame.sizeY / 2,
      top: frame.top,
      bottom: frame.bottom,
      safeZ: frame.safeZ,
      fixtures: fixtures
    });
    return Setup("1", Vec3(frame.originX * MM, frame.originY * MM, frame.originZ * MM), stock);
  }

  /** The tool's catalog entry with the job's overrides, and its recommended values in the stock material. */
  static function chooseTool(declared:MachiningJobTool, number:Int, drilling:Bool,
      materialId:String):Result<CamToolChoice, String> {
    var entry:Null<CamCatalogTool> = null;
    final reference = declared.catalog;
    if (reference != null) {
      entry = CamToolCatalog.lookup(reference);
      if (entry == null) return Err('Tool #${declared.id} references unknown catalog tool "$reference"');
    }
    final diameter = declared.diameter ?? entry?.diameter;
    final flutes = declared.flutes ?? entry?.flutes;
    if (diameter == null || flutes == null) return Err('Tool #${declared.id} needs a diameter and flute count');
    final fluteLength = declared.fluteLength ?? entry?.fluteLength;
    final unnamed = drilling ? "drill" : "flat";
    final type = declared.toolType ?? entry?.type ?? unnamed;
    final cutting = CamCatalogTool(reference ?? declared.id, declared.label, type, diameter, flutes, fluteLength);
    final recommendation = switch CamToolCatalog.recommendCut(cutting, materialId) {
      case Ok(value): value;
      case Err(_): null;
    };
    final tool = Tool(number, 0.0, diameter * MM, null, fluteLength == null ? null : fluteLength * MM, null,
      {flutes: flutes});
    return Ok(CamToolChoice(tool, cutting, recommendation, declared.rpm));
  }

  static function cutOf(op:MachiningJobOperation, choice:CamToolChoice):Result<CamOpCut, String> {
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

  static function planOp(op:MachiningJobOperation, cut:CamOpCut, frame:CamJobFrame, part:Null<CamJobPart>,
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

  static function selects(op:MachiningJobOperation):Bool return op.face != null || op.feature != null;

  static function partOf(part:Null<CamJobPart>):Result<CamJobPart, String>
    return part == null ? Err("selects part geometry, but the job declares no part") : Ok(part);

  static function workZ(part:CamJobPart, frame:CamJobFrame, z:Float):Float
    return (z * part.mmPerUnit - frame.originZ) * MM;

  /** Whether a face's creator tag belongs to `feature`, including its cutting tools and bolt-circle bores. */
  static function createdBy(name:String, feature:String):Bool {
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
  static function namedFace(shape:Shape, name:String):Result<Int, String> {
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

  static function secondsOf(program:ToolpathProgram):Float {
    var seconds = 0.0;
    for (op in program.ops) {
      switch op {
        case Move(kind, geometry, feed, _, _), MachineMove(kind, geometry, feed, _, _):
          final rapid = kind == MoveKind.Rapid || kind == MoveKind.Link || kind == MoveKind.Retract;
          seconds += GeometryTools.length(geometry) / (rapid ? RAPID_METRES_PER_SECOND : feed);
        case Dwell(duration, _):
          seconds += duration;
        case _:
      }
    }
    return seconds;
  }

  static function summarize(plan:CamPlannedOp, program:ToolpathProgram, materialId:String,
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
      secondsOf(program), force, power, plan.holes);
  }
}
