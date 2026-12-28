package tests;

import haxeon.ui.Insets;
import haxeon.ui.LayoutStyle;
class InsetsEscapeTests {
  static var escaped:Array<Insets> = [];
  static function retain():Void {
    for (i in 0...1000) {
      final style = LayoutStyle();
      style.padding = Insets(i + 1, i + 2, i + 3, i + 4);
      escaped.push(style.padding);
    }
  }
  public static function main():Void {
    retain();

    for (_ in 0...8) {
      for (i in 0...100000) {
        final trash = [i, i + 1, i + 2];
        if (trash.length != 3) throw 'bad';
      }
      std.memory.Collector.collectFully();
      for (i in 0...escaped.length) {
        final value = escaped[i];
        if (value.left != i + 1
          || value.bottom != i + 4) {
          throw 'escaped padding corrupted at ' + i + ': ' + value.left + ', ' + value.bottom;
        }
      }
    }
    println('PASS: retained Insets survives owner release and GC');
  }
}
