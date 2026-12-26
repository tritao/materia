package cadkit.parametric;

import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartFacet;
import cadkit.parametric.DocumentHxonSchema.HxonPartPinnedAsset;
import cadkit.parametric.DocumentHxonSchema.HxonPartPort;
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
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.HxonDocument;
import std.schema.HxonPath;

private typedef ExportedParam = {
  final name:String;
  final blockKey:String;
  final fieldName:String;
  final dimension:Null<String>;
  final defaultValue:Null<Value>;
}

/**
 * Self-describing `.part.hxon` component loader implementing ADR-006.
 *
 * Reads a `.part.hxon` directly (without any `.project.hxon` family block or MachineKit
 * dependency), extracts exported `param` blocks as `InputSpec`s, `port` blocks as
 * `DatumFrame` or `TopologyAnchor` `BlueprintPort`s, and `facet` blocks as `BlueprintFacet`s,
 * and constructs a kernel-free `ComponentDescriptor` producing pure-data `Blueprint`s.
 */
class PartComponent {
  /** Parse a `.part.hxon` source string into a neutral `ComponentDescriptor` without running OCCT. */
  public static function describe(documentId:String, source:String,
      version:String = "1.0.0"):Result<ComponentDescriptor, String> {
    final trimmedId = documentId.trim();
    if (trimmedId == "") return Err("PartComponent documentId must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('PartComponent "$trimmedId" version must not be empty');

    final ctx = Units.metricMm();
    final baseHxon = try DocumentHxonSchema.open(source, ctx);
    final basePart = baseHxon.value;

    final activeAssets = activePinnedAssets(basePart);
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

    for (p in basePart.param) {
      if (!p.export) continue;
      final label = labelOf(p.header);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part "$trimmedId" exports duplicate parameter "$name"');
      seenNames.set(name, true);

      final blockPath = "param." + name;
      final blockKey = p.header.id ?? blockPath;
      final block = baseHxon.findBlock(blockKey);
      final hasValueField = block != null && block.field("value") != null;
      final hasNumberField = block != null && block.field("number") != null;
      final fieldName = hasValueField ? "value" : (hasNumberField ? "number" : "value");

      var inputType = "Any";
      var defaultValue:Null<Value> = null;
      var unit:Null<String> = null;
      var dimension:Null<String> = null;

      if (hasValueField || hasNumberField) {
        final resolved = try baseHxon.model.resolve(blockPath + "." + fieldName);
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

      final hints = new ParameterHints(p.choices == null ? [] : p.choices.copy(), p.min, p.max, false);
      final spec = new InputSpec(name, inputType, defaultValue, unit, hints, p.description ?? "", defaultValue == null);
      inputSpecs.push(spec);
      exported.push({
        name: name,
        blockKey: blockKey,
        fieldName: fieldName,
        dimension: dimension,
        defaultValue: defaultValue
      });
    }

    // Validate ports eagerly so malformed port definitions fail at describe() time.
    _ = try extractPorts(basePart);

    final partLabel = basePart.header.labels.length > 0 ? basePart.header.labels[0] : trimmedId;
    final descriptor = new ComponentDescriptor(trimmedId, partLabel, trimmedVersion, sourceKind, inputSpecs, [],
      (resolved, _host) -> buildBlueprint(trimmedId, trimmedVersion, sourceKind, baseHxon, exported, resolved, ctx));
    return Ok(descriptor);
  }

  static function buildBlueprint(documentId:String, version:String, sourceKind:ComponentSourceKind,
      baseHxon:HxonDocument<HxonPart>, exported:Array<ExportedParam>, resolved:Map<String, Value>,
      ctx:Context):Result<Blueprint, String> {
    var current = baseHxon;
    final effectiveParams = new Map<String, Value>();
    final unitFn = (dim:String) -> Units.canonicalSuffix(ctx, dim);

    for (entry in exported) {
      final raw = resolved.get(entry.name);
      if (raw == null) continue;
      final coerced = coerceValue(raw, entry.dimension);
      effectiveParams.set(entry.name, coerced);
      if (entry.defaultValue == null || !valuesEqual(coerced, entry.defaultValue)) {
        final encoded = try TypeFamily.encode(coerced, unitFn);
        current = try current.setField(entry.blockKey, entry.fieldName, encoded);
      }
    }

    final part = current.value;
    final ports = try extractPorts(part);
    final facets = extractFacets(part);

    final body:BlueprintBody = switch sourceKind {
      case PinnedAsset:
        final assets = activePinnedAssets(part);
        if (assets.length != 1)
          return Err('Part "$documentId" expected 1 active pinnedAsset, found ${assets.length}');
        final asset = assets[0];
        BlueprintBody.PinnedAsset(asset.asset, asset.sha256.trim().toLowerCase(), asset.format);
      default:
        BlueprintBody.HxonPart(documentId, current.source, effectiveParams);
    };

    return Ok(new Blueprint(documentId, version, body, ports, facets, []));
  }

  /** Apply parameter overrides onto a `.part.hxon` source string (used by `BlueprintCompiler`). */
  @:allow(cadkit.parametric.BlueprintCompiler)
  static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    var hasAny = false;
    for (_ in params.keys()) {
      hasAny = true;
      break;
    }
    if (!hasAny) return Ok(source);

    final ctx = Units.metricMm();
    final unitFn = (dim:String) -> Units.canonicalSuffix(ctx, dim);
    var current = try DocumentHxonSchema.open(source, ctx);

    for (key => rawValue in params) {
      var matched:Null<{blockKey:String, fieldName:String, blockPath:String, dimension:Null<String>}> = null;
      for (p in current.value.param) {
        final slug = HxonPath.slug(labelOf(p.header));
        if (slug == key || p.header.id == key) {
          final blockPath = "param." + slug;
          final blockKey = p.header.id ?? blockPath;
          final block = current.findBlock(blockKey);
          final hasValueField = block != null && block.field("value") != null;
          final hasNumberField = block != null && block.field("number") != null;
          final fieldName = hasValueField ? "value" : (hasNumberField ? "number" : "value");
          var dimension:Null<String> = null;
          if (hasValueField || hasNumberField) {
            switch current.model.resolve(blockPath + "." + fieldName) {
              case Ok(Number(_, dim)): dimension = dim;
              default:
            }
          }
          matched = {blockKey: blockKey, fieldName: fieldName, blockPath: blockPath, dimension: dimension};
          break;
        }
      }
      if (matched == null) continue;
      final coerced = coerceValue(rawValue, matched.dimension);
      final existing = current.model.resolve(matched.blockPath + "." + matched.fieldName);
      final unchanged = switch existing {
        case Ok(val): valuesEqual(val, coerced);
        case Err(_): false;
      };
      if (!unchanged) {
        final encoded = try TypeFamily.encode(coerced, unitFn);
        current = try current.setField(matched.blockKey, matched.fieldName, encoded);
      }
    }
    return Ok(current.source);
  }

  static function activePinnedAssets(part:HxonPart):Array<HxonPartPinnedAsset>
    return [for (item in part.pinnedAsset) if (item.active) item];

  static function extractPorts(part:HxonPart):Result<Array<BlueprintPort>, String> {
    final result:Array<BlueprintPort> = [];
    final seen = new Map<String, Bool>();
    for (p in part.port) {
      final name = labelOf(p.header);
      if (seen.exists(name)) return Err('Duplicate port "$name"');
      seen.set(name, true);
      final built = try buildPort(name, p);
      result.push(built);
    }
    return Ok(result);
  }

  static function buildPort(name:String, p:HxonPartPort):Result<BlueprintPort, String> {
    return switch p.anchor {
      case "datum":
        final pose = try datumPose(name, p.x.value, p.y.value, p.z.value, p.axis, p.x_axis);
        Ok(BlueprintPort.datum(name, p.kind, pose));
      case "face", "edge", "axis":
        final selector = p.selector;
        if (selector == null || selector.trim() == "")
          return Err('Topology port "$name" requires a non-empty selector');
        final topoKind = switch p.anchor {
          case "face": TopologyKind.Face;
          case "edge": TopologyKind.Edge;
          default: TopologyKind.Axis;
        };
        Ok(BlueprintPort.topology(name, p.kind, p.feature ?? "", topoKind, selector.trim()));
      case other:
        Err('Port "$name" has unsupported anchor "$other"');
    };
  }

  static function datumPose(portName:String, ox:Float, oy:Float, oz:Float, axisList:Null<Array<Float>>,
      xAxisList:Null<Array<Float>>):Result<BlueprintPose, String> {
    final z = if (axisList == null) Vector.Z() else switch parseUnitVector(axisList, 'port "$portName" axis') {
      case Ok(v): v;
      case Err(e): return Err(e);
    };

    var x:Vector;
    if (xAxisList != null) {
      final rawX = switch parseUnitVector(xAxisList, 'port "$portName" x_axis') {
        case Ok(v): v;
        case Err(e): return Err(e);
      };
      final projected = rawX.subtract(z.scale(rawX.dot(z)));
      if (projected.length() < 1e-6)
        return Err('port "$portName" x_axis must not be parallel to axis');
      x = projected.normalized();
    } else if (axisList == null) {
      x = Vector.X();
    } else {
      final ax = Math.abs(z.x);
      final ay = Math.abs(z.y);
      final az = Math.abs(z.z);
      final seed = ax <= ay && ax <= az ? Vector.X() : (ay <= az ? Vector.Y() : Vector.Z());
      x = seed.subtract(z.scale(seed.dot(z))).normalized();
    }

    final y = z.cross(x).normalized();
    final pose = new BlueprintPose(ox, oy, oz, x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z);
    if (!pose.isValid()) return Err('port "$portName" produced an invalid datum frame');
    return Ok(pose);
  }

  static function parseUnitVector(values:Array<Float>, owner:String):Result<Vector, String> {
    if (values.length != 3) return Err('$owner requires exactly 3 components');
    for (v in values) if (!Math.isFinite(v)) return Err('$owner components must be finite');
    final vec = new Vector(values[0], values[1], values[2]);
    if (vec.length() < 1e-12) return Err('$owner must not be zero');
    return Ok(vec.normalized());
  }

  static function extractFacets(part:HxonPart):Array<BlueprintFacet> {
    final result:Array<BlueprintFacet> = [];
    for (f in part.facet) {
      result.push(buildFacet(f));
    }
    return result;
  }

  static function buildFacet(f:HxonPartFacet):BlueprintFacet {
    final kind = labelOf(f.header);
    final fields = new Map<String, Value>();
    if (f.value != null) fields.set("value", Text(f.value));
    if (f.key != null && f.text != null && f.number == null) {
      fields.set(f.key, Text(f.text));
    } else if (f.key != null && f.number != null && f.text == null) {
      fields.set(f.key, Number(f.number, ""));
    } else {
      if (f.key != null) fields.set("key", Text(f.key));
      if (f.text != null) fields.set("text", Text(f.text));
      if (f.number != null) fields.set("number", Number(f.number, ""));
    }
    return new BlueprintFacet(kind, fields);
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

  static function labelOf(header:BlockHeader):String
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
}
