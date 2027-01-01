package materia.project.authoring;

import materia.component.TypeFamily;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.text.Format;
import std.text.StringBuilder;

/** Shared HXON AST and document edit utilities for the assembly editors. */
internal class ComponentAssemblyEditHelpers {
  internal static final POSE_FIELDS:ReadonlyArray<String> = ["x", "y", "z", "yaw", "pitch", "roll"];

  internal static function removeFieldCleanly(doc:Document, field:std.document.Field):Result<Document, String> {
    final text = doc.source;
    final bytes = text.utf8Bytes();
    final len = bytes.length;

    // Scan backward to start of line over spaces/tabs only.
    var lineStart = field.keyStart;
    while (lineStart > 0 && (bytes.get(lineStart - 1) == 32 || bytes.get(lineStart - 1) == 9)) lineStart--;
    final atLineStart = lineStart == 0 || bytes.get(lineStart - 1) == 10 || bytes.get(lineStart - 1) == 13;

    // Scan forward to end of line over spaces/tabs only.
    var lineEnd = field.end;
    while (lineEnd < len && (bytes.get(lineEnd) == 32 || bytes.get(lineEnd) == 9)) lineEnd++;
    var atLineEnd = false;
    if (lineEnd == len) {
      atLineEnd = true;
    } else if (bytes.get(lineEnd) == 10) {
      lineEnd++;
      atLineEnd = true;
    } else if (bytes.get(lineEnd) == 13) {
      lineEnd++;
      if (lineEnd < len && bytes.get(lineEnd) == 10) lineEnd++;
      atLineEnd = true;
    }

    if (atLineStart && atLineEnd) {
      final before = text.slice(text.startIndex(), bytes.textIndex(lineStart));
      final after = text.slice(bytes.textIndex(lineEnd));
      return switch doc.withSource(before + after) {
        case Ok(next): Ok(next);
        case Err(problem): Err(problem.describe(doc.source));
      };
    }

    return switch doc.removeField(field) {
      case Ok(next): Ok(next);
      case Err(problem): Err(problem.describe(doc.source));
    };
  }

  internal static function parseLengthMm(text:String):Result<Float, String> {
    final trimmed = text.trim();
    if (trimmed == "") return Err("Length must not be empty");
    final bytes = trimmed.utf8Bytes();
    var suffixStart = bytes.length;
    while (suffixStart > 0) {
      final c = bytes.get(suffixStart - 1);
      final isLetter = (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code);
      if (!isLetter) break;
      suffixStart--;
    }
    final split = bytes.textIndex(suffixStart);
    final numPart = trimmed.slice(trimmed.startIndex(), split).trim();
    final unitPart = trimmed.slice(split).trim();
    final numeric = switch Float.parse(numPart) {
      case Ok(n) if (Math.isFinite(n)): n;
      default: return Err('Invalid length "$text"');
    };
    final factor = switch unitPart {
      case "", "mm": 1.0;
      case "cm": 10.0;
      case "m": 1000.0;
      case "in": 25.4;
      case "ft": 304.8;
      default: return Err('Unsupported length unit "$unitPart" in "$text"');
    };
    final mm = numeric * factor;
    if (!Math.isFinite(mm) || mm <= 0.0) return Err('Length "$text" must be positive');
    return Ok(mm);
  }

  internal static function encodeValue(value:Value):Result<String, String> {
    return switch value {
      case Text(s): Ok(Json.print(Text(s)));
      case Nil: Ok("null");
      case Boolean(b): Ok(b ? "true" : "false");
      case Number(n, dimension):
        if (!Math.isFinite(n)) return Err("Expected a finite number");
        final suffix = dimension == "" ? "" : ComponentAssembly.canonicalUnit(dimension);
        if (dimension != "" && suffix == null) return Err('Unknown unit dimension "$dimension"');
        Ok(formatNumber(n) + (suffix ?? ""));
      case List(items):
        final encoded:Array<String> = [];
        for (item in items) encoded.push(try encodeValue(item));
        Ok("[" + encoded.join(", ") + "]");
      case Record(fields):
        final keys = sortedKeys(fields);
        final parts:Array<String> = [];
        for (k in keys) {
          final v = fields.get(k);
          if (v != null) parts.push('$k = ${try encodeValue(v)}');
        }
        Ok("{ " + parts.join(", ") + " }");
    };
  }

  /**
   * Hierarchical block path callback compatible with both `Schema.validate` and `Document.restructure`.
   * Both traversals visit the root `assembly` block before its descendants, so seeing `assembly` populates
   * parent-qualified paths (`component.id_c1.set.shaft`, `variant.id_v1.set.power`, `param.span`) for every
   * block in that snapshot without collisions.
   */
  internal static function blockPaths():(Block) -> String {
    final cache = Map<Block, String>();
    return block -> {
      if (block.kind == "assembly") {
        cache.set(block, "assembly");
        final usedTop = Map<String, Bool>();
        for (child in block.children) {
          var prefix = topLevelPath(child);
          if (usedTop.exists(prefix)) prefix = prefix + "_dup_" + child.start;
          usedTop.set(prefix, true);
          cache.set(child, prefix);
          final usedGrand = Map<String, Bool>();
          for (grand in child.children) {
            final seg = grand.labels.length > 0 ? sanitizeIdent(grand.labels[0]) : ("at_" + grand.start);
            var gPath = prefix + "." + grand.kind + "." + seg;
            if (usedGrand.exists(gPath)) gPath = gPath + "_dup_" + grand.start;
            usedGrand.set(gPath, true);
            cache.set(grand, gPath);
          }
        }
        return "assembly";
      }
      return cache.get(block) ?? topLevelPath(block);
    };
  }

