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
import camkit.CamTurningPlanner.CamTurnedOutside;
import camkit.CamTurningPlanner.CamTurningPath;
import camkit.CamTurningPlanner.CamTurningPlan;
import camkit.CamTurningPlanner.CamTurningRequest;
import camkit.CamTurningPlanner.CamTurningSpan;
import camkit.CamTurningPlanner.CamTurningStock;
import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import componentkit.extensions.MachiningJobExtension.MachiningJobDocumentKind;
import componentkit.extensions.MachiningJobExtension.MachiningJobFixture;
import componentkit.extensions.MachiningJobExtension.MachiningJobOperation;
import componentkit.extensions.MachiningJobExtension.MachiningJobSetup;
import componentkit.extensions.MachiningJobExtension.MachiningJobTool;
import materialkit.MaterialLibrary;
import spatialkit.LengthUnit;
import spatialkit.Vec3;
import std.Result;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.tool.Tool;
import toolpathkit.tool.ToolLibrary;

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

/** What one setup compiled to, in its own work coordinates. */
struct CamSetupResult {
  public final setupId:String;
  public final label:String;
  public final workOffset:String;
  public final orientation:String;
  public final indexAxis:Null<String>;
  public final indexAngleDeg:Null<Float>;
  /** Whether `program` is a lathe program, posted by `cnckit.CncLatheWriter`. */
  public final turning:Bool;
  /** This setup's program alone, which can be posted by itself. */
  public final program:ToolpathProgram;
  public final setup:Setup;
  public final operations:Array<CamOpSummary>;
  public final cycleTimeSeconds:Float;
}

/**
 * A compiled machining job. It holds no CAD handles. `program` runs every setup in turn, stopping (`M0`) where the
 * part has to be re-clamped; `setup` is the first one.
 */
struct CamCompiledJob {
  public final program:ToolpathProgram;
  public final setup:Setup;
  public final operations:Array<CamOpSummary>;
  public final totalCycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final peakPowerW:Float;
  public final materialId:String;
  public final warnings:Array<String>;
  public final setups:Array<CamSetupResult>;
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

/** A turn of the part about a job axis through the origin. */
private struct CamRotation {
  public final axis:Vector;
  public final radians:Float;
}

/** An axis-aligned box in job millimetres. */
private struct CamBounds {
  public final min:Vector;
  public final max:Vector;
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
  /** The tool's number in the job's tool list. */
  public final number:Int;
}

/** One setup's operations and what every setup shares. */
private struct CamSetupWork {
  public final setup:MachiningJobSetup;
  public final operations:Array<MachiningJobOperation>;
  public final choices:Map<String, CamToolChoice>;
  public final materialId:String;
  public final warnings:Array<String>;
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
 *
 * A setup with another `orientation` or an index angle turns the part, stock and fixtures into its own frame first:
 * by the orientation, then by `index_angle` right-handed about the job axis (A: X, B: Y, C: Z). Its default work zero
 * is the centre of the turned stock's top. Turning setups are planned by `CamTurningPlanner`, with `safe_z` the radial
 * and axial clearance.
 */
class CamJobCompiler {
  static inline final RAPID_METRES_PER_SECOND:Float = 0.05;
  static inline final MM:Float = 0.001;
  static inline final EPSILON:Float = 1e-9;
  static final WORK_OFFSETS:ReadonlyArray<String> = ["G54", "G55", "G56", "G57", "G58", "G59"];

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
    final material = MaterialLibrary.resolve(job.stock.material);
    final materialId = material?.id ?? job.stock.material;
    final choices = Map<String, CamToolChoice>();
    for (index in 0...job.tools.length) {
      final declared = job.tools[index];
      final drilling = job.operations.exists(op -> op.toolId == declared.id && op.kind == "drill");
      choices.set(declared.id, try chooseTool(declared, index + 1, drilling, materialId));
    }

