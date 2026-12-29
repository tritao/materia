import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliHandlerPriority;
import CliDocumentHandler.CliJson;
import MateriaMcpMain.openProject;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.sheetmetal.commands.SheetCommandService.ExportSheetFlatRequest;
import materia.cam.commands.CamCommandService.CamCompileRequest;
import materia.component.commands.BlueprintAssemblyExport;
import materia.component.commands.BlueprintCommandHandler;
import materia.component.commands.BlueprintCommandService.BlueprintCheckRequest;
import materia.component.commands.BlueprintCommandService.BlueprintExportRequest;
import materia.component.commands.BlueprintCommandService.BlueprintInspectRequest;
import materia.component.extensions.ExtensionCapability;
import haxeon.mcp.CommandError;
import materia.image.SceneArtifactShadedItems;
import materia.image.ShadedMeshRenderer;
import materia.jobs.CamPostProcessor;
import materia.jobs.MachiningJobExtension;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MachiningJobExtension.MachiningJobDocumentKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ProjectModel.ProjectLink;
import materia.project.authoring.ProjectModel.ProjectVariant;
import materia.project.authoring.ProjectReader;
import materia.scene.HeadlessSceneRenderer;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonValue;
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
        final resolved = try model.resolveVariant(variant)
          .mapErr(e -> CommandError("invalid_variant", e));
        final rootPath = CliJson.resolveRelativePath(projectPath, resolved.root.source);
        final rootHandler = ProjectCliHandler.resolveProjectDocumentHandler(resolved.root, rootPath, session);
        var evaluatedRoot:Null<EvaluatedAssembly> = null;
        if (rootHandler != null && rootHandler.id() == "blueprint-assembly") {
          evaluatedRoot = try session.blueprint.evaluateAssembly(rootPath, params)
            .mapErr(e -> CommandError("validation_failed",
            'Root assembly "${resolved.root.source}" evaluation failed: ${e.message}'));
        }

        var selectedPayload:Null<ExtensionCapability> = null;
        for (att in resolved.attachments) {
          final attPath = CliJson.resolveRelativePath(projectPath, att.source);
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

/**
 * Handles `.project.hxon` manifests, resolving declarative variants (`--variant <name>`) and
 * dispatching root + attached overlay documents uniformly through `MateriaCli.resolveHandler`.
 */
class ProjectCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "project";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".project.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final model = try ProjectReader.parse(args.path, source);
    return switch model.content {
      case Generator(build):
        Ok(Json.print(CliJson.obj([
          JsonField("kind", Text("project")),
          JsonField("projectKind", Text("generator")),
          JsonField("path", Text(args.path)),
          JsonField("name", Text(model.name)),
          JsonField("valid", Bool(true)),
          JsonField("defaultEntrypoint", Text(build.defaultEntrypoint)),
          JsonField("defaultVariant", build.defaultVariant == null ? Null : Text(build.defaultVariant)),
          JsonField("variants", List([for (v in build.variants) variantJson(v)])),
          JsonField("errors", List([]))
        ])));
      case Documents(_, _):
        final requestedVariant = args.flags.get("variant");
        final resolved = try model.resolveVariant(requestedVariant);
        final rootPath = CliJson.resolveRelativePath(args.path, resolved.root.source);
        final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
        final errors:Array<String> = [];

        var rootValid = false;
        var rootResultJson:JsonValue = Null;
        var evaluatedRoot:Null<EvaluatedAssembly> = null;

        final rootHandler = resolveProjectDocumentHandler(resolved.root, rootPath, session);
        switch checkDocumentWithHandler(rootHandler, resolved.root, rootPath, args, session, null) {
          case Ok(checked):
            rootValid = checked.valid;
            rootResultJson = checked.payload;
            for (err in checked.errors) errors.push(err);
          case Err(problem):
            rootValid = false;
            errors.push(problem);
        }
        if (rootHandler != null && rootHandler.id() == "blueprint-assembly") {
          switch session.blueprint.evaluateAssembly(rootPath, paramList) {
            case Ok(eval): evaluatedRoot = eval;
            case Err(err):
              rootValid = false;
              errors.push('Root assembly "${resolved.root.source}" evaluation failed: ${err.message}');
          }
        }

        final attachmentJson:Array<JsonValue> = [];
        var attachmentsValid = true;
        for (att in resolved.attachments) {
          final attPath = CliJson.resolveRelativePath(args.path, att.source);
          final attHandler = resolveProjectDocumentHandler(att, attPath, session);
          switch checkDocumentWithHandler(attHandler, att, attPath, args, session, evaluatedRoot) {
            case Ok(checked):
              if (!checked.valid) attachmentsValid = false;
              for (err in checked.errors) errors.push('Attachment #${att.id} (${att.source}): $err');
              attachmentJson.push(attachmentResultJson(att, attPath, checked.valid, checked.payload, checked.errors));
            case Err(problem):
              attachmentsValid = false;
              final msg = 'Attachment #${att.id} (${att.source}): $problem';
              errors.push(msg);
              attachmentJson.push(attachmentResultJson(att, attPath, false, Null, [problem]));
          }
        }

        final valid = rootValid && attachmentsValid && errors.length == 0;
        final selectedVariant = resolved.variant;
        final out = Json.print(CliJson.obj([
          JsonField("kind", Text("project")),
          JsonField("projectKind", Text("documents")),
          JsonField("path", Text(args.path)),
          JsonField("name", Text(model.name)),
          JsonField("valid", Bool(valid)),
          JsonField("variant", selectedVariant == null ? Null : variantJson(selectedVariant)),
          JsonField("root", CliJson.obj([
            JsonField("id", Text(resolved.root.id)),
            JsonField("label", Text(resolved.root.label)),
            JsonField("kind", Text(resolved.root.kindName)),
            JsonField("source", Text(resolved.root.source)),
            JsonField("path", Text(rootPath)),
            JsonField("valid", Bool(rootValid)),
            JsonField("result", rootResultJson)
          ])),
          JsonField("attachments", List(attachmentJson)),
          JsonField("errors", List([for (err in errors) Text(err)]))
        ]));
        valid ? Ok(out) : Err(out);
    };
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final model = try ProjectReader.parse(args.path, source);
    return switch model.content {
      case Generator(build):
        Ok(Json.print(CliJson.obj([
          JsonField("kind", Text("project")),
          JsonField("projectKind", Text("generator")),
          JsonField("path", Text(args.path)),
          JsonField("name", Text(model.name)),
          JsonField("manifest", Text(build.manifest)),
          JsonField("defaultEntrypoint", Text(build.defaultEntrypoint)),
          JsonField("defaultVariant", build.defaultVariant == null ? Null : Text(build.defaultVariant)),
          JsonField("variants", List([for (v in build.variants) variantJson(v)]))
        ])));
      case Documents(_, links):
        final requestedVariant = args.flags.get("variant");
        final resolved = try model.resolveVariant(requestedVariant);
        final rootPath = CliJson.resolveRelativePath(args.path, resolved.root.source);
        final rootInspection = try inspectSingleDocument(resolved.root, rootPath, args, session);
        final attachmentInfos:Array<JsonValue> = [];
        for (att in resolved.attachments) {
          final attPath = CliJson.resolveRelativePath(args.path, att.source);
          final info = try inspectSingleDocument(att, attPath, args, session);
          attachmentInfos.push(CliJson.obj([
            JsonField("id", Text(att.id)),
            JsonField("label", Text(att.label)),
            JsonField("kind", Text(att.kindName)),
            JsonField("source", Text(att.source)),
            JsonField("path", Text(attPath)),
            JsonField("inspection", info)
          ]));
        }
        final defaultVariant = model.defaultVariant;
        final selectedVariant = resolved.variant;
        Ok(Json.print(CliJson.obj([
          JsonField("kind", Text("project")),
          JsonField("projectKind", Text("documents")),
          JsonField("path", Text(args.path)),
          JsonField("name", Text(model.name)),
          JsonField("defaultVariant", defaultVariant == null ? Null : Text(defaultVariant)),
          JsonField("selectedVariant", selectedVariant == null ? Null : variantJson(selectedVariant)),
          JsonField("variants", List([for (v in model.variants) variantJson(v)])),
          JsonField("documents", List([
            for (link in links) CliJson.obj([
              JsonField("id", Text(link.id)),
              JsonField("label", Text(link.label)),
              JsonField("kind", Text(link.kindName)),
              JsonField("source", Text(link.source))
            ])
          ])),
          JsonField("root", CliJson.obj([
            JsonField("id", Text(resolved.root.id)),
            JsonField("label", Text(resolved.root.label)),
            JsonField("kind", Text(resolved.root.kindName)),
            JsonField("source", Text(resolved.root.source)),
            JsonField("path", Text(rootPath)),
            JsonField("inspection", rootInspection)
          ])),
          JsonField("attachments", List(attachmentInfos))
        ])));
    };
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final source = try Files.readText(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final model = try ProjectReader.parse(args.path, source);
    return switch model.content {
      case Generator(_):
        Err('Generator project "${model.name}" has no static root document to render; render a built .mtrg or .assembly.hxon instead');
      case Documents(_, _):
        final requestedVariant = args.flags.get("variant");
        final resolved = try model.resolveVariant(requestedVariant);
        final rootPath = CliJson.resolveRelativePath(args.path, resolved.root.source);
        final rootHandler = resolveProjectDocumentHandler(resolved.root, rootPath, session);
        if (rootHandler == null) {
          return Err('No registered handler for project root "${resolved.root.kindName}" (${resolved.root.source})');
        }
        final renderedRaw = try rootHandler.render(CliDocumentArgs(rootPath, args.flags, args.params), session);
        final selectedVariant = resolved.variant;
        switch Json.parse(renderedRaw) {
          case Ok(Object(obj)):
            final fields:Array<JsonField> = [
              JsonField("project", Text(model.name)),
              JsonField("projectPath", Text(args.path)),
              JsonField("variant", selectedVariant == null ? Null : Text(selectedVariant.id)),
              JsonField("rootKind", Text(resolved.root.kindName)),
              JsonField("rootPath", Text(rootPath))
            ];
            for (field in obj) {
              final k = field.name;
              if (k != "project" && k != "projectPath" && k != "variant" && k != "rootKind" && k != "rootPath") {
                fields.push(field);
              }
            }
            Ok(Json.print(CliJson.obj(fields)));
          default:
            Ok(renderedRaw);
        }
    };
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final requestedVariant = args.flags.get("variant");
    final requestedFmt = (args.flags.get("format") ?? "auto").trim().toLowerCase();
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final camHandler = ProjectCamCommandHandler(session);
    final res = try camHandler.exportFromProject(args.path, requestedVariant, requestedFmt, outPath, paramList)
      .mapErr(e -> e.message);
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text(res.kind)),
      JsonField("format", Text(res.format)),
      JsonField("extension", Text(res.extension)),
      JsonField("path", Text(args.path)),
      JsonField("variant", requestedVariant == null ? Null : Text(requestedVariant)),
      JsonField("output_path", res.output_path == null ? Null : Text(res.output_path)),
      JsonField("line_count", Integer(res.line_count)),
      JsonField("estimated_cycle_time_s", Number(res.estimated_cycle_time_s)),
      JsonField("preview_head", Text(res.preview_head)),
      JsonField("valid", Bool(res.valid))
    ])));
  }

  public static function resolveProjectDocumentHandler(link:ProjectLink, fullPath:String,
      session:McpSession):Null<CliDocumentHandler> {
    final handler = MateriaCli.resolveHandler(fullPath, link.kindName, session.catalog);
    return (handler == null || handler.id() == "project") ? null : handler;
  }

  static function checkDocumentWithHandler(handler:Null<CliDocumentHandler>, link:ProjectLink, fullPath:String,
      args:CliDocumentArgs, session:McpSession, evaluatedRoot:Null<EvaluatedAssembly>):Result<{
        valid:Bool,
        payload:JsonValue,
        errors:Array<String>
      }, String> {
    if (handler == null) {
      return Err('No registered document kind or handler for "${link.kindName}" (${link.source})');
    }
    final contrib = handler.contribution();
    if (contrib != null) {
      final text = try Files.readText(fullPath).mapErr(e -> 'Cannot read "$fullPath": ${e.describe()}');
      final res = evaluatedRoot != null
        ? try contrib.validateAttachment(fullPath, text, evaluatedRoot)
        : try contrib.check(fullPath, text);
      return Ok({valid: res.valid, payload: res.summary ?? Null, errors: res.errors});
    }
    final subArgs = CliDocumentArgs(fullPath, args.flags, args.params);
    return switch handler.check(subArgs, session) {
      case Ok(raw): Ok({valid: true, payload: parseJsonOrText(raw), errors: []});
      case Err(raw):
        final message = handler.id() == "blueprint-assembly"
          ? 'Root assembly "${link.source}" failed check'
          : raw;
        Ok({valid: false, payload: parseJsonOrText(raw), errors: [message]});
    };
  }

  static function inspectSingleDocument(link:ProjectLink, fullPath:String, args:CliDocumentArgs,
      session:McpSession):Result<JsonValue, String> {
    final handler = resolveProjectDocumentHandler(link, fullPath, session);
    if (handler == null) {
      return Err('No registered document kind or handler for "${link.kindName}" (${link.source})');
    }
    final subArgs = CliDocumentArgs(fullPath, args.flags, args.params);
    final raw = try handler.inspect(subArgs, session);
    return Ok(parseJsonOrText(raw));
  }

  static function variantJson(v:ProjectVariant):JsonValue {
    return CliJson.obj([
      JsonField("id", Text(v.id)),
      JsonField("label", Text(v.label)),
      JsonField("kind", Text(v.kind)),
      JsonField("summary", Text(v.summary)),
      JsonField("entrypoint", v.entrypoint == null ? Null : Text(v.entrypoint)),
      JsonField("root", v.root == null ? Null : Text(v.root)),
      JsonField("documents", List([for (docId in v.documents) Text(docId)]))
    ]);
  }

  static function attachmentResultJson(link:ProjectLink, fullPath:String, valid:Bool, summary:JsonValue,
      errors:Array<String>):JsonValue {
    return CliJson.obj([
      JsonField("id", Text(link.id)),
      JsonField("label", Text(link.label)),
      JsonField("kind", Text(link.kindName)),
      JsonField("source", Text(link.source)),
      JsonField("path", Text(fullPath)),
      JsonField("valid", Bool(valid)),
      JsonField("summary", summary),
      JsonField("errors", List([for (err in errors) Text(err)]))
    ]);
  }

  static function parseJsonOrText(raw:String):JsonValue {
    return switch Json.parse(raw) {
      case Ok(v): v;
      case Err(_): Text(raw);
    };
  }
}

