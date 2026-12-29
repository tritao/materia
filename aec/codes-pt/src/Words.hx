package materia.codes.pt;

import materia.drawing.Sheet;
import materia.drawing.Sheet.Mark;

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
    for (i in 0...list.length) {
      switch list[i] {
        case Label(x, y, text, size, ink):
          final other = this.text(text);
          list[i] = Label(x, y, other, fit(size, text, other), ink);
        case VerticalLabel(x, y, text, size, ink):
          final other = this.text(text);
          list[i] = VerticalLabel(x, y, other, fit(size, text, other), ink);
        default:
      }
    }
  }

  /** Longer words shrink to the room the original had. */
  static function fit(size:Float, text:String, other:String):Float {
    final textLen = text.codePointCount();
    final otherLen = other.codePointCount();
    return otherLen <= textLen ? size : Math.max(1.6, size * textLen / otherLen);
  }

  public function text(source:String):String {
    final whole = known.get(source);
    if (whole != null) return whole;
    // A name with a thickness, a type mark, a count or a group letter.
    for (mark in [" · ", " #", " ("]) {
      final at = source.findLast(mark);
      if (at == null || at.equals(source.startIndex())) continue;
      final name = known.get(source.slice(source.startIndex(), at));
      if (name != null) return name + source.slice(at);
    }
    if (source.codePointCount() > 2) {
      final beforeLast = source.indexBefore(source.endIndex());
      final beforeTwo = source.indexBefore(beforeLast);
      if (source.codePointAt(beforeTwo) == " ".code) {
        final name = known.get(source.slice(source.startIndex(), beforeTwo));
        if (name != null) return name + source.slice(beforeTwo);
      }
    }
    // Product names and codes hold no word to translate.
    if (word(source) && !missing.contains(source)) missing.push(source);
    return source;
  }

  /** An object's number in the model, such as b13. */
  static function identifier(text:String):Bool {
    var digit = false;
    for (c in text.codePoints()) {
      if (c >= "0".code && c <= "9".code) digit = true;
      else if (!(c >= "a".code && c <= "f".code)) return false;
    }
    return digit;
  }

  static function word(text:String):Bool {
    for (part in text.split(" ")) {
      if (part.codePointCount() < 3 || part == "mm" || part == part.toUpperCase() || identifier(part)) continue;
      return true;
    }
    return false;
  }
}