    final declared = job.setups.length > 0 ? job.setups : [MachiningJobSetup(null, 5.0, [])];
    final axes:Array<String> = [];
    for (setup in declared) {
      final axis = setup.indexAxis;
      if (axis != null && !axes.contains(axis)) axes.push(axis);
    }
    final results:Array<CamSetupResult> = [];
    for (index in 0...declared.length) {
      final setup = declared[index];
      final operations = job.operations.filter(op -> op.setup == setup.id || (op.setup == null && index == 0));
      if (operations.length == 0) {
        warnings.push('Setup #${setup.id} has no operations');
        continue;
      }
      final turns = operations.count(op -> MachiningJobDocumentKind.isTurningKind(op.kind));
      final turning = turns > 0 || setup.orientation == "lathe_z";
      if (turning && turns != operations.length) return Err('Setup #${setup.id} mixes milling and turning operations');
      if (turning && setup.indexAxis != null) return Err('Setup #${setup.id}: a turning setup cannot be indexed');
      final work = CamSetupWork(setup, operations, choices, materialId, warnings);
      final result = compileSetup(job, work, part, axes, turning);
      results.push(try result.mapErr(error -> declared.length > 1 ? 'Setup #${setup.id}: $error' : error));
    }
    if (results.length == 0) return Err("The job has no operations");

    final program = results.length == 1 ? results[0].program : merge(results, choices);
    final summaries:Array<CamOpSummary> = [];
    for (result in results) {
      for (summary in result.operations) summaries.push(summary);
    }
    var peakForce = 0.0;
    var peakPower = 0.0;
    for (summary in summaries) {
      peakForce = Math.max(peakForce, summary.peakForceN);
      peakPower = Math.max(peakPower, summary.peakPowerW);
    }
    return Ok(CamCompiledJob(program, results[0].setup, summaries, secondsOf(program), peakForce, peakPower,
      materialId, warnings, results));
  }

  /** One program for all setups, with an operator stop where the part is re-clamped. */
  static function merge(results:Array<CamSetupResult>, choices:Map<String, CamToolChoice>):ToolpathProgram {
    final ops:Array<ToolpathOp> = [];
    for (index in 0...results.length) {
      final result = results[index];
      final last = index == results.length - 1;
      final reclamped = index > 0 && (result.orientation != results[index - 1].orientation
        || result.turning != results[index - 1].turning);
      for (op in result.program.ops) {
        switch op {
          case End(_):
            if (last) ops.push(op);
          case SetSetup(_, provenance):
            if (reclamped) ops.push(ToolpathOp.ProgramStop(provenance));
            ops.push(op);
            final stock = result.setup.stock;
            if (index > 0 && stock != null) {
              // The tool is wherever the last setup left it: state all of X, Y and Z on the way to the start.
              ops.push(ToolpathOp.Move(MoveKind.Link,
                PathGeometry.Line(Vec3(1e-6, 1e-6, stock.safeZ), Vec3(0.0, 0.0, stock.safeZ)), 0.0, 0.0,
                provenance));
            }
          default:
            ops.push(op);
        }
      }
    }
    final library = ToolLibrary();
    for (choice in choices) library.set(choice.tool);
    return ToolpathProgram(ops, library, [for (result in results) result.setup]);
  }

  /** The part's turns into the setup's frame: its orientation, then its rotary index. */
  static function rotationsOf(setup:MachiningJobSetup):Array<CamRotation> {
    final x = Vector(1, 0, 0);
    final y = Vector(0, 1, 0);
    final z = Vector(0, 0, 1);
    final rotations:Array<CamRotation> = switch setup.orientation {
      case "bottom": [CamRotation(x, Math.PI)];
      case "front": [CamRotation(x, -Math.PI / 2)];
      case "back": [CamRotation(x, Math.PI / 2)];
      case "left": [CamRotation(y, Math.PI / 2)];
      case "right": [CamRotation(y, -Math.PI / 2)];
      default: [];
    };
    final angle = setup.indexAngleDeg;
    if (angle != null && angle != 0) {
      final axis = switch setup.indexAxis {
        case "B": y;
        case "C": z;
        default: x;
      };
      rotations.push(CamRotation(axis, CamJob.deg(angle).value));
    }
    return rotations;
  }

