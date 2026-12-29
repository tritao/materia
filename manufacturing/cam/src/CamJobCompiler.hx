package materia.cam;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.cam.CamMillingPlanner.CamPlannedOp;
import materia.cam.CamMillingPlanner.CamToolChoice;
import materia.cam.CamSetupFrame.CamJobFrame;
import materia.cam.CamSetupFrame.CamJobPart;
import materia.cam.CamToolCatalog.CamCatalogTool;
import materia.cam.CamTurningPlanner.CamTurnedOutside;
import materia.cam.CamTurningPlanner.CamTurningPath;
import materia.cam.CamTurningPlanner.CamTurningPlan;
import materia.cam.CamTurningPlanner.CamTurningRequest;
import materia.cam.CamTurningPlanner.CamTurningSpan;
import materia.cam.CamTurningPlanner.CamTurningStock;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MachiningJobExtension.MachiningJobDocumentKind;
import materia.jobs.MachiningJobExtension.MachiningJobOperation;
import materia.jobs.MachiningJobExtension.MachiningJobSetup;
import materia.jobs.MachiningJobExtension.MachiningJobTool;
import materia.material.MaterialLibrary;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;
import std.Result;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;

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
  /** Whether `program` is a lathe program, posted by `materia.cnc.CncLatheWriter`. */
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

/** One setup's operations and what every setup shares. */
private struct CamSetupWork {
  public final setup:MachiningJobSetup;
  public final operations:Array<MachiningJobOperation>;
  public final choices:Map<String, CamToolChoice>;
  public final materialId:String;
  public final warnings:Array<String>;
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

  static function compileSetup(job:MachiningJobAttachment, work:CamSetupWork, part:Null<CamJobPart>,
      axes:Array<String>, turning:Bool):Result<CamSetupResult, String> {
    final setup = work.setup;
    final rotations = CamSetupFrame.rotationsOf(setup);
    var rotated:Null<Shape> = null;
    defer {
      rotated?.close();
    }
    var placed = part;
    if (part != null && rotations.length > 0) {
      final shape = CamSetupFrame.turnedShape(part.shape, rotations);
      rotated = shape;
      placed = CamJobPart(shape, part.unit, part.mmPerUnit);
    }

    final stock = job.stock;
    final centre = Vector(stock.origin[0], stock.origin[1], stock.origin[2]);
    final half = Vector(stock.x / 2, stock.y / 2, 0);
    final box = CamSetupFrame.turnedBounds(centre.subtract(half), centre.add(half).add(Vector(0, 0, stock.z)),
      rotations);
    var origin = Vector((box.min.x + box.max.x) / 2, (box.min.y + box.max.y) / 2, box.max.z);
    final authored = setup.origin;
    if (authored != null) {
      origin = CamSetupFrame.turned(Vector(authored[0], authored[1], authored[2]), rotations);
    } else if (turning) {
      // A lathe's work zero is on the spindle axis at the front of the part.
      if (placed == null) return Err("turning needs a part to take its silhouette from");
      final axis = CamSetupFrame.turned(centre, rotations);
      origin = Vector(axis.x, axis.y, placed.shape.bounds().get_max().get_z() * placed.mmPerUnit);
    }
    final fixtures = [for (f in setup.fixtures) CamSetupFrame.fixtureIn(f, rotations, origin)];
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
      final axis = CamSetupFrame.turned(Vector(0, 0, 1), rotations);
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
      final cut = try CamMillingPlanner.cutOf(op, choice);
      final attempt = MachiningJobDocumentKind.isSurfacingKind(op.kind)
        ? Cam3dPlanner.planOp(op, cut, frame, part, placed.stock?.fixtures ?? [])
        : CamMillingPlanner.planOp(op, cut, frame, part, warnings);
      final plan = try attempt.mapErr(error -> 'Operation "${op.id}": $error');
      // Each operation is emitted alone first, so that a collision names it and its time is its own.
      final alone = CamMillingPlanner.newJob(frame, plan.cut.rpm);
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
      summaries.push(CamMillingPlanner.summarize(plan, secondsOf(program), materialId, warnings));
    }

    final camJob = CamMillingPlanner.newJob(frame, planned[0].cut.rpm);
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
      try CamSetupFrame.checkChuck(alone.ops, fixtures).mapErr(error -> 'Operation "${op.id}": $error');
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
    if (!CamMillingPlanner.selects(op)) return Ok(null);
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
    final flute = fluteLength == null ? null : fluteLength * MM;
    final profile = CamToolCatalog.isTurning(type) ? null : CamMillingPlanner.cutterProfile(type, diameter * MM, flute);
    final tool = Tool(number, 0.0, diameter * MM, profile, flute, null, {flutes: flutes});
    return Ok(CamToolChoice(tool, cutting, recommendation, declared.rpm, number));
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
}
