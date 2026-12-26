package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintBody;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.Blueprint.TopologyKind;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDescriptor.ComponentSourceKind;
import componentkit.ComponentDescriptor.InputSpec;
import componentkit.TypeFamily;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;
import std.schema.Schema;

private typedef ExportedParam = {
  final name:String;
  final blockKey:String;
  final fieldName:String;
  final dimension:Null<String>;
  final defaultValue:Null<Value>;
}

private typedef PinnedAssetInfo = {
  final asset:String;
  final sha256:String;
  final format:String;
}

/**
 * Canonical pure-data (zero-OCCT, Wasm-GC safe) self-describing `.part.hxon` component loader
 * implementing ADR-006.
 *
 * Reads a `.part.hxon` document directly against `parametric.schema.hxon`, extracts exported
 * `param` blocks as `InputSpec`s, `port` blocks as `DatumFrame` or `TopologyAnchor`
 * `BlueprintPort`s, `facet` blocks as `BlueprintFacet`s, and active `pinnedAsset` blocks,
 * and constructs a kernel-free `ComponentDescriptor` producing pure-data `Blueprint`s.
 */
class PurePartComponent {
  static final partSchema = switch Schema.parse(Embed.text("../../../cadkit/schemas/parametric.schema.hxon")) {
    case Ok(s): s;
    case Err(e): throw new Exception('Invalid parametric.schema.hxon: $e');
  };

