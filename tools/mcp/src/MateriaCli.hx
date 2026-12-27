import DrawingMcpCommands.McpDrawingSourceProvider;
import MateriaMcpMain.openProject;
import archkit.commands.ArchCommandService.ListRoomsRequest;
import archkit.commands.ArchCommandService.PlanInput;
import archkit.commands.ArchCommandService.ValidatePlanRequest;
import cadkit.commands.CadCommandService.CadFastPreviewRequest;
import cadkit.commands.CadCommandService.CadHxonInput;
import cadkit.commands.CadCommandService.CadMassRequest;
import cadkit.commands.CadCommandService.CadShapeRequest;
import cadkit.commands.CadCommandService.CadTopologyRequest;
import cadkit.commands.CadCommandService.ExportSheetFlatRequest;
import cadkit.commands.CadCommandService.ExportStepRequest;
import cadkit.commands.CadCommandService.ExportStlRequest;
import cadkit.commands.CadCommandService.RenderViewsRequest;
import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.BlueprintCommandService.BlueprintCheckRequest;
import componentkit.commands.BlueprintCommandService.BlueprintExportRequest;
import componentkit.commands.BlueprintCommandService.BlueprintInspectRequest;
import deliverykit.commands.AecCommandHandler;
import deliverykit.commands.AecCommandService.AecExportSheetsRequest;
import projectkit.commands.DrawingCommandHandler;
import projectkit.commands.DrawingCommandService.ExportDrawingRequest;
import projectkit.commands.ProjectCommandService.AssemblySourceRequest;
import projectkit.commands.ProjectCommandService.ListOccurrencesRequest;
import projectkit.drawing.MechanicalDrawingDocument;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Direct headless CLI (`check`, `inspect`, `render`, `export`) over Materia's generic core
 * command handlers — zero MCP server overhead for coding agents, shell workflows, and CI.
 */
class MateriaCli {
  public static function isSubcommand(arg:String):Bool {
    return switch arg {
      case "check" | "inspect" | "render" | "export" | "help": true;
      default: false;
    };
  }

  public static function usage():String {
    return [
      "Usage: materia-mcp <command> [args]",
      "",
      "Direct CLI commands (file-first, JSON output, no MCP daemon):",
      "  check   <file> [--param k=v ...] [--sweep-samples 5] [--floor-z <mm>] [--json|--human]",
      "                                       Validate .part.hxon, ADR-006 or legacy .assembly.hxon, .drawing.hxon, or building .hxon",
      "  inspect <file> [--param k=v ...] [--topology] [--mass] [--density 7850] [--fast-preview] [--json|--human]",
      "                                       Inspect timeline, params, occurrences, joints, bounds, BOM, mass, topology, drawing, or rooms",
      "  render  <file.part.hxon> --out <preview.svg> [--width 800] [--height 600]",
      "                                       Render headless 4-view orthographic SVG preview",
      "  export  <file> [--format <fmt>] [--out <dest>] [--param k=v ...] [--source <part|scene>] [--section]",
      "          [--section-axis 1] [--explode 0.0] [--sheet-flat] [--sheet <id>] [--overwrite]",
      "                                       Export ADR-006 machines (step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, bundle),",
      "                                       parts (STEP, STL, flat DXF/SVG), 2D drawings (PDF/SVG/DXF), or AEC sheets",
      "  serve   [--part ...] [--project ...] [--building ...] [--domains cad,project,blueprint]",
      "                                       Start the MCP stdio JSON-RPC server (default when no command given)"
    ].join("\n");
  }

  /** Execute one CLI invocation (`["check", "part.part.hxon"]`, etc.) and return JSON output or an error. */
  public static function execute(args:Array<String>):Result<String, String> {
    if (args.length == 0 || args[0] == "help" || args[0] == "--help" || args[0] == "-h") {
      return Ok(usage());
    }
    final cmd = args[0];
    final rest = args.slice(1);
    return switch cmd {
      case "check": runCheck(rest);
      case "inspect": runInspect(rest);
      case "render": runRender(rest);
      case "export": runExport(rest);
      default: Err('Unknown command "$cmd"\n\n' + usage());
    };
  }

