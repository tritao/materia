package app.cad;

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

/**
 * Syntax-highlighting token index for `TextField` in Unicode codepoint coordinates.
 *
 * Completion, hover, go-to-definition, and cross-file `#id` / `import` intelligence are
 * provided by `std.schema.HxonAssist`.
 */
class HxonCodeIndex {
  public final source:String;
  public final schema:Null<Schema>;
  final tokens:Array<HxonCodeToken> = [];
  final blocks:Array<HxonCodeBlock> = [];
  final definitions:Map<String, HxonCodeBlock> = [];

  static final scan =
    Patterns.compile('\\s+|//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)|"(?:\\\\[\\s\\S]|[^"\\\\\\r\\n])*"?|#[A-Za-z0-9][A-Za-z0-9_-]*|[0-9]+(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|[A-Za-z_][A-Za-z_0-9]*|[\\s\\S]');

  /** With a `schema`, the quoted IDs in its reference fields are classified as references too. */
  public function new(source:String, ?schema:Schema) {
    this.source = source;
    this.schema = schema;
    final significant:Array<HxonCodeToken> = [];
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
          } else if (token.text != "defaults" && token.text != "import" && next?.kind != StringValue
            && next?.kind != Id && next?.text != "{") {
            token.kind = Symbol;
          }
        // After a block's kind or label it is the block's own ID, anywhere else a value that refers to a block.
        case Id:
          if (previous?.kind != Declaration && previous?.kind != StringValue) {
            token.kind = Reference;
            token.target = token.text.removePrefix("#");
          }
        case StringValue:
          final field = valueField(significant, i);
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
        } else {
          braces.push(null);
        }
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

  static function valueField(significant:Array<HxonCodeToken>, at:Int):Null<String> {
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

  /** Convert a Unicode codepoint offset in `source` to a UTF-8 byte offset. */
  public function byteOffset(offset:Int):Int return toByteOffset(source, offset);

  /** Convert a Unicode codepoint offset in `text` to a UTF-8 byte offset. */
  public static function toByteOffset(text:String, codepointOffset:Int):Int
    return bytesBefore(Bytes.ofString(text), codepointOffset);

  /** Convert a UTF-8 byte offset in `text` to a Unicode codepoint offset. */
  public static function toCodepointOffset(text:String, byteOffset:Int):Int {
    final bytes = Bytes.ofString(text);
    final limit = byteOffset < 0 ? 0 : byteOffset.min(bytes.length);
    var count = 0;
    for (i in 0...limit) {
      if ((bytes.get(i) & 192) != 128) count++;
    }
    return count;
  }

  static function bytesBefore(bytes:Bytes, offset:Int):Int {
    if (offset <= 0) return 0;
    var count = 0;
    for (i in 0...bytes.length) {
      if ((bytes.get(i) & 192) != 128 && count++ == offset) return i;
    }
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
      if (color != null) {
        ranges.push(new TextPaintRun(token.start.max(start), token.end.min(end),
          new haxeon.ui.TextStyle.TextPaint(color)));
      }
    }
    return ranges;
  }
}
