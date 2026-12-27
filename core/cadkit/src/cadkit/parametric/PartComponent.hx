package cadkit.parametric;

import componentkit.Blueprint.BlueprintPort;
import componentkit.ComponentDescriptor;
import componentkit.TypeFamily;
import projectkit.authoring.PurePartComponent;
import std.document.Block;
import std.document.StructureEdit;
import std.expression.Units;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.HxonPath;

typedef PartInterfaceParam = {
  final id:Null<String>;
  final name:String;
  final label:String;
  final blockKey:String;
}

typedef PartInterface = {
  final exportedParams:Array<PartInterfaceParam>;
  final exportedParamIds:Array<String>;
  final hasBasePort:Bool;
  final ports:Array<BlueprintPort>;
}

/**
 * Self-describing `.part.hxon` component loader implementing ADR-006.
 *
 * Delegates pure-data `.part.hxon` blueprint description to `projectkit.authoring.PurePartComponent`
 * and provides lossless interface reading/editing (`readInterface`, `setInterface`) and parameter
 * application (`applyParams`) for `BlueprintCompiler`.
 */
class PartComponent {
  /**
   * Read the self-describing component interface of a `.part.hxon` source string without running OCCT.
   *
   * Returns exported parameter descriptors/IDs, whether a `"base"` datum port exists, and all declared ports.
   */
  public static function readInterface(source:String):Result<PartInterface, String> {
    final ctx = Units.metricMm();
    final baseHxon = try DocumentHxonSchema.open(source, ctx);
    final basePart = baseHxon.value;

    final exportedParams:Array<PartInterfaceParam> = [];
    final exportedParamIds:Array<String> = [];
    final seenNames = new Map<String, Bool>();

    for (p in basePart.param) {
      if (!p.export) continue;
      final label = labelOf(p.header);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part exports duplicate parameter "$name"');
      seenNames.set(name, true);
      final blockKey = p.header.id ?? ("param." + name);
      exportedParams.push({
        id: p.header.id,
        name: name,
        label: label,
        blockKey: blockKey
      });
      exportedParamIds.push(blockKey);
    }

    final ports = try PurePartComponent.extractPorts(baseHxon.document.roots[0], baseHxon.model);
    final hasBasePort = ports.exists(port -> port.name == "base" && port.anchor.match(DatumFrame(_)));
    return Ok({
      exportedParams: exportedParams,
      exportedParamIds: exportedParamIds,
      hasBasePort: hasBasePort,
      ports: ports
    });
  }

  /**
   * Losslessly edit a `.part.hxon` document's self-describing interface (`export` flags on `param` blocks
   * and optional origin datum `port "base"`), preserving all comments, formulas, IDs, and formatting.
   */
  public static function setInterface(source:String, exportedParamIds:Array<String>,
      includeBasePort:Bool):Result<String, String> {
    final ctx = Units.metricMm();
    var current = try DocumentHxonSchema.open(source, ctx);

    final selectedKeys = new Map<String, Bool>();
    final selectedNames = new Map<String, Bool>();
    for (rawKey in exportedParamIds) {
      final trimmed = rawKey.trim();
      if (trimmed == "") return Err("Exported parameter ID must not be empty");
      var matchedKey:Null<String> = null;
      var matchedName:Null<String> = null;
      for (p in current.value.param) {
        final slug = HxonPath.slug(labelOf(p.header));
        final blockPath = "param." + slug;
        final blockKey = p.header.id ?? blockPath;
        if (trimmed == p.header.id || trimmed == blockPath || trimmed == slug) {
          matchedKey = blockKey;
          matchedName = slug;
          break;
        }
      }
      if (matchedKey == null || matchedName == null) return Err('Unknown part parameter "$rawKey"');
      if (!selectedKeys.exists(matchedKey)) {
        if (selectedNames.exists(matchedName))
          return Err('Part exports duplicate parameter "$matchedName"');
        selectedKeys.set(matchedKey, true);
        selectedNames.set(matchedName, true);
      }
    }

    final paramKeys = [for (p in current.value.param) p.header.id ?? ("param." + HxonPath.slug(labelOf(p.header)))];
    for (blockKey in paramKeys) {
      final wantExport = selectedKeys.exists(blockKey);
      final block = current.findBlock(blockKey);
      if (block == null) return Err('Unknown part parameter "$blockKey"');
      final exportField = block.field("export");
      if (wantExport) {
        final alreadyExported = current.value.param
          .exists(p -> (p.header.id ?? ("param." + HxonPath.slug(labelOf(p.header)))) == blockKey && p.export);
        if (!alreadyExported) {
          current = try current.setField(blockKey, "export", "true");
        }
      } else if (exportField != null) {
        current = try current.removeField(blockKey, "export");
      }
    }

    final basePorts:Array<Block> = [];
    for (p in current.value.port) {
      if (labelOf(p.header) == "base") {
        final key = p.header.id ?? ("port." + HxonPath.slug(labelOf(p.header)));
        final block = current.findBlock(key);
        if (block != null) basePorts.push(block);
      }
    }

    if (includeBasePort) {
      if (basePorts.length == 0) {
        var portId = "pt_base";
        var suffix = 1;
        while (current.blockById(portId) != null) {
          portId = "pt_base_" + suffix;
          suffix++;
        }
        final portSource = 'port "base" #$portId { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }';
        final root = current.document.roots[0];
        current = try current.restructure([StructureEdit.Insert(root, portSource)]);
      }
    } else if (basePorts.length > 0) {
      current = try current.restructure([for (block in basePorts) StructureEdit.Delete(block)]);
    }

    final nextSource = current.source;
    _ = try DocumentHxonSchema.open(nextSource, ctx);
    _ = try readInterface(nextSource);
    return Ok(nextSource);
  }

  /** Parse a `.part.hxon` source string into a neutral `ComponentDescriptor` without running OCCT. */
  public static function describe(documentId:String, source:String,
      version:String = "1.0.0"):Result<ComponentDescriptor, String> {
    return PurePartComponent.describe(documentId, source, version);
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
            if (current.model.resolve(blockPath + "." + fieldName) is Ok(Number(_, dim))) {
              dimension = dim;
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