  static function obj(fields:Array<JsonField>):JsonValue
    return JsonValue.Object(JsonObject.of(fields));

  static function detectKind(path:String):String {
    final lower = path.toLowerCase();
    if (lower.endsWith(".part.hxon")) return "part";
    if (lower.endsWith(".assembly.hxon")) return "assembly";
    if (lower.endsWith(".drawing.hxon")) return "drawing";
    if (lower.endsWith(".mtrg")) return "scene";
    if (lower.endsWith(".hxon")) return "building";
    return "unknown";
  }

  static function resolveRelativePath(baseFile:String, target:String):String {
    final p = Path.of(target);
    if (p.isAbsolute()) return target;
    final parent = Path.of(baseFile).parent();
    return parent == null ? target : parent.join(target).toString();
  }

  static function parseFlags(args:Array<String>):{
    positional:Array<String>,
    flags:Map<String, String>,
    params:Array<String>
  } {
    final positional:Array<String> = [];
    final flags = new Map<String, String>();
    final params:Array<String> = [];
    var i = 0;
    while (i < args.length) {
      final a = args[i];
      if (a.startsWith("--")) {
        final key = a.removePrefix("--");
        final eq = key.splitOnce("=");
        if (eq != null) {
          if (eq.before == "param") {
            params.push(eq.after);
          } else {
            flags.set(eq.before, eq.after);
          }
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--")) {
          if (key == "param") {
            params.push(args[i + 1]);
          } else {
            flags.set(key, args[i + 1]);
          }
          i++;
        } else {
          flags.set(key, "true");
        }
      } else {
        positional.push(a);
      }
      i++;
    }
    return {positional: positional, flags: flags, params: params};
  }