  static function turned(point:Vector, rotations:Array<CamRotation>):Vector {
    var result = point;
    for (rotation in rotations) {
      final axis = rotation.axis;
      final cos = Math.cos(rotation.radians);
      final sin = Math.sin(rotation.radians);
      final next = result.scale(cos).add(axis.cross(result).scale(sin)).add(axis.scale(axis.dot(result) * (1 - cos)));
      result = Vector(next.x.roundTo(9), next.y.roundTo(9), next.z.roundTo(9));
    }
    return result;
  }

  static function turnedBounds(min:Vector, max:Vector, rotations:Array<CamRotation>):CamBounds {
    final corners = [for (i in 0...8) turned(Vector((i & 1) == 0 ? min.x : max.x, (i & 2) == 0 ? min.y : max.y,
      (i & 4) == 0 ? min.z : max.z), rotations)];
    var low = corners[0];
    var high = corners[0];
    for (corner in corners) {
      low = Vector(Math.min(low.x, corner.x), Math.min(low.y, corner.y), Math.min(low.z, corner.z));
      high = Vector(Math.max(high.x, corner.x), Math.max(high.y, corner.y), Math.max(high.z, corner.z));
    }
    return CamBounds(low, high);
  }

  static function compileSetup(job:MachiningJobAttachment, work:CamSetupWork, part:Null<CamJobPart>,
      axes:Array<String>, turning:Bool):Result<CamSetupResult, String> {
    final setup = work.setup;
    final rotations = rotationsOf(setup);
    var rotated:Null<Shape> = null;
    defer {
      rotated?.close();
    }
    var placed = part;
    if (part != null && rotations.length > 0) {
      for (rotation in rotations) {
        final operation = (rotated ?? part.shape).rotateOperation(rotation.axis.native(), rotation.radians);
        defer operation.close();
        final next = operation.resultShape();
        rotated?.close();
        rotated = next;
      }
      final shape = rotated;
      if (shape != null) placed = CamJobPart(shape, part.unit, part.mmPerUnit);
    }

    final stock = job.stock;
    final centre = Vector(stock.origin[0], stock.origin[1], stock.origin[2]);
    final half = Vector(stock.x / 2, stock.y / 2, 0);
    final box = turnedBounds(centre.subtract(half), centre.add(half).add(Vector(0, 0, stock.z)), rotations);
    var origin = Vector((box.min.x + box.max.x) / 2, (box.min.y + box.max.y) / 2, box.max.z);
    final authored = setup.origin;
    if (authored != null) {
      origin = turned(Vector(authored[0], authored[1], authored[2]), rotations);
    } else if (turning) {
      // A lathe's work zero is on the spindle axis at the front of the part.
      if (placed == null) return Err("turning needs a part to take its silhouette from");
      final axis = turned(centre, rotations);
      origin = Vector(axis.x, axis.y, placed.shape.bounds().get_max().get_z() * placed.mmPerUnit);
    }
    final fixtures = [for (f in setup.fixtures) fixtureIn(f, rotations, origin)];
    final top = (box.max.z - origin.z) * MM;
    var highest = top;
    for (fixture in fixtures) highest = Math.max(highest, fixture.maxZ);
    final frame = CamJobFrame(origin.x, origin.y, origin.z, ((box.min.x + box.max.x) / 2 - origin.x) * MM,
      ((box.min.y + box.max.y) / 2 - origin.y) * MM, (box.max.x - box.min.x) * MM, (box.max.y - box.min.y) * MM,
      top, (box.min.z - origin.z) * MM, highest + setup.safeZ * MM);
    final id = '${WORK_OFFSETS.findIndex(code -> code == setup.workOffset) + 1}';
    final workOrigin = Vec3(origin.x * MM, origin.y * MM, origin.z * MM);

    if (turning) {
      final diameter = stock.diameter;
      if (diameter == null) return Err("turning needs cylindrical stock (diameter and length)");
      final axis = turned(Vector(0, 0, 1), rotations);
      if (Math.abs(axis.z) < 1 - 1e-6) return Err("turning needs the bar's axis along Z");
      if (placed == null) return Err("turning needs a part to take its silhouette from");
      final bar = CamTurningStock(diameter / 2, frame.top / MM, frame.bottom / MM);
      return compileTurning(work, placed, frame, bar, fixtures, Setup(id, workOrigin));
    }

    final program = Setup(id, workOrigin, SetupStock({
      minX: frame.centreX - frame.sizeX / 2,
      maxX: frame.centreX + frame.sizeX / 2,
      minY: frame.centreY - frame.sizeY / 2,
      maxY: frame.centreY + frame.sizeY / 2,
      top: frame.top,
      bottom: frame.bottom,
      safeZ: frame.safeZ,
      fixtures: fixtures
    }));
    // A setup that names no index, but is not re-clamped, has to undo the other setups' indexing.
    final indexes:Array<{axis:String, degrees:Float}> = [];
    for (axis in axes) {
      if (setup.indexAxis == axis) indexes.push({axis: axis, degrees: setup.indexAngleDeg ?? 0.0});
      else if (setup.orientation == "top") indexes.push({axis: axis, degrees: 0.0});
    }
    return compileMilling(work, placed, frame, program, indexes);
  }