/** Handles ADR-006 blueprint `.assembly.hxon` files. */
class BlueprintAssemblyCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "blueprint-assembly";

  public function documentKind():String return "assembly";

  public function priority():Int return CliHandlerPriority.BUILTIN_SPECIFIC;

  public function matches(path:String):Bool
    return path.toLowerCase().endsWith(".assembly.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    var sweepSamples:Null<Int> = null;
    final rawSweep = args.flags.get("sweep-samples");
    if (rawSweep != null) {
      switch Int.parse(rawSweep) {
        case Ok(n) if (n >= 1): sweepSamples = n;
        default: return Err('Invalid --sweep-samples "$rawSweep" (expected positive integer)');
      }
    }
    var floorZ:Null<Float> = null;
    final rawFloor = args.flags.get("floor-z");
    if (rawFloor != null) {
      switch Float.parse(rawFloor) {
        case Ok(v) if (Math.isFinite(v)): floorZ = v;
        default: return Err('Invalid --floor-z "$rawFloor" (expected finite number in mm)');
      }
    }
    final res = try session.blueprint.check(BlueprintCheckRequest(args.path, null, null, paramList,
      sweepSamples, floorZ)).mapErr(e -> e.toString());
    final out = args.flags.exists("human")
      ? BlueprintCommandHandler.formatCheckHuman(res)
      : Json.encode(res);
    return res.valid ? Ok(out) : Err(out);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final res = try session.blueprint.inspect(BlueprintInspectRequest(args.path, null, null, paramList,
      ["summary", "poses", "mates", "mass", "bom", "clashes", "joints"]))
      .mapErr(e -> e.toString());
    final out = args.flags.exists("human") ? BlueprintCommandHandler.formatInspectHuman(res) : Json.encode(res);
    final summary = res.summary;
    return summary != null && summary.diagnostics.length == 0 && summary.unresolvedCount == 0 ? Ok(out) : Err(out);
  }

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final expOpts = try CliJson.parseExplodeOptions(args.flags);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final res = try session.blueprint.export(BlueprintExportRequest("render_png", outPath, args.path,
      variant: args.flags.get("variant"), params: paramList, width: opts.width, height: opts.height,
      views: opts.views, azimuthDeg: opts.azimuthDeg, elevationDeg: opts.elevationDeg,
      sectionAxis: opts.sectionAxis, sectionOffsetMm: opts.sectionOffsetMm, showEdges: opts.showEdges,
      background: opts.background, backend: opts.backend, perspective: opts.perspective,
      showGrid: opts.showGrid, explode: expOpts.explode, explodeMode: expOpts.explodeMode))
      .mapErr(e -> e.toString());
    final viewList = if (opts.azimuthDeg != null || opts.elevationDeg != null) {
      ['AZ ${Math.round(opts.azimuthDeg ?? -45.0)} EL ${Math.round(opts.elevationDeg ?? 35.264)}'];
    } else {
      [for (v in (opts.views ?? ["front", "top", "right", "iso"])) v.toUpperCase()];
    };
    return Ok(Json.print(CliJson.obj([
      JsonField("path", Text(res.outputPath)),
      JsonField("format", Text("png")),
      JsonField("assembly", Text(res.assembly)),
      JsonField("width", Integer(opts.width ?? 960)),
      JsonField("height", Integer(opts.height ?? 720)),
      JsonField("byteSize", Integer(res.byteSize)),
      JsonField("views", List([for (v in viewList) Text(v)])),
      JsonField("triangleCount", Integer(res.triangleCount)),
      JsonField("bodyCount", Integer(res.bodyCount)),
      JsonField("occurrenceCount", Integer(res.occurrenceCount))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    final fmt = try BlueprintCommandHandler.resolveExportFormat(args.flags.get("format"), outPath);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    final opts = fmt == "render_png" ? try CliJson.parseShadedRenderOptions(args.flags) : null;
    final expOpts = try CliJson.parseExplodeOptions(args.flags);
    var deflection:Null<Float> = null;
    final rawDefl = args.flags.get("deflection");
    if (rawDefl != null) {
      switch Float.parse(rawDefl) {
        case Ok(v) if (Math.isFinite(v) && v > 0.0): deflection = v;
        default: return Err('Invalid --deflection "$rawDefl" (expected positive number in mm)');
      }
    }
    final destination = outPath ?? try session.blueprint.defaultExportPath(args.path, fmt, paramList)
      .mapErr(e -> e.toString());
    final res = try session.blueprint.export(BlueprintExportRequest(fmt, destination, args.path,
      variant: args.flags.get("variant"), params: paramList, linearDeflection: deflection,
      width: opts?.width, height: opts?.height, views: opts?.views, azimuthDeg: opts?.azimuthDeg,
      elevationDeg: opts?.elevationDeg, sectionAxis: opts?.sectionAxis,
      sectionOffsetMm: opts?.sectionOffsetMm, showEdges: opts?.showEdges, background: opts?.background,
      backend: opts?.backend, perspective: opts?.perspective, showGrid: opts?.showGrid,
      explode: expOpts.explode, explodeMode: expOpts.explodeMode))
      .mapErr(e -> e.toString());
    return Ok(Json.encode(res));
  }
}

/** Handles `.mtrg` scene artifacts. */
class SceneCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "scene";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  public function render(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final bytes = try Files.read(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final scene = try SceneArtifact.tryDecode(bytes).mapErr(SceneArtifactErrors.format);
    final items = SceneArtifactShadedItems.fromSceneArtifact(scene);
    final rendered = try ShadedMeshRenderer.renderWithBackend(items, opts, HeadlessSceneRenderer());
    try CliJson.writeBytesFile(outPath, rendered.png);
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text("scene")),
      JsonField("path", Text(outPath)),
      JsonField("format", Text("png")),
      JsonField("width", Integer(rendered.width)),
      JsonField("height", Integer(rendered.height)),
      JsonField("byteSize", Integer(rendered.png.length)),
      JsonField("views", List([for (v in rendered.views) Text(v)])),
      JsonField("triangleCount", Integer(rendered.triangleCount)),
      JsonField("bodyCount", Integer(rendered.bodyCount))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final openedProj = try openProject(args.path);
    final sceneSession = McpSession(openedProj?.document);
    defer sceneSession.dispose();
    return CliJson.exportMechanicalDrawing(sceneSession, "assembly", outPath, args.flags);
  }
}