  static function runCheck(args:Array<String>):Result<String, String> {
    final parsed = parseFlags(args);
    if (parsed.positional.length == 0)
      return Err("check requires a file path (.part.hxon, .assembly.hxon, .drawing.hxon, or .hxon)");
    final path = parsed.positional[0];
    final session = new McpSession();
    defer session.dispose();
    return switch detectKind(path) {
      case "part":
        final res = try session.cad.validateHxon(CadHxonInput(path, null)).mapErr(e -> e.toString());
        final json = Json.print(obj([
          JsonField("kind", Text("part")),
          JsonField("path", Text(path)),
          JsonField("valid", Bool(res.valid)),
          JsonField("label", res.summary == null ? Null : Text(res.summary.partLabel)),
          JsonField("features", Integer(res.summary == null ? 0 : res.summary.timeline.length)),
          JsonField("error", res.error == null ? Null : Text(res.error))
        ]));
        res.valid ? Ok(json) : Err(json);
      case "assembly":
        if (BlueprintCommandHandler.isBlueprintAssemblyFile(path)) {
          final paramList = parsed.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(parsed.params) : null;
          var sweepSamples:Null<Int> = null;
          final rawSweep = parsed.flags.get("sweep-samples");
          if (rawSweep != null) {
            switch Int.parse(rawSweep) {
              case Ok(n) if (n >= 1): sweepSamples = n;
              default: return Err('Invalid --sweep-samples "$rawSweep" (expected positive integer)');
            }
          }
          var floorZ:Null<Float> = null;
          final rawFloor = parsed.flags.get("floor-z");
          if (rawFloor != null) {
            switch Float.parse(rawFloor) {
              case Ok(v) if (Math.isFinite(v)): floorZ = v;
              default: return Err('Invalid --floor-z "$rawFloor" (expected finite number in mm)');
            }
          }
          final res = try session.blueprint.check(new BlueprintCheckRequest(path, null, null, paramList,
            sweepSamples, floorZ)).mapErr(e -> e.toString());
          final out = parsed.flags.exists("human")
            ? BlueprintCommandHandler.formatCheckHuman(res)
            : Json.encode(res);
          return res.valid ? Ok(out) : Err(out);
        }
        final res = session.project.validateAssemblyHxon(AssemblySourceRequest(null, path));
        final json = Json.print(obj([
          JsonField("kind", Text("assembly")),
          JsonField("path", Text(path)),
          JsonField("valid", Bool(res.valid)),
          JsonField("occurrences", Integer(res.summary == null ? 0 : res.summary.occurrences)),
          JsonField("error", res.problem == null ? Null : Text(res.problem))
        ]));
        res.valid ? Ok(json) : Err(json);
      case "drawing":
        switch MechanicalDrawingDocument.parseFile(path) {
          case Ok(state):
            final views = MechanicalDrawingDocument.enabledViews(state);
            var err:Null<String> = null;
            if (state.source != "") {
              final resolvedSource = resolveRelativePath(path, state.source);
              if (!Files.metadata(resolvedSource).isOk()) {
                err = 'Referenced drawing source not found: "$resolvedSource"';
              }
            }
            final ok = err == null;
            final json = Json.print(obj([
              JsonField("kind", Text("drawing")),
              JsonField("path", Text(path)),
              JsonField("valid", Bool(ok)),
              JsonField("sheetNumber", Text(state.sheetNumber)),
              JsonField("format", Text(state.format)),
              JsonField("source", state.source == "" ? Null : Text(state.source)),
              JsonField("views", List([for (v in views) Text(v)])),
              JsonField("annotations", Integer(MechanicalDrawingDocument.annotationCount(state))),
              JsonField("error", err == null ? Null : Text(err))
            ]));
            ok ? Ok(json) : Err(json);
          case Err(reason):
            Err(Json.print(obj([
              JsonField("kind", Text("drawing")),
              JsonField("path", Text(path)),
              JsonField("valid", Bool(false)),
              JsonField("error", Text(reason))
            ])));
        };
      case "building":
        final res = try session.arch.validatePlan(ValidatePlanRequest(null, path));
        final json = Json.print(obj([
          JsonField("kind", Text("building")),
          JsonField("path", Text(path)),
          JsonField("valid", Bool(res.valid)),
          JsonField("warnings", Integer(res.warnings.length)),
          JsonField("error", res.problem == null ? Null : Text(res.problem))
        ]));
        res.valid ? Ok(json) : Err(json);
      default:
        Err('Unsupported file type for check: "$path" (expected .part.hxon, .assembly.hxon, .drawing.hxon, or .hxon)');
    };
  }

