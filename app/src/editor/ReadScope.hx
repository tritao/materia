package app.editor;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/**
 * A component keyed `key` whose body depends only on what it reads: it runs again when one of those reads changes,
 * and otherwise keeps its tree, whichever builder the next description brings.
 */
class ReadScope implements View {
  final key:String;
  final make:BuildContext->View;

  public function new(key:String, make:BuildContext->View) {
    if (key == null || key.length == 0 || make == null) throw "A read scope needs a key and builder";
    this.key = key;
    this.make = make;
  }

  public function scopeKey():Null<String> return key;

  public function inputsEqual(previous:View):Bool {
    if (!(previous is ReadScope)) return false;
    var other:ReadScope = cast previous;
    return key == other.key;
  }

  public function body(context:BuildContext):ViewRoot {
    var view = make(context);
    if (view == null) throw "A read scope builder returned no view";
    return view.build(context);
  }
}