  static function fixtureIn(fixture:MachiningJobFixture, rotations:Array<CamRotation>, origin:Vector):Fixture {
    final box = turnedBounds(Vector(fixture.minX, fixture.minY, fixture.minZ),
      Vector(fixture.maxX, fixture.maxY, fixture.maxZ), rotations);
    return Fixture(fixture.name, (box.min.x - origin.x) * MM, (box.max.x - origin.x) * MM,
      (box.min.y - origin.y) * MM, (box.max.y - origin.y) * MM, (box.min.z - origin.z) * MM,
      (box.max.z - origin.z) * MM);
  }

  static function setupResult(setup:MachiningJobSetup, turning:Bool, program:ToolpathProgram, placed:Setup,
      operations:Array<CamOpSummary>):CamSetupResult
    return CamSetupResult(setup.id, setup.label, setup.workOffset, setup.orientation, setup.indexAxis,
      setup.indexAngleDeg, turning, program, placed, operations, secondsOf(program));

  static function compileMilling(work:CamSetupWork, part:Null<CamJobPart>, frame:CamJobFrame, placed:Setup,
      indexes:Array<{axis:String, degrees:Float}>):Result<CamSetupResult, String> {
    final setup = work.setup;
    final operations = work.operations;
    final choices = work.choices;
    final materialId = work.materialId;
    final warnings = work.warnings;
    final planned:Array<CamPlannedOp> = [];
    final summaries:Array<CamOpSummary> = [];
    for (op in operations) {
      final choice = choices.get(op.toolId);
      if (choice == null) return Err('Operation "${op.id}" references unknown tool #${op.toolId}');
      if (CamToolCatalog.isTurning(choice.cutting.type)) {
        return Err('Operation "${op.id}": ${choice.cutting.type} tool #${op.toolId} is a lathe tool');
      }
      final plan = try planOp(op, try cutOf(op, choice), frame, part, warnings)
        .mapErr(error -> 'Operation "${op.id}": $error');
      // Each operation is emitted alone first, so that a collision names it and its time is its own.
      final alone = newJob(frame, plan.cut.rpm);
      var program:Null<ToolpathProgram> = null;
      try {
        plan.emit(alone);
        program = alone.finish(placed);
        placed.validate(program.ops, program.tools);
      } catch (error:Exception) {
        return Err('Operation "${op.id}": ${error.message}');
      }
      if (program == null) return Err('Operation "${op.id}" produced no toolpath');
      planned.push(plan);
      summaries.push(summarize(plan, program, materialId, warnings));
    }

    final camJob = newJob(frame, planned[0].cut.rpm);
    for (index in indexes) camJob.indexAngle(index.axis, CamJob.deg(index.degrees));
    for (plan in planned) {
      camJob.withSpindleSpeed(plan.cut.rpm);
      plan.emit(camJob);
    }
    return Ok(setupResult(setup, false, camJob.finish(placed), placed, summaries));
  }

