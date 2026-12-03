package app.editor;

import std.Equatable;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** A component keyed `key` whose body `make(input)` is kept while `input` stays equal and nothing it read changed. */
class EqualInputs<T:Equatable> implements View {
  final key:String;
  final input:T;
  final make:T->View;

  public function new(key:String, input:T, make:T->View) {
    if (key == null || key.length == 0 || make == null) throw "Equal inputs need a key and builder";
    this.key = key;
    this.input = input;
    this.make = make;
  }

  public function scopeKey():Null<String> return key;

  public function inputsEqual(previous:View):Bool {
    if (!(previous is EqualInputs)) return false;
    var other:EqualInputs<T> = cast previous;
    return key == other.key && input == other.input;
  }

  public function body(context:BuildContext):ViewRoot {
    var view = make(input);
    if (view == null) throw "An equal-inputs builder returned no view";
    return view.build(context);
  }
}
