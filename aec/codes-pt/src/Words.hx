package codes.pt;

import drawingkit.Sheet;
import drawingkit.Sheet.Mark;

/** Puts the texts of a drawing into Portuguese. Words it does not know stay as they are and are collected. */
class Words {
  final known:Map<String, String> = [];
  public final missing:Array<String> = [];

  public function new() {
    for (line in Embed.text("../data/words.tsv").split("\n")) {
      final pair = line.trim().split("\t");
      if (pair.length == 2) known.set(pair[0], pair[1]);
    }
  }

  public function add(text:String, other:String):Void known.set(text, other);

  public function translate(sheet:Sheet):Void {
    marks(sheet.marks);
    for (view in sheet.views) marks(view.marks);
  }

  function marks(list:Array<Mark>):Void {
    for (i in 0...list.length) switch list[i] {
      case Label(x, y, text, size, ink):
        final other = this.text(text);
        list[i] = Label(x, y, other, fit(size, text, other), ink);
      case VerticalLabel(x, y, text, size, ink):
        final other = this.text(text);
        list[i] = VerticalLabel(x, y, other, fit(size, text, other), ink);
      default:
    }
  }

  /** Longer words shrink to the room the original had. */
  static function fit(size:Float, text:String, other:String):Float
    return other.length <= text.length ? size : Math.max(1.6, size * text.length / other.length);

  public function text(source:String):String {
    final whole = known.get(source);
    if (whole != null) return whole;
    // A name with a thickness, a type mark, a count or a group letter.
    for (mark in [" · ", " #", " ("]) {
      final at = source.lastIndexOf(mark);
      if (at <= 0) continue;
      final name = known.get(source.substr(0, at));
      if (name != null) return name + source.substr(at);
    }
    if (source.length > 2 && source.charAt(source.length - 2) == " ") {
      final name = known.get(source.substr(0, source.length - 2));
      if (name != null) return name + source.substr(source.length - 2);
    }
    // Product names and codes hold no word to translate.
    if (word(source) && !missing.contains(source)) missing.push(source);
    return source;
  }

  /** An object's number in the model, such as b13. */
  static function identifier(text:String):Bool {
    var digit = false;
    for (i in 0...text.length) {
      final c = text.charAt(i);
      if ("0123456789".contains(c)) digit = true;
      else if (!"abcdef".contains(c)) return false;
    }
    return digit;
  }

  static function word(text:String):Bool {
    for (part in text.split(" ")) {
      if (part.length < 3 || part == "mm" || part == part.toUpperCase() || identifier(part)) continue;
      return true;
    }
    return false;
  }
}
