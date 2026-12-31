import AecCliHandlers.IfcCliHandler;
import materia.building.commands.AecCommandService.AecInspectIfcRequest;
import materia.building.commands.AecVerificationGate;
import materia.building.commands.AecVerificationGate.AecVerifyRequest;
import materia.cad.blueprint.commands.BlueprintCommandHandler;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.cad.blueprint.commands.ProjectVerificationGate;
import materia.cad.blueprint.commands.ProjectVerificationGate.ProjectVerifyRequest;
import materia.project.HxonInput;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.fs.Files;
import std.json.Json;

private typedef VerifyArgs = {
  final positional:Array<String>;
  final flags:Map<String, String>;
  final params:Array<String>;
}

/**
 * Direct headless CLI handler for `materia verify`. The document selects the gate:
 *
 * - `<project|assembly> [--variant <id>] [--param k=v ...] [--skip-geometry] [--sweep-samples <n>]
 *   [--floor-z <mm>] [--max-cycle-time <s>] [--max-mass <kg>] [--max-cost <usd>] [--human]`
 *   runs `ProjectVerificationGate` (5 checks).
 * - `<building|site> [--catalog <path>] [--max-mass <steel kg>] [--max-cost <eur>] [--strict-warnings] [--human]`
 *   runs `AecVerificationGate` (5 checks on a building, 3 on a site).
 * - `<model.ifc> [--strict-warnings] [--human]`
 *   validates an IFC4 STEP file via `aec.inspect_ifc` (`materia.bim.IfcReader`).
 *
 * Returns `Ok(output)` (exit 0) when every check passes, and `Err(output)` (exit 1) carrying the structured
 * JSON report when any check or budget gate fails.
 */
class ProjectVerifyCliHandler {
  /** Flags that only the project gate can honour. Ignoring one would pass a limit that was never checked. */
  static final projectOnlyFlags:ReadonlyArray<String> = ["variant", "sweep-samples", "floor-z", "max-cycle-time"];
  /** Flags that do not apply to pure-data `.ifc` validation. */
  static final ifcRejectedFlags:ReadonlyArray<String> = [
    "variant",
    "sweep-samples",
    "floor-z",
    "max-cycle-time",
    "max-mass",
    "max-cost",
    "catalog",
    "skip-geometry"
  ];

  public static function execute(rawArgs:Array<String>, ?catalog:ExtensionCatalog):Result<String, String> {
    final parsed = parseArgs(rawArgs);
    if (parsed.positional.length == 0) {
      return Err("verify requires a .project.hxon, .assembly.hxon, .ifc, .site.hxon, or building .hxon path");
    }
    final path = parsed.positional[0];
    final lower = path.toLowerCase();
    if (lower.endsWith(".project.hxon") || lower.endsWith(".assembly.hxon"))
      return verifyProject(path, parsed, catalog);
    if (lower.endsWith(".ifc")) return verifyIfc(path, parsed, catalog);
    if (isAecDocument(path)) return verifyAec(path, parsed, catalog);
    return Err('Unsupported file type for verify: "$path" '
      + '(expected .project.hxon, .assembly.hxon, .ifc, .site.hxon, or building .hxon)');
  }

  static function verifyIfc(path:String, parsed:VerifyArgs, ?catalog:ExtensionCatalog):Result<String, String> {
    final flags = parsed.flags;
    for (name in ifcRejectedFlags) {
      if (flags.exists(name)) return Err('--$name does not apply to an IFC file');
    }
    if (parsed.params.length > 0) return Err("--param does not apply to an IFC file");
    final strict = flags.exists("strict-warnings") && flags.get("strict-warnings") != "false";

    final session = McpSession(catalog:);
    defer session.dispose();

    final res = try session.aec.inspectIfc(AecInspectIfcRequest(path, null, strict)).mapErr(e -> e.toString());
    final out = flags.exists("human") ? IfcCliHandler.formatIfcHuman(path, res) : IfcCliHandler.ifcJson(path, res);
    return res.ok ? Ok(out) : Err(out);
  }

