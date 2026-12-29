package materia.cam.commands;

import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cam.CamJobCompiler;
import materia.cam.CamJobCompiler.CamCompiledJob;
import materia.cam.CamJobCompiler.CamJobCompileOptions;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDialect;
import materia.cnc.CncGrblWriter;
import materia.cnc.CncWriter;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import std.fs.Files;
import std.fs.Path;
import materia.stock.CutMove;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockLattice;
import materia.stock.cad.CadStock;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;

/**
 * A compiled job, posted to G-code, read back and turned into stock moves, so that every move leads to a real G-code
 * line. Positions are metres in the job's work coordinates less `frame`. It holds no CAD handles.
 */
struct CamCutPlan {
  public final job:MachiningJobAttachment;
  public final compiled:CamCompiledJob;
  public final gcode:Array<String>;
  public final moves:Array<CutMove>;
  /** The job operation, counted from one, of each op of the read-back program, by `CutMove.opIndex`; 0 for none. */
  public final operationNumbers:Array<Int>;
  /** The stock block's corners. */
  public final low:Vec3;
  public final high:Vec3;
  public final frame:Vec3;
}

/** A move that touched stock with something other than a feeding cutter. */
struct CamCutContact {
  public final kind:String;
  public final line:Int;
  public final toolId:String;
  public final volumeMm3:Float;
}

/** What cutting a job's program from its stock showed. Volumes are cubic millimetres. */
struct CamVerification {
  public final plan:CamCutPlan;
  public final removedVolumeMm3:Float;
  public final leftoverVolumeMm3:Float;
  public final gougeVolumeMm3:Float;
  public final gougingLines:Array<Int>;
  public final contactCount:Int;
  public final contacts:Array<CamCutContact>;
  public final warnings:Array<String>;

  /** No move touched stock it should not, and none cut into the part beyond the tolerance. */
  public function passed():Bool return contactCount == 0 && gougingLines.length == 0;
}

/** Cuts a `.job.hxon` program from its declared stock and compares what is left with its `.part.hxon`. */
class CamJobVerifier {
  /** The most rays a stock may have: a comparison reads each of them. */
  static inline final MAX_RAYS = 2000000.0;
  static inline final LISTED_CONTACTS = 100;
  /** Cubic metres of contact that are only a move ending at a surface. */
  static inline final CONTACT_VOLUME = 1e-12;