  static function compileTurning(work:CamSetupWork, part:CamJobPart, frame:CamJobFrame, bar:CamTurningStock,
      fixtures:Array<Fixture>, placed:Setup):Result<CamSetupResult, String> {
    final setup = work.setup;
    final operations = work.operations;
    final choices = work.choices;
    final materialId = work.materialId;
    final warnings = work.warnings;
    final profile = try CamTurningPlanner.profileOf(part.shape, part.mmPerUnit, frame.originX, frame.originY,
      frame.originZ);
    final clearance = setup.safeZ;
    final safeRadius = bar.radius + clearance;
    final safeZ = Math.max(bar.front, profile.front) + clearance;
    final path = CamTurningPath(safeRadius, safeZ);
    final library = ToolLibrary();
    final summaries:Array<CamOpSummary> = [];
    var turnedOutside:Null<CamTurnedOutside> = null;
    if (profile.grooves().length > 0 && operations.exists(op -> op.kind == "od_finish")
      && !operations.exists(op -> op.kind == "groove")) {
      warnings.push('Setup #${setup.id}: the part has a groove that no groove operation cuts');
    }
    for (index in 0...operations.length) {
      final op = operations[index];
      final choice = choices.get(op.toolId);
      if (choice == null) return Err('Operation "${op.id}" references unknown tool #${op.toolId}');
      final type = choice.cutting.type;
      final suits = switch op.kind {
        case "groove": type == "groove";
        case "bore_turn": type == "bore";
        case "thread_turn": type == "thread";
        default: type == "turn_rough" || type == "turn_finish";
      };
      if (!suits) return Err('Operation "${op.id}": a $type tool cannot do ${op.kind}');
      final bore = profile.inner[0].rFront * 2;
      final workDiameter = op.kind == "bore_turn" && bore > 0 ? bore : bar.radius * 2;
      final recommended = switch CamToolCatalog.recommendTurning(choice.cutting, materialId, workDiameter) {
        case Ok(value): value;
        case Err(_): null;
      };
      final rpm = choice.rpm ?? recommended?.rpm;
      if (rpm == null) return Err('Operation "${op.id}" needs an authored rpm: the stock material has no cutting data');
      var feedPerRevolution = op.feedrate == null ? recommended?.chipLoadMm : op.feedrate / rpm;
      if (op.kind == "thread_turn") {
        if (op.feedrate != null)
          warnings.push('Operation "${op.id}": a thread feeds at its pitch; feedrate is ignored');
        feedPerRevolution = op.pitch;
      }
      if (feedPerRevolution == null) {
        return Err('Operation "${op.id}" needs an authored feedrate: the stock material has no cutting data');
      }
      final unrated = op.kind == "thread_turn" ? 0.25 : 1.0;
      final stepdown = op.stepdown ?? recommended?.stepdownMm ?? unrated;
      final span = try spanOf(part, frame, op).mapErr(error -> 'Operation "${op.id}": $error');
      final plan = try CamTurningPlanner.plan(CamTurningRequest(op, profile, bar, choice.tool, choice.cutting, rpm,
        feedPerRevolution, stepdown, clearance, span, turnedOutside)).mapErr(error -> 'Operation "${op.id}": $error');
      for (warning in plan.warnings) warnings.push('Operation "${op.id}": $warning');
      final provenance = Provenance.cam(index + 1, op.id);
      final alone = CamTurningPath(safeRadius, safeZ);
      alone.begin(choice.number, rpm, provenance);
      plan.emit(alone);
      alone.finish();
      if (!alone.ops.exists(move -> move.match(Move(Cut, _, _, _, _)))) {
        return Err('Operation "${op.id}" produced no toolpath');
      }
      try checkChuck(alone.ops, fixtures).mapErr(error -> 'Operation "${op.id}": $error');
      path.begin(choice.number, rpm, provenance);
      plan.emit(path);
      library.set(choice.tool);
      summaries.push(summarizeTurning(op, plan, rpm, secondsOfOps(alone.ops),
        recommended?.specificCuttingForceNPerMm2, materialId, warnings));
      final turns = plan.turns;
      if (turns != null) {
        final prior = turnedOutside;
        // A pass that reaches as far replaces what was left; a shorter one leaves the rest as it was.
        if (prior == null || turns.back <= prior.back + EPSILON) turnedOutside = turns;
        else turnedOutside = CamTurnedOutside(prior.back, Math.max(prior.left, turns.left));
      }
    }
    path.finish();
    // The zero revolution feed changes nothing on a lathe, and makes a milling post refuse the program.
    final ops = [
      ToolpathOp.SetSetup(placed.id, Provenance.cam(0)),
      ToolpathOp.FeedPerRevolution("spindle", "z", 0.0, Provenance.cam(0))
    ];
    for (op in path.ops) ops.push(op);
    ops.push(ToolpathOp.End(Provenance.cam(operations.length + 1)));
    return Ok(setupResult(setup, true, ToolpathProgram(ops, library, [placed]), placed, summaries));
  }

