package viewer;

import haxeon.ui.core.View;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.text.Text;

/** The clips of an animated glTF, one row each. */
class ClipList implements ListViewModel {
  static inline final ROW:Float = 26.0;

  public function new(final names:Array<String>, final durations:Array<Float>) {}

  public function count():Int return names.length;
  public function keyAt(index:Int):String return "clip-" + index;
  public function estimatedExtent():Float return ROW;
  public function extentIsUniform():Bool return true;
  public function extentAt(index:Int):Float return ROW;
  public function totalExtent():Null<Float> return names.length * ROW;

  public function buildItem(index:Int):View
    return Text(names[index] + "  ·  " + durations[index].roundTo(2) + " s");
}