  static function runInspect(args:Array<String>):Result<String, String> {
    final parsed = parseFlags(args);
    if (parsed.positional.length == 0) return Err("inspect requires a file path");
    final path = parsed.positional[0];
    final session = new McpSession();
    defer session.dispose();
    return switch detectKind(path) {
      case "part":
        final summary = try session.cad.openHxon(CadHxonInput(path, null)).mapErr(e -> e.toString());
        final bounds = try session.cad.measureBounds(CadShapeRequest(null)).mapErr(e -> e.toString());
        final fields:Array<JsonField> = [
          JsonField("kind", Text("part")),
          JsonField("path", Text(path)),
          JsonField("label", Text(summary.partLabel)),
          JsonField("lengthUnit", Text(summary.lengthUnit)),
          JsonField("features", Integer(summary.timeline.length)),
          JsonField("params", Integer(summary.params.length)),
          JsonField("isSheetMetal", Bool(summary.isSheetMetal)),
          JsonField("size", obj([
            JsonField("x", Number(bounds.size.x)),
            JsonField("y", Number(bounds.size.y)),
            JsonField("z", Number(bounds.size.z))
          ]))
        ];
        if (parsed.flags.exists("mass")) {
          final density = switch Float.parse(parsed.flags.get("density") ?? "7850") {
            case Ok(v) if (Math.isFinite(v) && v > 0): v;
            default: 7850.0;
          };
          final m = try session.cad.measureMass(CadMassRequest(density, null)).mapErr(e -> e.toString());
          fields.push(JsonField("mass", obj([
            JsonField("massKg", Number(m.massKg)),
            JsonField("volumeM3", Number(m.volumeM3)),
            JsonField("surfaceAreaM2", Number(m.surfaceAreaM2))
          ])));
        }
        if (parsed.flags.exists("topology")) {
          final topo = try session.cad.inspectTopology(CadTopologyRequest(null, 64, 128)).mapErr(e -> e.toString());
          fields.push(JsonField("topology", obj([
            JsonField("solids", Integer(topo.solidCount)),
            JsonField("faces", Integer(topo.faceCount)),
            JsonField("edges", Integer(topo.edgeCount)),
            JsonField("vertices", Integer(topo.vertexCount)),
            JsonField("watertight", Bool(topo.watertight))
          ])));
        }
        if (parsed.flags.exists("fast-preview")) {
          final fp = try session.cad.checkFastPreview(CadFastPreviewRequest(64)).mapErr(e -> e.toString());
          fields.push(JsonField("fastPreview", obj([
            JsonField("lowered", Bool(fp.lowered)),
            JsonField("watertight", Bool(fp.watertight)),
            JsonField("triangles", Integer(fp.triangleCount)),
            JsonField("relativeVolumeError", Number(fp.relativeVolumeError))
          ])));
        }
        Ok(Json.print(obj(fields)));
      case "assembly":
        if (BlueprintCommandHandler.isBlueprintAssemblyFile(path)) {
          final paramList = parsed.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(parsed.params) : null;
          final res = try session.blueprint.inspect(new BlueprintInspectRequest(path, null, null, paramList))
            .mapErr(e -> e.toString());
          return Ok(parsed.flags.exists("human")
            ? BlueprintCommandHandler.formatInspectHuman(res)
            : Json.encode(res));
        }
        final summary = try session.project.compileAssemblyHxon(AssemblySourceRequest(null, path))
          .mapErr(e -> e.toString());
        final occs = try session.project.listOccurrences(ListOccurrencesRequest()).mapErr(e -> e.toString());
        Ok(Json.print(obj([
          JsonField("kind", Text("assembly")),
          JsonField("path", Text(path)),
          JsonField("assembly", Text(summary.assembly)),
          JsonField("lengthUnit", Text(summary.lengthUnit)),
          JsonField("occurrences", Integer(occs.total)),
          JsonField("components", Integer(summary.components)),
          JsonField("mates", Integer(summary.mates)),
          JsonField("joints", Integer(summary.joints))
        ])));
      case "drawing":
        final state = try MechanicalDrawingDocument.parseFile(path);
        final views = MechanicalDrawingDocument.enabledViews(state);
        Ok(Json.print(obj([
          JsonField("kind", Text("drawing")),
          JsonField("path", Text(path)),
          JsonField("sheetNumber", Text(state.sheetNumber)),
          JsonField("source", state.source == "" ? Null : Text(state.source)),
          JsonField("explode", Number(state.explodeFactor)),
          JsonField("format", Text(state.format)),
          JsonField("portrait", Bool(state.portrait)),
          JsonField("scale", Number(state.scaleFactor)),
          JsonField("views", List([for (v in views) Text(v)])),
          JsonField("drawnBy", Text(state.drawnBy)),
          JsonField("checkedBy", Text(state.checkedBy)),
          JsonField("revision", Text(state.revisionCode)),
          JsonField("annotations", obj([
            JsonField("viewportOffsets", Integer(state.viewportOffsets.length)),
            JsonField("balloons", Integer(state.balloons.length)),
            JsonField("gdtFrames", Integer(state.gdtFrames.length)),
            JsonField("dimensions", Integer(state.dimensions.length)),
            JsonField("assocDimensions", Integer(state.assocDimensions.length)),
            JsonField("diameterDims", Integer(state.diameterDims.length)),
            JsonField("detailViews", Integer(state.detailViews.length))
          ]))
        ])));
      case "building":
        final summary = try session.arch.applyHxon(PlanInput(null, path));
        final rooms = try session.arch.listRooms(ListRoomsRequest());
        Ok(Json.print(obj([
          JsonField("kind", Text("building")),
          JsonField("path", Text(path)),
          JsonField("label", Text(summary.label)),
          JsonField("usableAreaM2", Number(summary.usableAreaM2)),
          JsonField("levels", Integer(summary.levels.length)),
          JsonField("rooms", Integer(rooms.rooms.length))
        ])));
      default:
        Err('Unsupported file type for inspect: "$path"');
    };
  }