  /**
   * Whether `path` is a building, a site or a variant of one. A `.hxon` file that cannot be read or parsed counts
   * as one, so that the gate reports why.
   */
  static function isAecDocument(path:String):Bool {
    final lower = path.toLowerCase();
    if (lower.endsWith(".site.hxon")) return true;
    if (!lower.endsWith(".hxon")) return false;
    final document = Files.readText(HxonInput.absolutePath(path)).mapErr(e -> e.describe())
      .andThen(text -> Document.parse(text).mapErr(e -> '$e'));
    return switch document {
      case Err(_): true;
      case Ok(doc): doc.roots.any(root -> switch root.kind.toLowerCase() {
          case "building" | "site" | "variant": true;
          default: false;
        });
    };
  }

  static function verifyAec(path:String, parsed:VerifyArgs, ?catalog:ExtensionCatalog):Result<String, String> {
    final flags = parsed.flags;
    for (name in projectOnlyFlags) {
      if (flags.exists(name)) return Err('--$name does not apply to a building or site');
    }
    if (parsed.params.length > 0) return Err("--param does not apply to a building or site");
    final maxCost = try parseOptionalNonNegativeFloat(flags.get("max-cost"), "--max-cost");
    final maxSteel = try parseOptionalNonNegativeFloat(flags.get("max-mass"), "--max-mass");
    final strict = flags.exists("strict-warnings") && flags.get("strict-warnings") != "false";

    final session = McpSession(catalog:);
    defer session.dispose();

    final request = AecVerifyRequest(path, catalog_path: flags.get("catalog"), max_cost: maxCost,
      max_steel_kg: maxSteel, strict_warnings: strict);
    final result = try session.aec.verify(request).mapErr(e -> e.toString());
    final out = flags.exists("human") ? AecVerificationGate.formatHuman(result) : Json.encode(result);
    return result.passed ? Ok(out) : Err(out);
  }

  static function verifyProject(path:String, parsed:VerifyArgs, ?catalog:ExtensionCatalog):Result<String, String> {
    final flags = parsed.flags;

    final variant = flags.get("variant");
    final paramList = parsed.params.length > 0 ? try BlueprintCommandHandler.parseCliParams(parsed.params) : null;
    final skipGeometry = flags.exists("skip-geometry") && flags.get("skip-geometry") != "false";

    final sweepSamples = try parseOptionalPositiveInt(flags.get("sweep-samples"), "--sweep-samples");
    final floorZ = try parseOptionalFloat(flags.get("floor-z"), "--floor-z");
    final maxCycleTime = try parseOptionalNonNegativeFloat(flags.get("max-cycle-time"), "--max-cycle-time");
    final maxMass = try parseOptionalNonNegativeFloat(flags.get("max-mass"), "--max-mass");
    final maxCost = try parseOptionalNonNegativeFloat(flags.get("max-cost"), "--max-cost");

    final session = McpSession(catalog:);
    defer session.dispose();

    final request = ProjectVerifyRequest(path, variant, paramList, skipGeometry, sweepSamples, floorZ, maxCycleTime,
      maxMass, maxCost);
    final result = try session.verifier.verify(request).mapErr(e -> e.toString());
    final out = flags.exists("human") ? ProjectVerificationGate.formatHuman(result) : Json.encode(result);
    return result.passed ? Ok(out) : Err(out);
  }

  static function parseOptionalPositiveInt(raw:Null<String>, flagName:String):Result<Null<Int>, String> {
    if (raw == null) return Ok(null);
    return switch Int.parse(raw) {
      case Ok(n) if (n >= 1): Ok(n);
      default: Err('Invalid $flagName "$raw" (expected positive integer)');
    };
  }

  static function parseOptionalFloat(raw:Null<String>, flagName:String):Result<Null<Float>, String> {
    if (raw == null) return Ok(null);
    return switch Float.parse(raw) {
      case Ok(v) if (Math.isFinite(v)): Ok(v);
      default: Err('Invalid $flagName "$raw" (expected finite number)');
    };
  }

  static function parseOptionalNonNegativeFloat(raw:Null<String>, flagName:String):Result<Null<Float>, String> {
    if (raw == null) return Ok(null);
    return switch Float.parse(raw) {
      case Ok(v) if (Math.isFinite(v) && v >= 0.0): Ok(v);
      default: Err('Invalid $flagName "$raw" (expected non-negative finite number)');
    };
  }

  static function parseArgs(args:Array<String>):VerifyArgs {
    final positional:Array<String> = [];
    final flags = Map<String, String>();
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
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--") && !isBooleanFlag(key)) {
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

  static function isBooleanFlag(key:String):Bool {
    return key == "skip-geometry" || key == "human" || key == "json" || key == "strict-warnings";
  }
}
