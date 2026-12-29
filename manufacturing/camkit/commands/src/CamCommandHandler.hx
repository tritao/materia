package camkit.commands;

import cadkit.parametric.PartHxonExtension;
import camkit.CamJobCompiler;
import camkit.CamJobCompiler.CamCompiledJob;
import camkit.CamNestBlank;
import camkit.CamNestDxf;
import camkit.CamSheetNester;
import camkit.CamToolCatalog;
import camkit.commands.CamCommandService;
import cnckit.CncController;
import cnckit.CncGrblWriter;
import cnckit.CncLatheWriter;
import cnckit.CncWriter;
import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPolygon;
import materia.sheet.SheetPolygon.SheetPoint;
import materia.sheet.SheetPolygon.SheetShape;
import materia.sheet.SheetStockSpec;
import materialkit.MaterialLibrary;
import std.bytes.Bytes;
import std.fs.Files;
import toolpathkit.path.ToolpathOp;

/** A compiled job with its posted G-code. */
private struct CamPostedJob {
  public final label:String;
  public final job:CamCompiledJob;
  public final gcode:String;
  public final lineCount:Int;
}

/** The blanks of one material and thickness, which share stock sheets. */
private struct CamStockGroup {
  public final materialId:String;
  public final thickness:Float;
  public final requirements:Array<SheetPartRequirement>;
}

/** Carries out the CAM commands. It holds no document: every call reads what it names and closes it. */
class CamCommandHandler implements CamCommandService {
  final partExtensions:Array<PartHxonExtension>;

  public function new(?partExtensions:Array<PartHxonExtension>) {
    this.partExtensions = partExtensions ?? [];
  }

  public function listTools(request:CamListToolsRequest):Result<CamToolList, CommandError> {
    var materialId:Null<String> = null;
    final wanted = request.material;
    if (wanted != null) {
      final material = MaterialLibrary.resolve(wanted);
      if (material == null) return Err(CommandError("unknown_material", 'Unknown material "$wanted"'));
      materialId = material.id;
    }
    final tools:Array<CamToolInfo> = [];
    for (tool in CamToolCatalog.all()) {
      if (request.kind != null && tool.type != request.kind) continue;
      var recommended:Null<CamToolCut> = null;
      if (materialId != null) {
        recommended = switch CamToolCatalog.recommendCut(tool, materialId) {
          case Ok(cut): CamToolCut(cut.rpm, cut.feedMmPerMin, cut.plungeFeedMmPerMin, cut.stepdownMm);
          case Err(_): null;
        };
      }
      tools.push(CamToolInfo(tool.id, tool.name, tool.type, tool.diameter, tool.flutes, tool.fluteLength, recommended));
    }
    return Ok(CamToolList(tools, materialId));
  }

  public function compileJob(request:CamCompileRequest):Result<CamCompileResult, CommandError> {
    final posted = try post(request);
    final job = posted.job;
    var moves = 0;
    for (op in job.program.ops) {
      switch op {
        case Move(_, _, _, _, _), MachineMove(_, _, _, _, _):
          moves++;
        case _:
      }
    }
    return Ok(CamCompileResult(true, posted.label, job.materialId, job.totalCycleTimeSeconds, job.peakForceN,
      job.peakPowerW, operationResults(job), job.warnings, moves, posted.lineCount,
      request.includeGcode ? posted.gcode : null));
  }

  public function verifyJob(request:CamVerifyRequest):Result<CamVerifyResult, CommandError> {
    final source = try resolve(request.path, request.source);
    final path = request.path;
    final job = try attachment(path == null ? null : HxonInput.absolutePath(path), source);
    final found = try CamJobVerifier.verify(job, {partSourceOverride: request.partSource, extensions: partExtensions},
      request.dialect, request.resolutionMm, request.toleranceMm)
      .mapErr(reason -> CommandError("verify_failed", reason));
    final compiled = found.plan.compiled;
    return Ok(CamVerifyResult(found.passed(), compiled.materialId, found.removedVolumeMm3, found.leftoverVolumeMm3,
      found.gougeVolumeMm3, found.gougingLines, found.contactCount,
      [for (c in found.contacts) CamContactResult(c.kind, c.line, c.toolId, c.volumeMm3)],
      compiled.totalCycleTimeSeconds, compiled.peakForceN, compiled.peakPowerW, found.plan.moves.length,
      operationResults(compiled), found.warnings));
  }

