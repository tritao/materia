import CliDocumentHandler.CliJson;
import haxeon.mcp.CommandError;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.sheetmetal.commands.SheetCommandService.ExportSheetFlatRequest;
import materia.cam.commands.CamCommandService.CamCompileRequest;
import materia.component.commands.BlueprintAssemblyExport;
import materia.component.extensions.ExtensionCapability;
import materia.jobs.CamPostProcessor;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MachiningJobExtension.MachiningJobDocumentKind;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ProjectModel;
import materia.project.authoring.ProjectReader;
import std.fs.Files;
import std.fs.Path;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Parameters for MCP `project.export_cam`. */
@:wire struct ExportCamRequest {
  /** Path to `materia.project.hxon`, a standalone `.job.hxon`, or a sheet-metal `.part.hxon`. */
  @:minLength(1) public final path:String;
  /** Optional declarative variant ID when `path` is a `.project.hxon` manifest. */
  @:minLength(1) public final variant:Null<String> = null;
  /**
   * Target dialect (`auto`, `gcode`, `grbl`, `linuxcnc`, `klipper`, `marlin`, `xyuv`, `urscript`, `bend-csv`, `flat-dxf`,
   * or `lathe` for a machining job that names its part).
   */
  @:minLength(1) public final format:Null<String> = null;
  /** Optional output file path to write the generated CAM/robot program. */
  @:minLength(1) public final output_path:Null<String> = null;
}

/** Structured result returned by MCP `project.export_cam`. */
@:wire struct ExportCamResult {
  public final kind:String;
  public final format:String;
  public final extension:String;
  public final output_path:Null<String>;
  public final line_count:Int;
  public final estimated_cycle_time_s:Float;
  public final preview_head:String;
  public final valid:Bool;
}

/** Project-level shop-floor CAM, robot post-processor, and sheet-metal flat-DXF export RPC. */
interface ProjectCamCommandService {
  /**
   * Validate and export shop-floor CAM / robot code (`grbl`, `linuxcnc`, `klipper`, `marlin`,
   * `xyuv`, `urscript`, `bend-csv`, or `flat-dxf`) from a `.project.hxon`, standalone `.job.hxon`,
   * or sheet-metal `.part.hxon`. Refuses export when envelope or safety validation fails.
   */
  @:name("project.export_cam")
  public function exportCam(request:ExportCamRequest):Result<ExportCamResult, CommandError>;
}

