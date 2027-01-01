package materia.project.authoring;

import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssemblyInputs.AssemblyMateInput;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.document.Block;
import std.expression.Value;
import std.json.JsonValue;

/** Reads `mate` blocks: their units, axes, offsets, alignment and limits. */
internal class AssemblyMateReader {
  /** Evaluates every `mate` block, reporting the references, units and limits that do not hold. */
  public static function readMates(inputs:Array<AssemblyMateInput>, blocks:Array<Block>,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Array<AssemblyMate> {
    final mates:Array<AssemblyMate> = [];
    for (i in 0...inputs.length) {
      final mate = inputs[i];
      final block = blocks[i];
      final mateLabel = mate.header.labels.length > 0 ? mate.header.labels[0] : "";
      final ownerId = mate.header.id ?? (if (mateLabel.trim() != "") mateLabel else mate.to);
      AssemblyPortReferences.validatePortRef(mate.from, "mate", ownerId, block.start, resolvedById, unresolvedById,
        diagnostics);
      AssemblyPortReferences.validatePortRef(mate.to, "mate", ownerId, block.start, resolvedById, unresolvedById,
        diagnostics);
      final parsedAxis = parseMateAxis(mate.axis, ownerId, block.start, diagnostics);
      final mateAlign = parseMateAlign(mate.align, ownerId, block.start, diagnostics);
      final mateRoll = resolveMateNumber(mate.roll, "roll", "angle", ownerId, block.start, diagnostics) ?? 0.0;
      final parsedOffset = parseMateOffset(mate, ownerId, block.start, diagnostics);
      final normKind = mate.kind.trim().toLowerCase();
      final expectedDim:Null<String> = switch normKind {
        case "prismatic", "distance", "planar": "length";
        case "revolute", "continuous", "angle": "angle";
        default: null;
      };
      final minVal = resolveMateNumber(mate.min, "min", expectedDim, ownerId, block.start, diagnostics);
      final maxVal = resolveMateNumber(mate.max, "max", expectedDim, ownerId, block.start, diagnostics);
      final rawVal = resolveMateNumber(mate.value, "value", expectedDim, ownerId, block.start, diagnostics);
      final rawHome = resolveMateNumber(mate.home, "home", expectedDim, ownerId, block.start, diagnostics);
      final distanceVal = resolveMateNumber(mate.distance, "distance", "length", ownerId, block.start, diagnostics);
      final angleVal = resolveMateNumber(mate.angle, "angle", "angle", ownerId, block.start, diagnostics);
      final value = rawVal ?? 0.0;
      final home = rawHome ?? 0.0;
      final explicitAlign = mate.align != null && mate.align.trim() != "";
      final explicitValue = rawVal != null;
      if (normKind == "distance" && distanceVal != null && distanceVal < -1e-9) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
          'Mate "$ownerId" distance ($distanceVal) must be non-negative', Error, block.start));
      }