  internal static function topLevelPath(block:Block):String {
    return switch block.kind {
      case "assembly": "assembly";
      case "use", "param", "port":
        final name = block.labels.length > 0 ? sanitizeIdent(block.labels[0]) : ("at_" + block.start);
        block.kind + "." + name;
      case "variant", "component":
        if (block.id != null) block.kind + ".id_" + sanitizeIdent(block.id)
        else block.kind + "." + (block.labels.length > 0 ? sanitizeIdent(block.labels[0]) : ("at_" + block.start));
      case "mate":
        if (block.id != null) "mate.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "mate." + sanitizeIdent(block.labels[0])
        else "mate.at_" + block.start;
      case "couple":
        if (block.id != null) "couple.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "couple." + sanitizeIdent(block.labels[0])
        else "couple.at_" + block.start;
      case "connection":
        if (block.id != null) "connection.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "connection." + sanitizeIdent(block.labels[0])
        else "connection.at_" + block.start;
      case "bomItem":
        if (block.id != null) "bomItem.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "bomItem." + sanitizeIdent(block.labels[0])
        else "bomItem.at_" + block.start;
      case "pattern":
        if (block.id != null) "pattern.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "pattern." + sanitizeIdent(block.labels[0])
        else "pattern.at_" + block.start;
      default:
        block.kind + ".at_" + block.start;
    };
  }

  internal static function formatPortRef(instanceId:String, portName:String, role:String):Result<String, String> {
    final inst = instanceId.trim();
    final port = portName.trim();
    if (inst == "" || inst.contains("."))
      return Err('Invalid $role instance "$instanceId"');
    if (port == "" || (port.contains(".") && !AssemblyPortReferences.isFacePort(port)))
      return Err('Invalid $role port "$portName"');
    return Ok('$inst.$port');
  }

  internal static function referencesOccurrence(block:Block, fieldName:String, occurrenceId:String):Bool {
    final raw = literalStringField(block, fieldName);
    if (raw == null) return false;
    final parsed = ComponentAssemblyEval.splitPortRef(raw);
    return parsed != null && parsed.occId == occurrenceId;
  }

  internal static function findTopLevelByIdOrLabel(doc:Document, kind:String, id:String):Null<Block> {
    final byId = doc.byId(id);
    if (byId != null && byId.kind == kind) return byId;
    if (doc.roots.length != 1) return null;
    for (child in doc.roots[0].children) {
      if (child.kind == kind && child.id == null && child.labels.length == 1 && child.labels[0] == id) return child;
    }
    return null;
  }

  internal static function literalStringField(block:Block, key:String):Null<String> {
    return switch block.field(key)?.expression {
      case Text(s): s;
      case Reference(id): id;
      default: null;
    };
  }

  internal static function isLiteral(expr:Expression):Bool {
    if (TypeFamily.literal(expr)) return true;
    return switch expr {
      case Items(items): items.all(isLiteral);
      case Record(fields):
        var ok = true;
        for (v in fields) {
          if (!isLiteral(v)) {
            ok = false;
            break;
          }
        }
        ok;
      default: false;
    };
  }

  internal static function isValidBlockId(id:String):Bool {
    final bytes = id.utf8Bytes();
    if (bytes.length == 0 || bytes.length > 64) return false;
    final first = bytes.get(0);
    final firstOk = (first >= "0".code && first <= "9".code) || (first >= "a".code && first <= "z".code)
      || (first >= "A".code && first <= "Z".code);
    if (!firstOk) return false;
    for (i in 1...bytes.length) {
      final c = bytes.get(i);
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code || c == "-".code;
      if (!ok) return false;
    }
    return true;
  }

  internal static function sanitizeIdent(text:String):String {
    final out = StringBuilder();
    for (c in text.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code;
      out.appendChar(ok ? c : "_".code);
    }
    final result = out.toString();
    if (result == "") return "_";
    final first = result.codePointAt(result.startIndex());
    return (first >= "0".code && first <= "9".code) ? ("_" + result) : result;
  }

  internal static function freshAlias(componentId:String,
      existing:Map<String, {componentId:String, version:Null<String>}>):String {
    final slashParts = componentId.split("/");
    final lastSlash = slashParts[slashParts.length - 1];
    final dotParts = lastSlash.split(".");
    final base = sanitizeIdent(dotParts[dotParts.length - 1]);
    if (!existing.exists(base)) return base;
    var index = 2;
    while (existing.exists(base + "_" + index)) index++;
    return base + "_" + index;
  }

  internal static function freshId(doc:Document, prefix:String):String {
    var index = 1;
    while (doc.byId(prefix + Format.hex(index, 1).toLowerCase()) != null) index++;
    return prefix + Format.hex(index, 1).toLowerCase();
  }

  internal static function formatNumber(n:Float):String {
    final clean = n == 0.0 ? 0.0 : n;
    return '${clean}';
  }

  internal static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (k in map.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return keys;
  }
}