  /** Parse a `.part.hxon` source string into a neutral `ComponentDescriptor` without running OCCT. */
  public static function describe(documentId:String, source:String,
      version:String = "1.0.0"):Result<ComponentDescriptor, String> {
    final trimmedId = documentId.trim();
    if (trimmedId == "") return Err("PurePartComponent documentId must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('PurePartComponent "$trimmedId" version must not be empty');

    final ctx = Units.metricMm();
    final baseDoc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (baseDoc.roots.length != 1 || baseDoc.roots[0].kind != "part")
      return Err('Part "$trimmedId" expected one part root block');
    final model = try partSchema.validate(baseDoc, ctx, HxonPath.blockPath);
    final root = baseDoc.roots[0];
    final keys = evaluatorKeys(root);

    final activeAssets = activePinnedAssets(root, model, keys);
    if (activeAssets.length > 1)
      return Err('Part "$trimmedId" declares ${activeAssets.length} active pinnedAsset blocks (expected at most 1)');
    if (activeAssets.length == 1) {
      if (activeAssets[0].asset.trim() == "")
        return Err('Part "$trimmedId" pinnedAsset requires a non-empty asset path');
      if (activeAssets[0].sha256.trim() == "")
        return Err('Part "$trimmedId" pinnedAsset requires a non-empty sha256 digest');
    }
    final sourceKind = activeAssets.length == 1 ? ComponentSourceKind.PinnedAsset : ComponentSourceKind.HxonPart;

    final inputSpecs:Array<InputSpec> = [];
    final exported:Array<ExportedParam> = [];
    final seenNames = new Map<String, Bool>();

    for (block in root.children) {
      if (block.kind != "param") continue;
      final prefix = keys.get(block) ?? HxonPath.blockPath(block);
      final isExported = switch model.resolve(prefix + ".export") {
        case Ok(Boolean(b)): b;
        default: false;
      };
      if (!isExported) continue;

      final label = labelOf(block);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part "$trimmedId" exports duplicate parameter "$name"');
      seenNames.set(name, true);

      final blockKey = block.id ?? HxonPath.blockPath(block);
      final hasValue = block.field("value") != null;
      final hasNumber = block.field("number") != null;
      final fieldName = hasValue ? "value" : (hasNumber ? "number" : "value");

      var inputType = "Any";
      var defaultValue:Null<Value> = null;
      var unit:Null<String> = null;
      var dimension:Null<String> = null;

      if (hasValue || hasNumber) {
        final resolved = try model.resolve(prefix + "." + fieldName);
        switch resolved {
          case Number(amount, dim) if (dim != ""):
            inputType = "quantity:" + dim;
            defaultValue = Number(amount, dim);
            unit = Units.canonicalSuffix(ctx, dim);
            dimension = dim;
          case Number(amount, _):
            inputType = "Float";
            defaultValue = Number(amount, "");
            dimension = "";
          case Text(text):
            inputType = "String";
            defaultValue = Text(text);
          case Boolean(flag):
            inputType = "Bool";
            defaultValue = Boolean(flag);
          case Nil:
            inputType = "Any";
            defaultValue = null;
          default:
            return Err('Exported parameter "$name" in "$trimmedId" has unsupported value type');
        }
      }

      final choices = resolveStringList(model, block, prefix, "choices") ?? [];
      final minVal = resolveOptionalFloat(model, block, prefix, "min");
      final maxVal = resolveOptionalFloat(model, block, prefix, "max");
      final descText = resolveOptionalString(model, block, prefix, "description") ?? "";
      final hints = new ParameterHints(choices, minVal, maxVal, false);
      inputSpecs.push(new InputSpec(name, inputType, defaultValue, unit, hints, descText, defaultValue == null));
      exported.push({
        name: name,
        blockKey: blockKey,
        fieldName: fieldName,
        dimension: dimension,
        defaultValue: defaultValue
      });
    }

    // Validate ports eagerly so malformed port definitions fail at describe() time.
    _ = try extractPorts(root, model);

    final partLabel = root.labels.length > 0 ? root.labels[0] : trimmedId;
    final descriptor = new ComponentDescriptor(trimmedId, partLabel, trimmedVersion, sourceKind, inputSpecs, [],
      (resolved, _host) -> buildBlueprint(trimmedId, trimmedVersion, sourceKind, baseDoc, exported, resolved, ctx));
    return Ok(descriptor);
  }

  /** Extract and validate all `port` blocks on a validated `part` root block. */
  public static function extractPorts(root:Block, model:Evaluator):Result<Array<BlueprintPort>, String> {
    final keys = evaluatorKeys(root);
    final result:Array<BlueprintPort> = [];
    final seen = new Map<String, Bool>();
    for (block in root.children) {
      if (block.kind != "port") continue;
      final name = labelOf(block);
      if (seen.exists(name)) return Err('Duplicate port "$name"');
      seen.set(name, true);
      final prefix = keys.get(block) ?? HxonPath.blockPath(block);
      final kind = resolveOptionalString(model, block, prefix, "kind") ?? "cadkit.frame";
      final anchor = resolveOptionalString(model, block, prefix, "anchor") ?? "datum";
      switch anchor {
        case "datum":
          final ox = resolveFloatDefault(model, prefix + ".x", 0.0);
          final oy = resolveFloatDefault(model, prefix + ".y", 0.0);
          final oz = resolveFloatDefault(model, prefix + ".z", 0.0);
          final axis = resolveFloatList(model, block, prefix, "axis");
          final xAxis = resolveFloatList(model, block, prefix, "x_axis");
          final pose = try datumPose(name, ox, oy, oz, axis, xAxis);
          result.push(BlueprintPort.datum(name, kind, pose));
        case "face", "edge", "axis":
          final selector = resolveOptionalString(model, block, prefix, "selector");
          if (selector == null || selector.trim() == "")
            return Err('Topology port "$name" requires a non-empty selector');
          final feature = resolveOptionalString(model, block, prefix, "feature") ?? "";
          final topoKind = switch anchor {
            case "face": TopologyKind.Face;
            case "edge": TopologyKind.Edge;
            default: TopologyKind.Axis;
          };
          result.push(BlueprintPort.topology(name, kind, feature, topoKind, selector.trim()));
        default:
          return Err('Port "$name" has unsupported anchor "$anchor"');
      }
    }
    return Ok(result);
  }

  static function buildBlueprint(documentId:String, version:String, sourceKind:ComponentSourceKind, baseDoc:Document,
      exported:Array<ExportedParam>, resolved:Map<String, Value>, ctx:Context):Result<Blueprint, String> {
    var currentDoc = baseDoc;
    final effectiveParams = new Map<String, Value>();
    final unitFn = (dim:String) -> Units.canonicalSuffix(ctx, dim);

    for (entry in exported) {
      final raw = resolved.get(entry.name);
      if (raw == null) continue;
      final coerced = coerceValue(raw, entry.dimension);
      effectiveParams.set(entry.name, coerced);
      if (entry.defaultValue == null || !valuesEqual(coerced, entry.defaultValue)) {
        final encoded = try TypeFamily.encode(coerced, unitFn);
        final block = findBlock(currentDoc, entry.blockKey);
        if (block == null) return Err('Unknown param block "${entry.blockKey}" in "$documentId"');
        currentDoc = switch currentDoc.setField(block, entry.fieldName, encoded) {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(currentDoc.source));
        };
      }
    }

    final model = try partSchema.validate(currentDoc, ctx, HxonPath.blockPath);
    final root = currentDoc.roots[0];
    final keys = evaluatorKeys(root);
    final ports = try extractPorts(root, model);
    final facets = extractFacets(root, model, keys);

    final body:BlueprintBody = switch sourceKind {
      case PinnedAsset:
        final assets = activePinnedAssets(root, model, keys);
        if (assets.length != 1)
          return Err('Part "$documentId" expected 1 active pinnedAsset, found ${assets.length}');
        final asset = assets[0];
        BlueprintBody.PinnedAsset(asset.asset, asset.sha256.trim().toLowerCase(), asset.format);
      default:
        BlueprintBody.HxonPart(documentId, currentDoc.source, effectiveParams);
    };

    return Ok(new Blueprint(documentId, version, body, ports, facets, []));
  }