function projectCamCommands(handler:ProjectCamCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ProjectCamCommandService>(handler);

/** Handler backing `project.export_cam` RPC calls and shared CLI CAM export execution. */
class ProjectCamCommandHandler implements ProjectCamCommandService {
  public function new(final session:McpSession) {}

  public function exportCam(request:ExportCamRequest):Result<ExportCamResult, CommandError> {
    final lower = request.path.toLowerCase();
    final normFmt = (request.format ?? "auto").trim().toLowerCase();

    if (lower.endsWith(".part.hxon")) {
      return exportSheetFlat(request, normFmt);
    }
    if (lower.endsWith(".project.hxon")) {
      return exportFromProject(request.path, request.variant, normFmt, request.output_path, null);
    }
    return exportFromStandaloneJob(request.path, normFmt, request.output_path);
  }

  public function exportFromProject(projectPath:String, variant:Null<String>, format:String,
      outputPath:Null<String>,
      params:Null<Array<materia.component.commands.BlueprintCommandService.BlueprintParamOverride>>):Result<ExportCamResult, CommandError> {
    try checkFormat(format);
    final source = try Files.readText(projectPath)
      .mapErr(e -> CommandError("io_error", 'Cannot read "$projectPath": ${e.describe()}'));
    final model = try ProjectReader.parse(projectPath, source)
      .mapErr(e -> CommandError("parse_error", e));
    return switch model.content {
      case Generator(_):
        Err(CommandError("unsupported_project",
          'Project "$projectPath" is a generator project without declarative .job.hxon attachments'));
      case Documents(_, _):
        final resolved = try model.resolveRootPath(projectPath, variant)
          .mapErr(e -> CommandError("invalid_variant", e));
        final rootPath = resolved.rootPath;
        final rootHandler = ProjectCliHandler.resolveProjectDocumentHandler(resolved.root, rootPath, session);
        var evaluatedRoot:Null<EvaluatedAssembly> = null;
        if (rootHandler != null && rootHandler.id() == "blueprint-assembly") {
          evaluatedRoot = try session.blueprint.evaluateAssembly(rootPath, params)
            .mapErr(e -> CommandError("validation_failed",
            'Root assembly "${resolved.root.source}" evaluation failed: ${e.message}'));
        }

        var selectedPayload:Null<ExtensionCapability> = null;
        for (att in resolved.attachments) {
          final attPath = ProjectModel.resolveDocumentPath(projectPath, att.source);
          final attHandler = ProjectCliHandler.resolveProjectDocumentHandler(att, attPath, session);
          final contrib = attHandler?.contribution();
          if (contrib == null) continue;
          final attText = try Files.readText(attPath)
            .mapErr(e -> CommandError("io_error", 'Cannot read "$attPath": ${e.describe()}'));
          final checkRes = evaluatedRoot != null
            ? try contrib.validateAttachment(attPath, attText, evaluatedRoot)
            .mapErr(e -> CommandError("validation_failed", e))
            : try contrib.check(attPath, attText)
            .mapErr(e -> CommandError("validation_failed", e));
          if (!checkRes.valid) {
            final detail = checkRes.errors.length > 0 ? checkRes.errors.join("; ") : "Job envelope validation failed";
            return Err(CommandError("validation_failed",
              'Refusing CAM export for attachment #${att.id} (${att.source}): $detail'));
          }
          final payload = try contrib.buildAttachmentPayload(attPath, attText, evaluatedRoot)
            .mapErr(e -> CommandError("validation_failed",
            'Refusing CAM export for attachment #${att.id} (${att.source}): $e'));
          if (selectedPayload == null && payload != null && CamPostProcessor.defaultFormat(payload) != null) {
            selectedPayload = payload;
          }
        }

        if (selectedPayload == null) {
          return Err(CommandError("no_job_attachment",
            'No declarative CAM/robot job attachment found for "${projectPath}"'
            + (variant != null ? ' (variant "$variant")' : "")));
        }

        return finishCamExport(selectedPayload, format, outputPath);
    };
  }

  function exportFromStandaloneJob(jobPath:String, format:String,
      outputPath:Null<String>):Result<ExportCamResult, CommandError> {
    try checkFormat(format);
    final handler = MateriaCli.findHandler(jobPath, session.catalog);
    final contrib = handler?.contribution();
    if (contrib == null) {
      return Err(CommandError("unsupported_document",
        'No registered declarative job kind matches "$jobPath"'));
    }
    final source = try Files.readText(jobPath)
      .mapErr(e -> CommandError("io_error", 'Cannot read "$jobPath": ${e.describe()}'));
    final checked = try contrib.check(jobPath, source)
      .mapErr(e -> CommandError("validation_failed", e));
    if (!checked.valid) {
      final detail = checked.errors.length > 0 ? checked.errors.join("; ") : "Job validation failed";
      return Err(CommandError("validation_failed", 'Refusing CAM export for "$jobPath": $detail'));
    }
    final payload = try contrib.buildAttachmentPayload(jobPath, source, null)
      .mapErr(e -> CommandError("validation_failed", 'Refusing CAM export for "$jobPath": $e'));
    if (payload == null || CamPostProcessor.defaultFormat(payload) == null) {
      return Err(CommandError("unsupported_document",
        'Document kind "${contrib.kind()}" does not support CAM post-processor export'));
    }
    return finishCamExport(payload, format, outputPath);
  }

  static function checkFormat(format:String):Result<Void, CommandError> {
    if (format == "lathe" || CamPostProcessor.isSupportedCamFormat(format)) return Ok();
    return Err(CommandError("invalid_format",
      'Unsupported CAM format "$format" (expected auto, gcode, grbl, linuxcnc, lathe, klipper, marlin, xyuv, urscript, or bend-csv)'));
  }

  static function isMillingFormat(format:String):Bool return switch format {
    case "auto" | "gcode" | "linuxcnc" | "grbl" | "lathe": true;
    default: false;
  };

  /**
   * A machining job that names its part is compiled against it by CamKit, which reads the part's faces and
   * catalogue tools; every other job states its own cuts and goes through `CamPostProcessor`.
   */
  function finishCamExport(payload:ExtensionCapability, format:String,
      outputPath:Null<String>):Result<ExportCamResult, CommandError> {
    final writtenPath = outputPath != null && outputPath.trim() != "" ? outputPath.trim() : null;
    if (payload is MachiningJobAttachment) {
      final job:MachiningJobAttachment = payload;
      final jobPath = job.path;
      if (job.part != null && jobPath != null && isMillingFormat(format))
        return exportCompiledJob(job, jobPath, format, writtenPath);
    }
    final posted = try CamPostProcessor.post(payload, format)
      .mapErr(e -> CommandError("post_failed", e));
    return written(posted.kind, posted.format, posted.extension, writtenPath, posted.lineCount,
      posted.estimatedCycleTimeSec, posted.programText);
  }

  function exportCompiledJob(job:MachiningJobAttachment, jobPath:String, format:String,
      outputPath:Null<String>):Result<ExportCamResult, CommandError> {
    final dialect = switch format {
      case "auto": "grbl";
      case "gcode": "linuxcnc";
      default: format;
    };
    final compiled = try session.cam.compileJob(CamCompileRequest(jobPath, null, null, dialect, true));
    final program = compiled.gcode;
    if (program == null) return Err(CommandError("post_failed", 'No G-code was posted for "$jobPath"'));
    // CamKit writes turning jobs for the lathe whatever dialect is asked for.
    final turning = dialect == "lathe" || job.operations.exists(op -> MachiningJobDocumentKind.isTurningKind(op.kind));
    final posted = turning ? "lathe" : dialect;
    return written(MachiningJobExtension.DOCUMENT_KIND, posted,
      CamPostProcessor.extensionForFormat(turning ? "linuxcnc" : dialect), outputPath, compiled.gcodeLineCount,
      compiled.totalCycleTimeSeconds, program);
  }

  static function written(kind:String, format:String, extension:String, outputPath:Null<String>, lineCount:Int,
      cycleTimeSec:Float, program:String):Result<ExportCamResult, CommandError> {
    if (outputPath != null) {
      try CliJson.writeTextFile(outputPath, program)
        .mapErr(e -> CommandError("io_error", e));
    }
    return Ok(ExportCamResult(kind, format, extension, outputPath, lineCount, cycleTimeSec,
      CamPostProcessor.previewHead(program), true));
  }

  function exportSheetFlat(request:ExportCamRequest, normFmt:String):Result<ExportCamResult, CommandError> {
    final effectiveFmt = normFmt == "auto" ? "flat-dxf" : normFmt;
    if (effectiveFmt != "flat-dxf" && effectiveFmt != "flat-svg") {
      return Err(CommandError("invalid_format",
        'Format "$effectiveFmt" is not supported for .part.hxon CAM export (expected auto, flat-dxf, or flat-svg)'));
    }
    final isSvg = effectiveFmt == "flat-svg";
    final ext = isSvg ? "svg" : "dxf";
    final outPath = request.output_path != null && request.output_path.trim() != ""
      ? request.output_path.trim() : null;
    if (outPath == null) {
      return Err(CommandError("missing_output_path",
        'Sheet-metal "$effectiveFmt" export requires output_path'));
    }
    final parent = Path.of(outPath).parent();
    if (parent != null && parent.toString() != "") {
      try BlueprintAssemblyExport.ensureDirectory(parent.toString())
        .mapErr(e -> CommandError("io_error", e));
    }
    final partSession = McpSession(catalog: session.catalog);
    defer partSession.dispose();
    _ = try partSession.cad.openHxon(CadHxonInput(request.path, null))
      .mapErr(e -> CommandError("parse_error", e.toString()));
    final exp = try partSession.sheet.exportSheetFlat(ExportSheetFlatRequest(outPath, true));
    final text = try Files.readText(exp.path)
      .mapErr(e -> CommandError("io_error", 'Cannot read "${exp.path}": ${e.describe()}'));
    return Ok(ExportCamResult("sheet-flat", effectiveFmt, ext, exp.path, text.split("\n").length, 0.0,
      CamPostProcessor.previewHead(text), true));
  }
}
