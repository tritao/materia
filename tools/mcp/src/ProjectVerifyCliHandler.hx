import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.ExtensionCatalog;
import componentkit.commands.ProjectVerificationGate;
import componentkit.commands.ProjectVerificationGate.ProjectVerifyRequest;
import std.json.Json;

/**
 * Direct headless CLI handler for `materia verify <project|assembly> [--variant <id>]
 * [--param k=v ...] [--skip-geometry] [--sweep-samples <n>] [--floor-z <mm>]
 * [--max-cycle-time <s>] [--max-mass <kg>] [--max-cost <usd>] [--human]`.
 *
 * Returns `Ok(output)` (exit 0) when all 5 engineering checks pass, and `Err(output)` (exit 1)
 * carrying the structured JSON report when any check or budget gate fails.
 */
class ProjectVerifyCliHandler {
  public static function execute(rawArgs:Array<String>, ?catalog:ExtensionCatalog):Result<String, String> {
    final parsed = parseArgs(rawArgs);
    if (parsed.positional.length == 0) {
      return Err("verify requires a .project.hxon or .assembly.hxon path");
    }
    final path = parsed.positional[0];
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

  static function parseArgs(args:Array<String>):{
    positional:Array<String>,
    flags:Map<String, String>,
    params:Array<String>
  } {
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
    return key == "skip-geometry" || key == "human" || key == "json";
  }
}
