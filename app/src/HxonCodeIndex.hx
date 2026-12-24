package app;

import haxeon.ui.Color;
import haxeon.ui.TextStyle.TextPaintRun;
import materia.project.Patterns;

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
  public var end:Int;

  public function new(header:HxonCodeToken, parent:Null<HxonCodeBlock>, end:Int) {
    this.header = header;
    this.parent = parent;
    this.end = end;
  }

  public function description():String
    return header.text + (label == "" ? "" : " " + label) + (id == null ? "" : "  " + id.text);
}

/** A tolerant source index for an in-progress draft. Offsets match TextField's Unicode codepoint coordinates. */
class HxonCodeIndex {
  public final source:String;
  final tokens:Array<HxonCodeToken> = [];
  final blocks:Array<HxonCodeBlock> = [];
  final definitions:Map<String, HxonCodeBlock> = [];

  static final scan =
    Patterns.compile('\\s+|//[^\\r\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)|"(?:\\\\[\\s\\S]|[^"\\\\\\r\\n])*"?|#[A-Za-z0-9][A-Za-z0-9_-]*|[0-9]+(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|[A-Za-z_][A-Za-z_0-9]*|[\\s\\S]');

  public function new(source:String) {
    this.source = source;
    final significant:Array<HxonCodeToken> = [];
    var at = 0;
    for (match in scan.findAll(source)) {
      final text = match.value();
      if (text.trim() == "") {
        at += text.codePointCount();
        continue;
      }
      final first = text.charCodeAt(0);
      final previous = significant.length == 0 ? null : significant[significant.length - 1];
      final kind = if (text.startsWith("//") || text.startsWith("/*")) Comment;
      else if (first == 34) StringValue;
      else if (first == 35 && text.length > 1) Id;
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
            final target = significant[i + 2].text.substr(3);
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
            token.target = token.text.substr(1);
          }
        case StringValue:
          final owner = block == null ? null : block.header.text;
          if (i > 1 && previous?.text == "=" && referenceField(owner, significant[i - 2].text)) {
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
          final nextBlock = new HxonCodeBlock(significant[j], block, end) {id, label};
          blocks.push(nextBlock);
          block = nextBlock;
          if (id != null && !definitions.exists(id.text.substr(1)))
            definitions.set(id.text.substr(1), nextBlock);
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

  static function referenceField(kind:Null<String>, field:String):Bool
    return switch kind {
      case "Building": field == "exterior" || field == "partition";
      case "stair", "column": field == "base" || field == "top";
      case "beam": field == "level" || field == "start" || field == "end";
      case "space", "room",
        "polygonRoom": field == "floorFinish" || field == "ceilingAssembly" || field == "skirtingAssembly";
      case "level": field == "slabAssembly";
      case "deck": field == "surface";
      case "roof": field == "level" || field == "assembly";
      case "wall": field == "owner" || field == "neighbor" || field == "assembly";
      case "gable", "slope", "eave": field == "owner";
      case "partition": field == "assembly";
      case "lock": field == "room" || field == "target";
      case "align": field == "room" || field == "driver";
      case "viewport": field == "view";
      default: false;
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