      if (minVal != null && maxVal != null && minVal > maxVal) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateLimits", ownerId,
          'Mate "$ownerId" has min ($minVal) > max ($maxVal)', Error, block.start));
      } else if (rawHome != null
        && ((minVal != null && home < minVal - 1e-9) || (maxVal != null && home > maxVal + 1e-9))) {
        final loStr = minVal != null ? '$minVal' : "-inf";
        final hiStr = maxVal != null ? '$maxVal' : "+inf";
        diagnostics.push(ComponentDiagnostic("assembly.mateHomeOutOfRange", ownerId,
          'Mate "$ownerId" home ($home) is outside limits [$loStr, $hiStr]', Warning, block.start));
      }
      mates.push(AssemblyMate(mate.header.id, mateLabel, mate.from, mate.to, mate.kind, block.start,
        parsedAxis.text, parsedAxis.x, parsedAxis.y, parsedAxis.z, minVal, maxVal, value, home, mateAlign, mateRoll,
        parsedOffset.x, parsedOffset.y, parsedOffset.z, distanceVal, angleVal, explicitAlign, explicitValue));
    }
    return mates;
  }

  public static function jsonNumber(raw:JsonValue):Null<{amount:Float, dim:String}> {
    return switch raw {
      case Number(n): {amount: n, dim: ""};
      case Integer(n): {amount: n.toFloat(), dim: ""};
      case Object(entries):
        var count = 0;
        for (_ in entries) count++;
        if (count != 2) return null;
        final amountVal = raw.field("amount");
        final dimVal = raw.field("dimension");
        if (amountVal == null || dimVal == null) return null;
        final amount:Null<Float> = switch amountVal {
          case Number(n): n;
          case Integer(n): n.toFloat();
          default: null;
        };
        final dim:Null<String> = switch dimVal {
          case Text(d): d;
          default: null;
        };
        amount == null || dim == null ? null : {amount: amount, dim: dim};
      default: null;
    };
  }

  public static function parseMateAlign(raw:Null<String>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):String {
    if (raw == null) return "coincident";
    final norm = raw.trim().toLowerCase();
    return switch norm {
      case "coincident": "coincident";
      case "face_to_face": "face_to_face";
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateAlign", ownerId,
          'Invalid mate align "$raw" (expected "coincident" or "face_to_face")', Error, offset));
        "coincident";
    };
  }

  public static function parseMateOffset(mate:AssemblyMateInput, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        x:Float,
        y:Float,
        z:Float
      } {
    var ox = 0.0;
    var oy = 0.0;
    var oz = 0.0;
    final raw = mate.offset;
    if (raw != null && !raw.match(JsonValue.Null)) {
      final scalar = jsonNumber(raw);
      if (scalar != null) {
        if (!Math.isFinite(scalar.amount)) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
            'Mate "$ownerId" offset must be finite', Error, offset));
        } else {
          if (scalar.dim != "" && scalar.dim != "length") {
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
              'Mate "$ownerId" field "offset" has incompatible unit dimension "${scalar.dim}" (expected "length")',
              Error, offset));
          }
          oz += scalar.amount;
        }
      } else {
        switch raw {
          case List(items) if (items.length == 3):
            final vals:Array<Float> = [];
            for (item in items) {
              final num = jsonNumber(item);
              if (num != null && Math.isFinite(num.amount)) {
                if (num.dim != "" && num.dim != "length") {
                  diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
                    'Mate "$ownerId" field "offset" component has incompatible unit dimension "${num.dim}" (expected "length")',
                    Error, offset));
                }
                vals.push(num.amount);
              }
            }
            if (vals.length != 3) {
              diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
                'Mate "$ownerId" offset 3-vector must contain 3 finite lengths', Error, offset));
            } else {
              ox += vals[0];
              oy += vals[1];
              oz += vals[2];
            }
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
              'Mate "$ownerId" offset must be a length (along +Z) or 3-vector [dx, dy, dz]', Error, offset));
        }
      }
    }
    final oxField = resolveMateNumber(mate.offsetX, "offsetX", "length", ownerId, offset, diagnostics);
    final oyField = resolveMateNumber(mate.offsetY, "offsetY", "length", ownerId, offset, diagnostics);
    final ozField = resolveMateNumber(mate.offsetZ, "offsetZ", "length", ownerId, offset, diagnostics);
    if (oxField != null) ox += oxField;
    if (oyField != null) oy += oyField;
    if (ozField != null) oz += ozField;
    return {x: ox, y: oy, z: oz};
  }

  public static function parseMateAxis(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        text:String,
        x:Float,
        y:Float,
        z:Float
      } {
    final fallback = {text: "z", x: 0.0, y: 0.0, z: 1.0};
    if (raw == null || raw.match(JsonValue.Null)) return fallback;
    return switch raw {
      case Text(text):
        final norm = text.trim().toLowerCase();
        switch norm {
          case "x", "+x": {text: "x", x: 1.0, y: 0.0, z: 0.0};
          case "-x": {text: "-x", x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {text: "y", x: 0.0, y: 1.0, z: 0.0};
          case "-y": {text: "-y", x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {text: "z", x: 0.0, y: 0.0, z: 1.0};
          case "-z": {text: "-z", x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
              'Invalid mate axis "$text" (expected "x", "y", "z", "-x", "-y", "-z", or 3-vector)', Error, offset));
            fallback;
        }
      case List(items) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          final num = jsonNumber(item);
          if (num != null && Math.isFinite(num.amount)) nums.push(num.amount);
        }
        if (nums.length != 3) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must contain 3 finite numbers', Error, offset));
          return fallback;
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        if (len <= 1e-9) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must be non-zero', Error, offset));
          return fallback;
        }
        final ux = nums[0] / len;
        final uy = nums[1] / len;
        final uz = nums[2] / len;
        {
          text: '[${ComponentAssemblyEditHelpers.formatNumber(ux)}, ${ComponentAssemblyEditHelpers.formatNumber(uy)}, ${ComponentAssemblyEditHelpers.formatNumber(uz)}]',
          x: ux,
          y: uy,
          z: uz
        };
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
          'Mate "$ownerId" axis must be an axis string ("x".."z") or 3-vector', Error, offset));
        fallback;
    };
  }

  public static function resolveMateNumber(raw:Null<JsonValue>, key:String, expectedDim:Null<String>, ownerId:String,
      offset:Int, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final num = jsonNumber(raw);
    if (num == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
        'Mate "$ownerId" field "$key" must be a number', Error, offset));
      return null;
    }
    if (!Math.isFinite(num.amount)) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
        'Mate "$ownerId" field "$key" must be a finite number', Error, offset));
      return null;
    }
    if (num.dim != "" && expectedDim != null && num.dim != expectedDim) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
        'Mate "$ownerId" field "$key" has incompatible unit dimension "${num.dim}" (expected "$expectedDim")', Error,
        offset));
    }
    return num.amount;
  }
}
