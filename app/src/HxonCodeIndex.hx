package app;

import haxeon.ui.Color;
import haxeon.ui.TextStyle.TextPaintRun;
import materia.project.Patterns;
import std.bytes.Bytes;
import std.schema.Schema;

enum HxonCodeTokenKind {
  Comment;
  StringValue;
  NumberValue;
  Unit;
  Declaration;
  Field;
  Id;
  Reference;
  Literal;
  Symbol;
}

class HxonCodeToken {
  public final text:String;
  public final start:Int;
  public final end:Int;
  public var kind:HxonCodeTokenKind;
  public var target:Null<String>;

  public function new(kind:HxonCodeTokenKind, text:String, start:Int) {
    this.kind = kind;
    this.text = text;
    this.start = start;
    this.end = start + text.codePointCount();
  }
}

class HxonCodeBlock {
  public final header:HxonCodeToken;
  public final parent:Null<HxonCodeBlock>;
  public var label:String = "";
  public var id:Null<HxonCodeToken>;
  /** The offset of the opening brace, and the one past the closing brace. */
  public final open:Int;
  public var end:Int;

  public function new(header:HxonCodeToken, parent:Null<HxonCodeBlock>, open:Int, end:Int) {
    this.header = header;
    this.parent = parent;
    this.open = open;
    this.end = end;
  }

  public function description():String
    return header.text + (label == "" ? "" : " " + label) + (id == null ? "" : "  " + id.text);
}

/** Where something can be written: a value of `field`, or a field or block of `block` when there is no field. */
struct HxonCodePlace {
  public final block:Null<HxonCodeBlock>;
  public final field:Null<String>;
  /** After `defaults`, where a kind follows. */
  public final defaults:Bool = false;
  /** The word, string or ID that is being written there. */
  public final typed:Null<HxonCodeToken>;
  /** Whether "=" follows it. */
  public final assigned:Bool;
}

/** A tolerant source index for an in-progress draft. Offsets match TextField's Unicode codepoint coordinates. */
class HxonCodeIndex {
  public final source:String;
  final schema:Null<Schema>;
  final tokens:Array<HxonCodeToken> = [];
  /** The tokens without the comments. */
  final significant:Array<HxonCodeToken> = [];
  final blocks:Array<HxonCodeBlock> = [];
  final definitions:Map<String, HxonCodeBlock> = [];

  static final scan =
    Patterns.compile('\\s+|//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)|"(?:\\\\[\\s\\S]|[^"\\\\\\r\\n])*"?|#[A-Za-z0-9][A-Za-z0-9_-]*|[0-9]+(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|[A-Za-z_][A-Za-z_0-9]*|[\\s\\S]');

  /** With a `schema`, the quoted IDs in its reference fields are references too. */
  public function new(source:String, ?schema:Schema) {
    this.source = source;
    this.schema = schema;
    var at = 0;
    for (match in scan.findAll(source)) {
      final text = match.value();
      if (text.trim() == "") {
        at += text.codePointCount();
        continue;
      }
      final first = text.codePointAt(text.startIndex());
      final previous = significant.length == 0 ? null : significant[significant.length - 1];
      final kind = if (text.startsWith("//") || text.startsWith("/*")) Comment;
      else if (first == 34) StringValue;
      else if (first == 35 && !text.indexAfter(text.startIndex()).equals(text.endIndex())) Id;
      else if (first >= 48 && first <= 57) NumberValue;
      else if (text == "true" || text == "false" || text == "null") Literal;
      else if ((first >= 65 && first <= 90) || (first >= 97 && first <= 122) || first == 95)
        previous?.kind == NumberValue && previous?.end == at ? Unit : Declaration;
      else Symbol;
      final token = new HxonCodeToken(kind, text, at);
      tokens.push(token);
      if (kind != Comment) significant.push(token);
      at = token.end;
    }

    final end = at + 1;
    final braces:Array<Null<HxonCodeBlock>> = [];
    var block:Null<HxonCodeBlock> = null;
    for (i in 0...significant.length) {
      final token = significant[i];
      final previous = i > 0 ? significant[i - 1] : null;
      final next = i + 1 < significant.length ? significant[i + 1] : null;
      switch token.kind {
        case Declaration:
          if (next?.text == "=") token.kind = Field;
          else if (i + 2 < significant.length && next?.text == "." && significant[i + 2].text.startsWith("id_")) {
            final target = significant[i + 2].text.removePrefix("id_");
            var j = i;
            while (j < significant.length) {
              significant[j].kind = Reference;
              significant[j].target = target;
              if (j + 2 >= significant.length || significant[j + 1].text != ".") break;
              significant[j + 1].kind = Reference;
              significant[j + 1].target = target;
              j += 2;
            }
          } else if (token.text != "defaults" && next?.kind != StringValue && next?.kind != Id && next?.text != "{") {
            token.kind = Symbol;
          }
        // After a block's kind or label it is the block's own ID, anywhere else a value that refers to a block.
        case Id:
          if (previous?.kind != Declaration && previous?.kind != StringValue) {
            token.kind = Reference;
            token.target = token.text.removePrefix("#");
          }
        case StringValue:
          final field = valueField(i);
          if (field != null && block != null && referenceField(block.header.text, field)) {
            final target = quoted(token.text);
            if (target != "") {
              token.kind = Reference;
              token.target = target;
            }
          }
        default:
      }
      if (token.text == "{") {
        var j = i - 1;
        final id = j >= 0 && significant[j].kind == Id ? significant[j--] : null;
        var label = "";
        while (j >= 0 && significant[j].kind == StringValue) label = quoted(significant[j--].text);
        // HXON records also use braces, but follow an operator, delimiter or assignment.
        if (j >= 0 && significant[j].kind == Declaration) {
          final nextBlock = new HxonCodeBlock(significant[j], block, token.start, end) {id, label};
          blocks.push(nextBlock);
          block = nextBlock;
          if (id != null) {
            final idName = id.text.removePrefix("#");
            if (!definitions.exists(idName)) definitions.set(idName, nextBlock);
          }
          braces.push(nextBlock);
        } else braces.push(null);
      } else if (token.text == "}" && braces.length > 0) {
        final closing = braces.pop();
        if (closing != null) {
          closing.end = token.end;
          block = closing.parent;
        }
      }
    }
  }