  static function activePinnedAssets(root:Block, model:Evaluator, keys:Map<Block, String>):Array<PinnedAssetInfo> {
    final result:Array<PinnedAssetInfo> = [];
    for (block in root.children) {
      if (block.kind != "pinnedAsset") continue;
      final prefix = keys.get(block) ?? HxonPath.blockPath(block);
      final isActive = switch model.resolve(prefix + ".active") {
        case Ok(Boolean(b)): b;
        default: true;
      };
      if (!isActive) continue;
      final asset = resolveOptionalString(model, block, prefix, "asset") ?? "";
      final sha256 = resolveOptionalString(model, block, prefix, "sha256") ?? "";
      final format = resolveOptionalString(model, block, prefix, "format") ?? "step";
      result.push({asset: asset, sha256: sha256, format: format});
    }
    return result;
  }

  static function findBlock(doc:Document, key:String):Null<Block> {
    final byId = doc.byId(key);
    if (byId != null) return byId;
    for (child in doc.roots[0].children) {
      if (HxonPath.blockPath(child) == key) return child;
    }
    return null;
  }

  static function extractFacets(root:Block, model:Evaluator, keys:Map<Block, String>):Array<BlueprintFacet> {
    final result:Array<BlueprintFacet> = [];
    for (block in root.children) {
      if (block.kind != "facet") continue;
      final kind = labelOf(block);
      final prefix = keys.get(block) ?? HxonPath.blockPath(block);
      final valStr = resolveOptionalString(model, block, prefix, "value");
      final keyStr = resolveOptionalString(model, block, prefix, "key");
      final textStr = resolveOptionalString(model, block, prefix, "text");
      final numVal = resolveOptionalFloat(model, block, prefix, "number");
      final fields = new Map<String, Value>();
      if (valStr != null) fields.set("value", Text(valStr));
      if (keyStr != null && textStr != null && numVal == null) {
        fields.set(keyStr, Text(textStr));
      } else if (keyStr != null && numVal != null && textStr == null) {
        fields.set(keyStr, Number(numVal, ""));
      } else {
        if (keyStr != null) fields.set("key", Text(keyStr));
        if (textStr != null) fields.set("text", Text(textStr));
        if (numVal != null) fields.set("number", Number(numVal, ""));
      }
      result.push(new BlueprintFacet(kind, fields));
    }
    return result;
  }