  static function runRender(args:Array<String>):Result<String, String> {
    final parsed = parseFlags(args);
    if (parsed.positional.length == 0) return Err("render requires a .part.hxon path");
    final path = parsed.positional[0];
    final outPath = parsed.flags.get("out");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.svg>");
    final width = Int.parse(parsed.flags.get("width") ?? "800").unwrapOr(800);
    final height = Int.parse(parsed.flags.get("height") ?? "600").unwrapOr(600);
    final session = new McpSession();
    defer session.dispose();
    _ = try session.cad.openHxon(CadHxonInput(path, null)).mapErr(e -> e.toString());
    final rendered = try session.cad.renderViewsSvg(RenderViewsRequest(width, height)).mapErr(e -> e.toString());
    try Files.writeAtomicText(outPath, rendered.svg).mapErr(e -> 'Cannot write "$outPath": $e');
    return Ok(Json.print(obj([
      JsonField("path", Text(outPath)),
      JsonField("width", Integer(rendered.width)),
      JsonField("height", Integer(rendered.height)),
      JsonField("edgeCount", Integer(rendered.edgeCount))
    ])));
  }

  static function runExport(args:Array<String>):Result<String, String> {
    final parsed = parseFlags(args);
    if (parsed.positional.length == 0) return Err("export requires an input file path");
    final path = parsed.positional[0];
    final outPath = parsed.flags.get("out");
    final overwrite = parsed.flags.exists("overwrite");
    final kind = detectKind(path);

    if (kind == "assembly" && BlueprintCommandHandler.isBlueprintAssemblyFile(path)) {
      final fmt = try BlueprintCommandHandler.resolveExportFormat(parsed.flags.get("format"), outPath);
      final paramList = parsed.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(parsed.params) : null;
      var deflection:Null<Float> = null;
      final rawDefl = parsed.flags.get("deflection");
      if (rawDefl != null) {
        switch Float.parse(rawDefl) {
          case Ok(v) if (Math.isFinite(v) && v > 0.0): deflection = v;
          default: return Err('Invalid --deflection "$rawDefl" (expected positive number in mm)');
        }
      }
      final bridge = new BlueprintCommandHandler();
      final res = try bridge.export(new BlueprintExportRequest(path, null, null, fmt,
        fmt == "bundle" ? null : outPath, fmt == "bundle" ? outPath : null, paramList, deflection, true))
        .mapErr(e -> e.toString());
      return Ok(Json.encode(res));
    }

    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final lowerOut = outPath.toLowerCase();

    if (kind == "building") {
      final sheetId = parsed.flags.get("sheet");
      final fmt = lowerOut.endsWith(".pdf") ? "pdf" : (lowerOut.endsWith(".svg") ? "svg"
        : (lowerOut.endsWith(".dxf") ? "dxf" : (parsed.flags.get("format") ?? "pdf").toLowerCase()));
      final isFile = lowerOut.endsWith(".pdf") || lowerOut.endsWith(".svg") || lowerOut.endsWith(".dxf");
      final aec = new AecCommandHandler();
      final res = try aec.exportSheets(AecExportSheetsRequest(path, null, null, isFile ? outPath : null,
        isFile ? null : outPath, fmt, sheetId)).mapErr(e -> e.toString());
      return Ok(Json.print(obj([
        JsonField("path", Text(outPath)),
        JsonField("format", Text(res.format)),
        JsonField("sheets", Integer(res.sheet_count))
      ])));
    }

    if (kind == "drawing") {
      final state = try MechanicalDrawingDocument.parseFile(path);
      final rawSource = parsed.flags.get("source")
        ?? (state.source != "" ? resolveRelativePath(path, state.source) : null);
      if (rawSource == null || rawSource == "") {
        return Err('export "$path" needs a geometry source: add `source = "..."` in the .drawing.hxon or pass --source <part.part.hxon|scene.mtrg>');
      }
      final srcKind = detectKind(rawSource);
      final openedProj = srcKind == "scene" ? try openProject(rawSource) : null;
      final session = new McpSession(openedProj?.document);
      defer session.dispose();
      if (srcKind == "part") {
        _ = try session.cad.openHxon(CadHxonInput(rawSource, null)).mapErr(e -> e.toString());
      } else if (srcKind != "scene") {
        return Err('Unsupported drawing geometry source "$rawSource" (expected .part.hxon or .mtrg)');
      }
      final explodeOverride = switch Float.parse(parsed.flags.get("explode") ?? "0") {
        case Ok(v) if (Math.isFinite(v) && v > 0.0 && v <= 1.0): v;
        default: 0.0;
      };
      final drawing = new DrawingCommandHandler(new McpDrawingSourceProvider(session.cad, session.project));
      final res = try drawing.exportDrawing(ExportDrawingRequest(outPath,
        srcKind == "scene" ? "assembly" : "part",
        state.format,
        state.portrait,
        state.includeSection,
        state.sectionAxis,
        state.showHiddenLines,
        state.showDimensions,
        state.showBom,
        explodeOverride,
        state.scaleFactor,
        path,
        null)).mapErr(e -> e.toString());
      return Ok(Json.print(obj([
        JsonField("path", Text(res.path)),
        JsonField("drawing", Text(path)),
        JsonField("sourceKind", Text(res.sourceKind)),
        JsonField("format", Text(res.format)),
        JsonField("viewCount", Integer(res.viewCount))
      ])));
    }

    final openedProj = kind == "scene" ? try openProject(path) : null;
    final session = new McpSession(openedProj?.document);
    defer session.dispose();

    if (kind == "part") {
      _ = try session.cad.openHxon(CadHxonInput(path, null)).mapErr(e -> e.toString());
      if (lowerOut.endsWith(".step") || lowerOut.endsWith(".stp")) {
        final exp = try session.cad.exportStep(ExportStepRequest(outPath, overwrite)).mapErr(e -> e.toString());
        return Ok(Json.print(obj([JsonField("path", Text(exp.path))])));
      }
      if (lowerOut.endsWith(".stl")) {
        final exp = try session.cad.exportStl(ExportStlRequest(outPath, 0.08, overwrite)).mapErr(e -> e.toString());
        return Ok(Json.print(obj([JsonField("path", Text(exp.path))])));
      }
      if (parsed.flags.exists("sheet-flat")) {
        final exp = try session.cad.exportSheetFlat(ExportSheetFlatRequest(outPath, overwrite))
          .mapErr(e -> e.toString());
        return Ok(Json.print(obj([JsonField("path", Text(exp.path))])));
      }
    }

    // 2D Engineering Drawing export (`.pdf`, `.svg`, `.dxf`) for `.part.hxon` or `.mtrg` scenes
    final format = parsed.flags.get("format") ?? "A3";
    final includeSection = parsed.flags.exists("section");
    final sectionAxis = Int.parse(parsed.flags.get("section-axis") ?? "1").unwrapOr(1);
    final explodeFactor = switch Float.parse(parsed.flags.get("explode") ?? "0") {
      case Ok(v) if (Math.isFinite(v) && v >= 0.0 && v <= 1.0): v;
      default: 0.0;
    };
    final drawing = new DrawingCommandHandler(new McpDrawingSourceProvider(session.cad, session.project));
    final res = try drawing.exportDrawing(ExportDrawingRequest(outPath,
      kind == "scene" ? "assembly" : "part",
      format,
      false,
      includeSection,
      sectionAxis,
      true,
      true,
      true,
      explodeFactor,
      0.0,
      null,
      null)).mapErr(e -> e.toString());
    return Ok(Json.print(obj([
      JsonField("path", Text(res.path)),
      JsonField("sourceKind", Text(res.sourceKind)),
      JsonField("format", Text(res.format)),
      JsonField("viewCount", Integer(res.viewCount))
    ])));
  }
}