  public function exportGcode(request:CamExportRequest):Result<CamExportResult, CommandError> {
    final posted = try post(CamCompileRequest(request.path, request.source, request.partSource, request.dialect));
    try write(request.outputPath, posted.gcode, request.overwrite);
    return Ok(CamExportResult(true, request.outputPath, posted.lineCount, posted.job.totalCycleTimeSeconds,
      posted.job.peakForceN, posted.job.warnings));
  }

  public function nestSheet(request:CamNestRequest):Result<CamNestSummary, CommandError> {
    final dxfPath = request.outputDxfPath;
    if (dxfPath != null && !request.overwrite && Files.metadata(dxfPath).isOk()) return Err(fileExists(dxfPath));
    if (request.parts.length == 0) return Err(CommandError("invalid_input", "Give at least one part"));
    final total = request.parts.fold(0, (sum, part) -> sum + part.quantity);
    if (total > 1000) return Err(CommandError("invalid_input", "Nesting is limited to 1000 blanks"));
    final margin = request.marginMm;
    final width = request.sheetWidthMm;
    final height = request.sheetHeightMm;
    final groups:Array<CamStockGroup> = [];
    final indices = Map<String, Int>();
    final warnings:Array<String> = [];
    var unplaced = 0;
    final outlines = Map<String, SheetShape>();
    var smallest = Math.POSITIVE_INFINITY;
    for (index in 0...request.parts.length) {
      final part = request.parts[index];
      final source = try resolve(part.path, part.source);
      final id = 'part-$index';
      final blank = try CamNestBlank.of(source,
        {id: id, quantity: part.quantity, body: part.body, extensions: partExtensions})
        .mapErr(reason -> CommandError("invalid_part", 'Part $index: $reason'));
      for (warning in blank.warnings) warnings.push('Part $index: $warning');
      final requirement = blank.requirement;
      final w = requirement.blankWidth;
      final h = requirement.blankHeight;
      final usableWidth = width - 2 * margin + SheetPolygon.EPS;
      final usableHeight = height - 2 * margin + SheetPolygon.EPS;
      final upright = w <= usableWidth && h <= usableHeight;
      final turned = requirement.directionConstraint == "free" && h <= usableWidth && w <= usableHeight;
      if (!upright && !turned) {
        unplaced += part.quantity;
        warnings.push('Part $index: its ${w} x ${h} mm blank does not fit the sheet');
        continue;
      }
      indices.set(id, index);
      smallest = Math.min(smallest, Math.min(w, h));
      var group = groups.find(item -> item.materialId == requirement.materialId
        && Math.abs(item.thickness - requirement.thickness) < 1e-3);
      if (group == null) {
        group = CamStockGroup(requirement.materialId, requirement.thickness, []);
        groups.push(group);
      }
      // One stock specification states one thickness.
      group.requirements.push(CamNestBlank.withRequirement(requirement, thickness: group.thickness));
    }

    // A hole no blank can fit in only slows the search down: nest without it, and put it back afterwards.
    for (group in groups) {
      for (reqIndex in 0...group.requirements.length) {
        final requirement = group.requirements[reqIndex];
        final shape = requirement.shape;
        if (shape == null) continue;
        outlines.set(requirement.id, shape);
        group.requirements[reqIndex] = CamNestBlank.withRequirement(requirement,
          shape: [for (index in 0...shape.length) if (index == 0 || holds(shape[index], smallest)) shape[index]]);
      }
    }

    final sheets:Array<CamNestedSheet> = [];
    final layouts:Array<CamNestSheet> = [];
    final placements:Array<CamPlacement> = [];
    var partArea = 0.0;
    for (groupIndex in 0...groups.length) {
      final group = groups[groupIndex];
      final stock:SheetStockSpec = {
        id: 'stock-$groupIndex',
        revision: 1,
        materialId: group.materialId,
        lengthUnit: "mm",
        width: width,
        height: height,
        thickness: group.thickness
      };
      // Enough sheets for one blank each; the nester takes at most 100 per entry.
      var spare = group.requirements.fold(0, (sum, requirement) -> sum + requirement.quantity);
      final available:Array<CamNestStock> = [];
      while (spare > 0) {
        available.push(CamNestStock(stock:, quantity: spare.min(100)));
        spare -= 100;
      }
      final result = try {
        CamSheetNester.nest(group.requirements, available,
          {toolDiameter: request.kerfMm, gap: 0, edgeMargin: margin, batchId: 'nest-$groupIndex'});
      } catch (error:Exception) {
        return Err(CommandError("nest_failed", error.message));
      }
      for (plan in result.plans) {
        final sheetIndex = sheets.length;
        sheets.push(CamNestedSheet(sheetIndex, group.materialId, group.thickness));
        final parts:Array<SheetShape> = [];
        for (placed in plan.freePlacements ?? []) {
          final partIndex = indices.get(placed.requirementId);
          final outline = outlines.get(placed.requirementId);
          if (partIndex == null || outline == null)
            return Err(CommandError("nest_failed", 'Unknown blank ${placed.requirementId}'));
          final loops = SheetPolygon.transform(outline, placed.angle, placed.x, placed.y);
          final box = SheetPolygon.bounds(loops);
          placements.push(CamPlacement(partIndex, sheetIndex, box.minX, box.minY, placed.angle));
          partArea += SheetPolygon.materialArea(loops);
          parts.push(loops);
        }
        layouts.push(CamNestSheet(width, height, parts));
      }
    }
    if (dxfPath != null) {
      if (layouts.length == 0)
        return Err(CommandError("nest_failed", "No blank fits the sheet, so there is no layout"));
      try write(dxfPath, CamNestDxf.write(layouts), request.overwrite);
    }
    final used = sheets.length * width * height;
    return Ok(CamNestSummary(true, sheets.length, used > 0 ? 100.0 * partArea / used : 0.0, sheets, placements,
      unplaced, warnings, dxfPath));
  }