  /** The job in `source`; `path` is the file it came from, which its `part` is relative to. */
  public static function parseJob(path:Null<String>, source:String):Result<MachiningJobAttachment, String> {
    try {
      final payload = try MachiningJobExtension.documentKind().buildAttachmentPayload(path, source, null);
      final job = payload as? MachiningJobAttachment;
      return job == null ? Err("The document is not a machining job") : Ok(job);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  /**
   * Compiles `job`, posts it for `dialect` and reads the program back as stock moves. With `centred`, positions are
   * relative to the centre of the stock block rather than to work zero.
   */
  public static function plan(job:MachiningJobAttachment, ?options:CamJobCompileOptions, ?dialect:String,
      centred:Bool = false):Result<CamCutPlan, String> {
    final compiled = try CamJobCompiler.compile(job, options);
    final stock = compiled.setup.stock;
    if (stock == null) return Err("The job has no stock");
    final low = Vec3(stock.minX, stock.minY, stock.bottom);
    final high = Vec3(stock.maxX, stock.maxY, stock.top);
    final frame = centred
      ? Vec3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2) : Vec3(0, 0, 0);
    try {
      final controller = CncController(CncDialect.LinuxCnc, compiled.program.tools);
      // GRBL's tool change is a pause that names no tool, so the moves always come from the LinuxCNC post.
      final text = CncWriter.write(compiled.program, controller);
      final read = CncCompiler.compileDetailed(text, controller, Vec3(0, 0, stock.safeZ));
      if (read.diagnostics.length > 0) return Err('The posted program does not read back: ${read.diagnostics[0]}');
      final numbers = try operationNumbers(job, compiled.program, read.program);
      final moves = CutMoves.fromProgram(read.program, frame);
      var lines = text.split("\n");
      var placed = moves;
      if (dialect == "grbl") {
        final grbl = CncGrblWriter.write(compiled.program, controller).split("\n");
        placed = try relined(moves, lines, grbl);
        lines = grbl;
      }
      return Ok(CamCutPlan(job, compiled, lines, placed, numbers, low, high, frame));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  /** The ray lattice of the plan's stock block, `spacing` metres apart. */
  public static function lattice(plan:CamCutPlan, spacing:Float):Result<StockLattice, String> {
    if (!Math.isFinite(spacing) || spacing <= 0) return Err("The resolution must be positive");
    final low = plan.low.sub(plan.frame);
    final high = plan.high.sub(plan.frame);
    final x = high.x - low.x;
    final y = high.y - low.y;
    final z = high.z - low.z;
    if ((x * y + y * z + z * x) / (spacing * spacing) > MAX_RAYS)
      return Err('A resolution of ${spacing * 1000} mm is too fine for a stock this large');
    return Ok(StockLattice.covering(low.x, low.y, low.z, high.x, high.y, high.z, spacing));
  }

  /** The job's part as stock on `lattice`, in the plan's frame, which the caller disposes of; null without a part. */
  public static function targetStock(plan:CamCutPlan, lattice:StockLattice,
      ?options:CamJobCompileOptions):Result<Null<Stock>, String> {
    final job = plan.job;
    final reference = job.part;
    if (reference == null) return Ok(null);
    try {
      final refParts = reference.split("#");
      final file = refParts[0];
      final source = options?.partSourceOverride ?? try readPart(job, file, options?.baseDir);
      final document = try DocumentHxon.parse(source, extensions: options?.extensions, assetStore: options?.assetStore)
        .mapErr(error -> 'Part "$file": $error');
      defer document.close();
      var shape:Null<Shape> = null;
      if (refParts.length > 1) {
        final bodyName = refParts.slice(1).join("#");
        final body = document.bodies.find(item -> item.name == bodyName);
        if (body != null) shape = body.output.currentShape();
      } else {
        shape = document.result();
      }
      if (shape == null) return Err('Part "$reference" has no solid');
      final metres = LengthUnit.metresPerUnit(document.part.length_unit);
      // Work zero plus the plan's frame, in job coordinates, moved to the origin in the part's units.
      final zero = plan.compiled.setup.workOrigin.add(plan.frame);
      final moved = shape.translate(Vector(-zero.x / metres, -zero.y / metres, -zero.z / metres).native());
      defer moved.close();
      final scaled = moved.scale(metres);
      defer scaled.close();
      return Ok(CadStock.fromMesh(lattice, scaled.tessellate(lattice.spacing * 0.25, 0.1)));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  public static function verify(job:MachiningJobAttachment, ?options:CamJobCompileOptions, ?dialect:String,
      resolutionMm:Float = 0.5, toleranceMm:Float = 0.05):Result<CamVerification, String> {
    if (!Math.isFinite(toleranceMm) || toleranceMm < 0) return Err("The tolerance must not be negative");
    final plan = try plan(job, options, dialect);
    final cells = try lattice(plan, resolutionMm * 0.001);
    try {
      final stock = Stock.box(cells, plan.low.x, plan.low.y, plan.low.z, plan.high.x, plan.high.y, plan.high.z);
      defer stock.dispose();
      final target = try targetStock(plan, cells, options);
      defer target?.dispose();
      final report = stock.cut(plan.moves);
      final contacts:Array<CamCutContact> = [];
      var contactCount = 0;
      for (outcome in report.moves) {
        final move = outcome.move;
        final declared = move.toolId >= 1 && move.toolId <= job.tools.length ? job.tools[move.toolId - 1].id : null;
        for (found in [
          {kind: "rapid", volume: move.rapid ? outcome.removed : 0.0},
          {kind: "shank", volume: outcome.shankContact},
          {kind: "holder", volume: outcome.holderContact}
        ]) {
          if (found.volume <= CONTACT_VOLUME) continue;
          contactCount++;
          if (contacts.length < LISTED_CONTACTS) {
            contacts.push(CamCutContact(found.kind, move.provenance.line, declared ?? '${move.toolId}',
              found.volume * 1e9));
          }
        }
      }
      var leftover = 0.0;
      var gouge = 0.0;
      final lines:Array<Int> = [];
      final warnings = plan.compiled.warnings.copy();
      if (target == null) {
        warnings.push("The job names no part, so gouges and leftover material are not checked");
      } else {
        for (seen in stock.compareAll(target)) {
          leftover = Math.max(leftover, seen.leftoverVolume());
          gouge = Math.max(gouge, seen.gougeVolume());
          for (source in seen.gougingMoves(toleranceMm * 0.001)) {
            final line = stock.history[source].provenance.line;
            if (!lines.contains(line)) lines.push(line);
          }
        }
        lines.sort((a, b) -> std.Comparison.compare(a, b));
      }
      return Ok(CamVerification(plan, report.removedVolume() * 1e9, leftover * 1e9, gouge * 1e9, lines, contactCount,
        contacts, warnings));
    } catch (error:Exception) {
      return Err(error.message);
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

  /**
   * The read-back program's moves follow the CAM moves one for one, and each CAM move names its job operation; the
   * result numbers the operations by the read-back program's op index.
   */
  static function operationNumbers(job:MachiningJobAttachment, authored:ToolpathProgram,
      read:ToolpathProgram):Result<Array<Int>, String> {
    final features:Array<Null<String>> = [];
    for (op in authored.ops) {
      if (op is Move(_, _, _, _, provenance)) features.push(provenance.featureRef);
    }
    final numbers:Array<Int> = [];
    var next = 0;
    for (op in read.ops) {
      var number = 0;
      if (op is Move(_, _, _, _, _)) {
        if (next < features.length) {
          final feature = features[next];
          number = job.operations.findIndex(item -> item.id == feature) + 1;
        }
        next++;
      }
      numbers.push(number);
    }
    return next == features.length ? Ok(numbers)
      : Err('The posted program has $next moves where CAM made ${features.length}');
  }

  /** The moves with the lines of the GRBL program, whose motion lines are the LinuxCNC program's in order. */
  static function relined(moves:Array<CutMove>, from:Array<String>,
      to:Array<String>):Result<Array<CutMove>, String> {
    function motions(lines:Array<String>):Array<Int> return [
      for (index in 0...lines.length)
        if (lines[index].startsWith("G0 ") || lines[index].startsWith("F") || lines[index].startsWith("G53 "))
        index + 1
    ];
    final before = motions(from);
    final after = motions(to);
    if (before.length != after.length) return Err("The GRBL program does not match the simulated moves");
    final lines = Map<Int, Int>();
    for (index in 0...before.length) lines.set(before[index], after[index]);
    final result:Array<CutMove> = [];
    for (move in moves) {
      final old = move.provenance;
      final line = lines.get(old.line);
      if (line == null) return Err('The GRBL program has no line for line ${old.line}');
      result.push(CutMove(move.tool, move.motion, move.kind, move.opIndex,
        materia.toolpath.path.Provenance(line, old.column, old.length, old.kind, old.operationIndex, old.operationId,
        old.featureRef)));
    }
    return Ok(result);
  }
}