  static function datumPose(portName:String, ox:Float, oy:Float, oz:Float, axisList:Null<Array<Float>>,
      xAxisList:Null<Array<Float>>):Result<BlueprintPose, String> {
    final z = axisList == null ? [0.0, 0.0, 1.0] : try parseUnitVec(axisList, 'port "$portName" axis');
    var x:Array<Float>;
    if (xAxisList != null) {
      final rawX = try parseUnitVec(xAxisList, 'port "$portName" x_axis');
      final d = dot3(rawX, z);
      final proj = [rawX[0] - z[0] * d, rawX[1] - z[1] * d, rawX[2] - z[2] * d];
      final len = len3(proj);
      if (len < 1e-6) return Err('port "$portName" x_axis must not be parallel to axis');
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    } else if (axisList == null) {
      x = [1.0, 0.0, 0.0];
    } else {
      final ax = Math.abs(z[0]);
      final ay = Math.abs(z[1]);
      final az = Math.abs(z[2]);
      final seed = ax <= ay && ax <= az ? [1.0, 0.0, 0.0] : (ay <= az ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0]);
      final d = dot3(seed, z);
      final proj = [seed[0] - z[0] * d, seed[1] - z[1] * d, seed[2] - z[2] * d];
      final len = len3(proj);
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    }
    final rawY = cross3(z, x);
    final yLen = len3(rawY);
    final y = [rawY[0] / yLen, rawY[1] / yLen, rawY[2] / yLen];
    final pose = new BlueprintPose(ox, oy, oz, x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]);
    if (!pose.isValid()) return Err('port "$portName" produced an invalid datum frame');
    return Ok(pose);
  }

  static function parseUnitVec(values:Array<Float>, owner:String):Result<Array<Float>, String> {
    if (values.length != 3) return Err('$owner requires exactly 3 components');
    for (v in values) if (!Math.isFinite(v)) return Err('$owner components must be finite');
    final len = len3(values);
    if (len < 1e-12) return Err('$owner must not be zero');
    return Ok([values[0] / len, values[1] / len, values[2] / len]);
  }

  static function dot3(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function len3(v:Array<Float>):Float return Math.sqrt(dot3(v, v));

  static function cross3(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

  static function resolveOptionalString(model:Evaluator, block:Block, prefix:String, key:String):Null<String> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function resolveOptionalFloat(model:Evaluator, block:Block, prefix:String, key:String):Null<Float> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Number(n, _)): n;
      default: null;
    };
  }

  static function resolveFloatDefault(model:Evaluator, key:String, fallback:Float):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: fallback;
    };
  }

  static function resolveStringList(model:Evaluator, block:Block, prefix:String, key:String):Null<Array<String>> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(List(items)):
        final out:Array<String> = [];
        for (item in items) if (item is Text(s)) out.push(s);
        out;
      default: null;
    };
  }

  static function resolveFloatList(model:Evaluator, block:Block, prefix:String, key:String):Null<Array<Float>> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(List(items)):
        final out:Array<Float> = [];
        for (item in items) if (item is Number(n, _)) out.push(n);
        out;
      default: null;
    };
  }

  static function coerceValue(value:Value, expectedDimension:Null<String>):Value {
    if (expectedDimension == null || expectedDimension == "") return value;
    return switch value {
      case Number(amount, ""): Number(amount, expectedDimension);
      default: value;
    };
  }

  static function valuesEqual(a:Value, b:Value):Bool {
    return switch [a, b] {
      case [Number(va, da), Number(vb, db)]: da == db && Math.abs(va - vb) <= 1e-12;
      case [Text(sa), Text(sb)]: sa == sb;
      case [Boolean(ba), Boolean(bb)]: ba == bb;
      case [Nil, Nil]: true;
      default: false;
    };
  }

  static function evaluatorKeys(root:Block):Map<Block, String> {
    final nodes = [root];
    final prefixes:Array<String> = [];
    final sharing = new Map<String, Int>();
    var index = 0;
    while (index < nodes.length) {
      final node = nodes[index++];
      final prefix = HxonPath.blockPath(node);
      prefixes.push(prefix);
      sharing.set(prefix, (sharing.get(prefix) ?? 0) + 1);
      for (child in node.children) nodes.push(child);
    }
    final keys = new Map<Block, String>();
    final order = new Map<String, Int>();
    for (i in 0...nodes.length) {
      final prefix = prefixes[i];
      if (sharing.get(prefix) == 1) {
        keys.set(nodes[i], prefix);
      } else {
        final place = (order.get(prefix) ?? 0) + 1;
        order.set(prefix, place);
        keys.set(nodes[i], '$prefix~$place');
      }
    }
    return keys;
  }

  static function labelOf(block:Block):String
    return block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
}
