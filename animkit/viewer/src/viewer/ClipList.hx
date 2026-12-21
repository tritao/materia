package viewer;

import haxeon.ui.core.View;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.text.Text;

/** The clips of an animated glTF, one row each. */
class ClipList implements ListViewModel {
  static inline var ROW:Float = 26.0;
  final names:Array<String>;
  final durations:Array<Float>;

  public function new(names:Array<String>, durations:Array<Float>) {
    this.names = names;
    this.durations = durations;
  }

  public function count():Int return names.length;
  public function keyAt(index:Int):String return "clip-" + index;
  public function estimatedExtent():Float return ROW;
  public function extentIsUniform():Bool return true;
  public function extentAt(index:Int):Float return ROW;
  public function totalExtent():Null<Float> return names.length * ROW;

  public function buildItem(index:Int):View
    return new Text(names[index] + "  ·  " + Math.round(durations[index] * 100.0) / 100.0 + " s");
}