  static function quoted(value:String):String
    return switch std.json.Json.parse(value) {
      case Ok(Text(text)): text;
      default: "";
    }

  function referenceField(kind:String, field:String):Bool {
    final rule = schema?.fieldRule(kind, field);
    // A lock's target is text, since it can also be a wall that the building derives from its rooms.
    return rule != null && (Schema.referenceKind(rule.type) != null || (kind == "lock" && field == "target"));
  }

  /** The field whose value, or an item of whose list, starts at a token. */
  function valueField(at:Int):Null<String> {
    var i = at - 1;
    if (i >= 0 && (significant[i].text == "[" || significant[i].text == ",")) {
      var depth = 0;
      while (i >= 0) {
        final text = significant[i].text;
        if (text == "]" || text == ")" || text == "}") depth++;
        else if (text == "[" || text == "(" || text == "{") {
          if (depth == 0) break;
          depth--;
        }
        i--;
      }
      if (i < 0 || significant[i].text != "[") return null;
      i--;
    }
    return i > 0 && significant[i].text == "=" && significant[i - 1].kind == Field ? significant[i - 1].text : null;
  }

  public function definition(id:String):Null<HxonCodeBlock>
    return definitions.get(id);

  public function blockAt(offset:Int):Null<HxonCodeBlock> {
    var low = 0;
    var high = blocks.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (blocks[middle].header.start <= offset) low = middle + 1;
      else high = middle;
    }
    var block = low == 0 ? null : blocks[low - 1];
    while (block != null && offset >= block.end) block = block.parent;
    return block;
  }

  /** The block whose braces are around the offset. Its header is outside. */
  public function enclosing(offset:Int):Null<HxonCodeBlock> {
    var block = blockAt(offset);
    while (block != null && offset <= block.open) block = block.parent;
    return block;
  }

  /** Whether the block is a `defaults KIND` one. */
  public function isDefaults(block:HxonCodeBlock):Bool {
    final at = significantFrom(block.header.start);
    return at > 0 && significant[at - 1].text == "defaults";
  }

  public function identified():Map<String, HxonCodeBlock> return definitions;

  /** The names of the fields that a block sets. */
  public function fieldsOf(block:HxonCodeBlock):Array<String> {
    final names:Array<String> = [];
    var i = significantFrom(block.open);
    while (i < significant.length && significant[i].start < block.end) {
      final token = significant[i++];
      if (token.kind == Field && enclosing(token.start) == block) names.push(token.text);
    }
    return names;
  }

  /** The field whose literal value or list item is at the offset. */
  public function fieldAt(offset:Int):Null<String> {
    final at = significantFrom(offset);
    final token = at < significant.length && significant[at].start == offset ? at : at - 1;
    if (token < 0 || significant[token].end <= offset) return null;
    return valueField(significant[token].kind == Unit ? token - 1 : token);
  }

  /** What can be written at the caret, or null where nothing can, such as in a comment or after a complete value. */
  public function placeAt(offset:Int):Null<HxonCodePlace> {
    for (token in tokens) {
      if (token.start >= offset) break;
      if (token.kind == Comment && offset <= token.end) return null;
    }
    var at = significantFrom(offset);
    final before = at == 0 ? null : significant[at - 1];
    if (before != null && before.end >= offset && (before.kind == NumberValue || before.kind == Unit)) return null;
    final typed = before != null && before.end >= offset && writable(before) ? before : null;
    if (typed != null) at--;
    final block = enclosing(typed?.start ?? offset);
    final assigned = at + (typed == null ? 0 : 1) < significant.length
      && significant[at + (typed == null ? 0 : 1)].text == "=";
    final field = valueField(at);
    if (field != null) return new HxonCodePlace(block:, field:, typed:, assigned:);
    if (typed?.kind == StringValue || typed?.kind == Id || typed?.kind == Reference) return null;
    if (at > 0 && significant[at - 1].text == "defaults")
      return new HxonCodePlace(block: null, field: null, defaults: true, typed:, assigned:);
    if (block == null || !startsItem(at, block)) return null;
    return new HxonCodePlace(block:, field: null, typed:, assigned:);
  }

  static function writable(token:HxonCodeToken):Bool return switch token.kind {
    case StringValue, Declaration, Field, Id, Reference, Literal: true;
    case Symbol: token.text == "#" || token.text.toLowerCase() != token.text.toUpperCase();
    case Comment, NumberValue, Unit: false;
  }

  /** Whether a field or block can start at a token: everything before it in the block is complete. */
  function startsItem(at:Int, block:HxonCodeBlock):Bool {
    var i = at - 1, depth = 0;
    // An open list, call or record around the token.
    while (i >= 0 && significant[i].start > block.open) {
      final text = significant[i--].text;
      if (text == "]" || text == ")" || text == "}") depth++;
      else if ((text == "[" || text == "(" || text == "{") && depth-- == 0) return false;
    }
    i = at - 1;
    final last = significant[i];
    if (last.text == "{" || last.text == "}" || last.text == "]" || last.text == ")") return true;
    if (last.kind == Symbol && !writable(last)) return false;
    // After a kind and its labels, the braces are missing.
    while (i > 0 && (significant[i].kind == StringValue || significant[i].kind == Id)) i--;
    return significant[i].kind != Declaration && significant[i].kind != Field;
  }

  /** The first token, comments aside, that starts at or after the offset. */
  function significantFrom(offset:Int):Int {
    var low = 0;
    var high = significant.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (significant[middle].start < offset) low = middle + 1;
      else high = middle;
    }
    return low;
  }

  /** A parsed document counts bytes. */
  public function byteOffset(offset:Int):Int return bytesBefore(Bytes.ofString(source), offset);

  static function bytesBefore(bytes:Bytes, offset:Int):Int {
    var count = 0;
    for (i in 0...bytes.length) if ((bytes.get(i) & 192) != 128 && count++ == offset) return i;
    return bytes.length;
  }

  /** The codepoints of a text from `start` up to `end`. */
  public static function slice(text:String, start:Int, end:Int):String {
    final bytes = Bytes.ofString(text), from = bytesBefore(bytes, start);
    return bytes.getString(from, bytesBefore(bytes, end) - from);
  }

  function firstTokenEndingAfter(offset:Int):Int {
    var low = 0;
    var high = tokens.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (tokens[middle].end <= offset) low = middle + 1;
      else high = middle;
    }
    return low;
  }

  public function tokenAt(offset:Int):Null<HxonCodeToken> {
    final i = firstTokenEndingAfter(offset);
    return i < tokens.length && tokens[i].start <= offset ? tokens[i] : null;
  }

  static function blend(base:Color, tint:Color, weight:Float):Color
    return Color.rgba(tint.red, tint.green, tint.blue, weight).compositeOver(base);

  public function colors(start:Int, end:Int, foreground:Color, muted:Color, accent:Color):Array<TextPaintRun> {
    final ranges:Array<TextPaintRun> = [];
    var i = firstTokenEndingAfter(start);
    while (i < tokens.length && tokens[i].start < end) {
      final token = tokens[i++];
      final color = switch token.kind {
        case Comment: blend(foreground, muted, 0.88);
        case Declaration: blend(foreground, accent, 0.68);
        case Field: blend(foreground, accent, 0.25);
        case Id, Reference: blend(foreground, accent, 0.83);
        case StringValue: blend(foreground, Color.rgba(0.42, 0.62, 0.35, 1), 0.55);
        case NumberValue, Literal: blend(foreground, Color.rgba(0.7, 0.45, 0.30, 1), 0.54);
        case Unit: blend(foreground, muted, 0.6);
        case Symbol: null;
      }
      if (color != null) ranges.push(new TextPaintRun(token.start.max(start), token.end.min(end),
        new haxeon.ui.TextStyle.TextPaint(color)));
    }
    return ranges;
  }
}