  static function operationResults(job:CamCompiledJob):Array<CamOperationResult>
    return [for (op in job.operations) CamOperationResult(op.id, op.label, op.kind, op.toolId, op.rpm,
      op.feedMmPerMin, op.depthMm, op.stepdownMm, op.cycleTimeSeconds, op.peakForceN, op.peakPowerW,
      op.holes.length)];

  static function holds(hole:Array<SheetPoint>, size:Float):Bool {
    final box = SheetPolygon.bounds([hole]);
    return Math.min(box.maxX - box.minX, box.maxY - box.minY) >= size;
  }

  function post(request:CamCompileRequest):Result<CamPostedJob, CommandError> {
    final source = try resolve(request.path, request.source);
    final path = request.path;
    final job = try attachment(path == null ? null : HxonInput.absolutePath(path), source);
    final compiled = try CamJobCompiler.compile(job,
      {partSourceOverride: request.partSource, extensions: partExtensions})
      .mapErr(reason -> CommandError("compile_failed", reason));
    final isTurning = compiled.setups.exists(setup -> setup.turning);
    final gcode = try {
      if (isTurning || request.dialect == "lathe") {
        CncLatheWriter.write(compiled.program);
      } else if (request.dialect == "grbl") {
        CncGrblWriter.write(compiled.program, CncController());
      } else {
        CncWriter.write(compiled.program, CncController());
      }
    } catch (error:Exception) {
      return Err(CommandError("post_failed", error.message));
    }
    return Ok(CamPostedJob(job.label, compiled, gcode, gcode.split("\n").count(line -> line != "")));
  }

  static function attachment(path:Null<String>, source:String):Result<MachiningJobAttachment, CommandError>
    return CamJobVerifier.parseJob(path, source).mapErr(reason -> CommandError("invalid_job", reason));

  static function resolve(path:Null<String>, source:Null<String>):Result<String, CommandError>
    return HxonInput.resolveText(path, source).mapErr(error -> switch error {
      case MissingInput, AmbiguousInput: CommandError("invalid_input", HxonInput.describeError(error));
      case ReadFailed(_, _): CommandError("read_failed", HxonInput.describeError(error));
    });

  static function write(path:String, text:String, overwrite:Bool):Result<Void, CommandError> {
    final bytes = Bytes.ofString(text);
    return (overwrite ? Files.writeAtomic(path, bytes) : Files.create(path, bytes)).mapErr(error -> switch error {
      case AlreadyExists: fileExists(path);
      case _: CommandError("export_failed", 'Cannot write $path: $error');
    });
  }

  static function fileExists(path:String):CommandError
    return CommandError("file_exists", 'There is already a file at "$path"', "Set overwrite to replace it");
}
