import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliJson;
import MateriaMcpMain.openProject;
import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.BlueprintCommandService.BlueprintCheckRequest;
import componentkit.commands.BlueprintCommandService.BlueprintExportRequest;
import componentkit.commands.BlueprintCommandService.BlueprintInspectRequest;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectModel.ProjectVariant;
import projectkit.authoring.ProjectReader;
import projectkit.commands.ProjectCommandService.AssemblySourceRequest;
import projectkit.commands.ProjectCommandService.ListOccurrencesRequest;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonValue;

/**
 * Handles `.project.hxon` manifests, resolving declarative variants (`--variant <name>`) and
 * dispatching root + attached overlay documents uniformly through `ExtensionCatalog` document kinds.
 */
class ProjectCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "project";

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

        if (resolved.root.kindName == "assembly" && BlueprintCommandHandler.isBlueprintAssemblyFile(rootPath)) {
          final bpArgs = CliDocumentArgs(rootPath, args.flags, args.params);
          final bpHandler = BlueprintAssemblyCliHandler();
          switch bpHandler.check(bpArgs, session) {
            case Ok(raw):
              rootValid = true;
              rootResultJson = parseJsonOrText(raw);
            case Err(raw):
              rootValid = false;
              rootResultJson = parseJsonOrText(raw);
              errors.push('Root assembly "${resolved.root.source}" failed check');
          }
          switch session.blueprint.evaluateAssembly(rootPath, paramList) {
            case Ok(eval): evaluatedRoot = eval;
            case Err(err):
              rootValid = false;
              errors.push('Root assembly "${resolved.root.source}" evaluation failed: ${err.message}');
          }
        } else {
          switch checkSingleDocument(resolved.root, rootPath, args, session) {
            case Ok(checked):
              rootValid = checked.valid;
              rootResultJson = checked.payload;
              for (err in checked.errors) errors.push(err);
            case Err(problem):
              rootValid = false;
              errors.push(problem);
          }
        }

        final attachmentJson:Array<JsonValue> = [];
        var attachmentsValid = true;
        for (att in resolved.attachments) {
          final attPath = CliJson.resolveRelativePath(args.path, att.source);
          final attSource = switch Files.readText(attPath) {
            case Ok(text): text;
            case Err(err):
              attachmentsValid = false;
              final msg = 'Attachment #${att.id} (${att.source}): cannot read "$attPath": ${err.describe()}';
              errors.push(msg);
              attachmentJson.push(attachmentResultJson(att, attPath, false, Null, [msg]));
              continue;
          };
          final contrib = session.catalog.findDocumentKind(att.kindName)
            ?? session.catalog.findDocumentKind(attPath);
          if (contrib != null) {
            final checkRes = evaluatedRoot != null
              ? contrib.validateAttachment(attPath, attSource, evaluatedRoot)
              : contrib.check(attPath, attSource);
            switch checkRes {
              case Ok(res):
                if (!res.valid) attachmentsValid = false;
                for (err in res.errors) errors.push('Attachment #${att.id} (${att.source}): $err');
                attachmentJson.push(attachmentResultJson(att, attPath, res.valid, res.summary ?? Null, res.errors));
              case Err(problem):
                attachmentsValid = false;
                final msg = 'Attachment #${att.id} (${att.source}): $problem';
                errors.push(msg);
                attachmentJson.push(attachmentResultJson(att, attPath, false, Null, [problem]));
            }
          } else {
            switch checkSingleDocument(att, attPath, args, session) {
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

  static function checkSingleDocument(link:ProjectLink, fullPath:String, args:CliDocumentArgs,
      session:McpSession):Result<{
        valid:Bool,
        payload:JsonValue,
        errors:Array<String>
      }, String> {
    final contrib = session.catalog.findDocumentKind(link.kindName) ?? session.catalog.findDocumentKind(fullPath);
    if (contrib != null) {
      final text = try Files.readText(fullPath).mapErr(e -> 'Cannot read "$fullPath": ${e.describe()}');
      final res = try contrib.check(fullPath, text);
      return Ok({valid: res.valid, payload: res.summary ?? Null, errors: res.errors});
    }
    final handler = MateriaCli.findHandler(fullPath, session.catalog);
    if (handler == null || handler.id() == "project") {
      return Err('No registered document kind or handler for "${link.kindName}" (${link.source})');
    }
    final subArgs = CliDocumentArgs(fullPath, args.flags, args.params);
    return switch handler.check(subArgs, session) {
      case Ok(raw): Ok({valid: true, payload: parseJsonOrText(raw), errors: []});
      case Err(raw): Ok({valid: false, payload: parseJsonOrText(raw), errors: [raw]});
    };
  }

  static function inspectSingleDocument(link:ProjectLink, fullPath:String, args:CliDocumentArgs,
      session:McpSession):Result<JsonValue, String> {
    final contrib = session.catalog.findDocumentKind(link.kindName) ?? session.catalog.findDocumentKind(fullPath);
    if (contrib != null) {
      final text = try Files.readText(fullPath).mapErr(e -> 'Cannot read "$fullPath": ${e.describe()}');
      return contrib.inspect(fullPath, text);
    }
    final handler = MateriaCli.findHandler(fullPath, session.catalog);
    if (handler == null || handler.id() == "project") {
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

  public function matches(path:String):Bool
    return path.toLowerCase().endsWith(".assembly.hxon") && BlueprintCommandHandler.isBlueprintAssemblyFile(path);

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
    final res = try session.blueprint.inspect(BlueprintInspectRequest(args.path, null, null, paramList))
      .mapErr(e -> e.toString());
    return Ok(args.flags.exists("human") ? BlueprintCommandHandler.formatInspectHuman(res) : Json.encode(res));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    final fmt = try BlueprintCommandHandler.resolveExportFormat(args.flags.get("format"), outPath);
    final paramList = args.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(args.params) : null;
    var deflection:Null<Float> = null;
    final rawDefl = args.flags.get("deflection");
    if (rawDefl != null) {
      switch Float.parse(rawDefl) {
        case Ok(v) if (Math.isFinite(v) && v > 0.0): deflection = v;
        default: return Err('Invalid --deflection "$rawDefl" (expected positive number in mm)');
      }
    }
    final res = try session.blueprint.export(BlueprintExportRequest(args.path, null, null, fmt,
      fmt == "bundle" ? null : outPath, fmt == "bundle" ? outPath : null, paramList, deflection, true))
      .mapErr(e -> e.toString());
    return Ok(Json.encode(res));
  }
}

/** Handles legacy `.assembly.hxon` files. */
class LegacyAssemblyCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "legacy-assembly";

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".assembly.hxon");

  public function check(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final res = session.project.validateAssemblyHxon(AssemblySourceRequest(null, args.path));
    final json = Json.print(CliJson.obj([
      JsonField("kind", Text("assembly")),
      JsonField("path", Text(args.path)),
      JsonField("valid", Bool(res.valid)),
      JsonField("occurrences", Integer(res.summary == null ? 0 : res.summary.occurrences)),
      JsonField("error", res.problem == null ? Null : Text(res.problem))
    ]));
    return res.valid ? Ok(json) : Err(json);
  }

  public function inspect(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final summary = try session.project.compileAssemblyHxon(AssemblySourceRequest(null, args.path))
      .mapErr(e -> e.toString());
    final occs = try session.project.listOccurrences(ListOccurrencesRequest()).mapErr(e -> e.toString());
    return Ok(Json.print(CliJson.obj([
      JsonField("kind", Text("assembly")),
      JsonField("path", Text(args.path)),
      JsonField("assembly", Text(summary.assembly)),
      JsonField("lengthUnit", Text(summary.lengthUnit)),
      JsonField("occurrences", Integer(occs.total)),
      JsonField("components", Integer(summary.components)),
      JsonField("mates", Integer(summary.mates)),
      JsonField("joints", Integer(summary.joints))
    ])));
  }

  public function exportDocument(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    return CliJson.exportMechanicalDrawing(session, "part", outPath, args.flags);
  }
}

/** Handles `.mtrg` scene artifacts. */
class SceneCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "scene";

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final openedProj = try openProject(args.path);
    final sceneSession = McpSession(openedProj?.document);
    defer sceneSession.dispose();
    return CliJson.exportMechanicalDrawing(sceneSession, "assembly", outPath, args.flags);
  }
}