  /** The axial extent of the face or feature a turning operation selects, work millimetres. */
  static function spanOf(part:CamJobPart, frame:CamJobFrame,
      op:MachiningJobOperation):Result<Null<CamTurningSpan>, String> {
    if (!selects(op)) return Ok(null);
    final indices:Array<Int> = [];
    final name = op.face;
    if (name != null) {
      indices.push(try namedFace(part.shape, name));
    } else {
      final feature = op.feature ?? "";
      for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        if (createdBy(part.shape.elementName(CadKit.ShapeKind.Face, index), feature)) indices.push(index);
      }
    }
    if (indices.length == 0) return Err('feature #${op.feature} has no faces on this body');
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (index in indices) {
      final face = part.shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final box = face.bounds();
      low = Math.min(low, box.get_min().get_z() * part.mmPerUnit - frame.originZ);
      high = Math.max(high, box.get_max().get_z() * part.mmPerUnit - frame.originZ);
    }
    return Ok(CamTurningSpan(low, high));
  }

  /** A clamp turns with the spindle, so no move may enter the cylinder it sweeps. */
  static function checkChuck(ops:Array<ToolpathOp>, fixtures:Array<Fixture>):Result<Void, String> {
    for (fixture in fixtures) {
      // Fixtures are in work coordinates, whose Z axis is the spindle's.
      var reach = 0.0;
      for (x in [fixture.minX, fixture.maxX]) {
        for (y in [fixture.minY, fixture.maxY])
          reach = Math.max(reach, Math.sqrt(x * x + y * y));
      }
      for (op in ops) {
        if (op is Move(_, Line(from, to), _, _, _)) {
          final low = Math.max(fixture.minZ, Math.min(from.z, to.z));
          final high = Math.min(fixture.maxZ, Math.max(from.z, to.z));
          if (high < low) continue;
          var radius = Math.min(from.x, to.x);
          if (Math.abs(to.z - from.z) > 1e-12) {
            radius = Math.min(from.x + (to.x - from.x) * (low - from.z) / (to.z - from.z),
              from.x + (to.x - from.x) * (high - from.z) / (to.z - from.z));
          }
          if (radius < reach - EPSILON) return Err('tool intersects fixture "${fixture.name}"');
        }
      }
    }
    return Ok();
  }

  static function summarizeTurning(op:MachiningJobOperation, plan:CamTurningPlan, rpm:Float, seconds:Float,
      specificForce:Null<Float>, materialId:String, warnings:Array<String>):CamOpSummary {
    var force = 0.0;
    var power = 0.0;
    if (specificForce == null) {
      final warning = 'No cutting data for "$materialId": cutting force and power are not estimated';
      if (!warnings.contains(warning)) warnings.push(warning);
    } else {
      force = specificForce * plan.chipDepthMm * plan.chipFeedMm;
      power = force * Math.PI * plan.diameterMm * rpm / 60000.0;
    }
    return CamOpSummary(op.id, op.label, op.kind, op.toolId, rpm, plan.feedMmPerMin, plan.depthMm, plan.stepdownMm,
      seconds, force, power, []);
  }

  static function newJob(frame:CamJobFrame, rpm:Float):CamJob
    return CamJob(frame.safeZ, rpm, Vec3(0.0, 0.0, frame.safeZ));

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
    return Ok(CamToolChoice(tool, cutting, recommendation, declared.rpm, number));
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

  static function secondsOf(program:ToolpathProgram):Float return secondsOfOps(program.ops);

  static function secondsOfOps(ops:ReadonlyArray<ToolpathOp>):Float {
    var seconds = 0.0;
    for (op in ops) {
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
