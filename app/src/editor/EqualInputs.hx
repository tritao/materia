package app.editor;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;

/** A component keyed `key` whose body `make(input)` is kept while `input` stays equal and nothing it read changed. */
struct EqualInputs<T:Equatable> implements View {
  /** The kind of every equal-inputs component; each is placed at its own key's slot. */
  public static final Kind = new StyleType("equal-inputs");

  final key:Key;
  final scope:EqualInputsBody<T>;

  public function new(key:String, input:T, make:(T) -> View) {
    if (key == null || key == "" || make == null) throw "Equal inputs need a key and builder";
    this.key = new Key(key);
    scope = new EqualInputsBody(input, make);
  }

  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(key, scope);
}

/** The component an `EqualInputs` mounts at its key: equal while its input is. */
private struct EqualInputsBody<T:Equatable> implements Component implements Equatable {
  final input:T;
  final make:(T) -> View;

  public function new(input:T, make:(T) -> View) {
    this.input = input;
    this.make = make;
  }

  public function kind():StyleType
    return EqualInputs.Kind;

  public function equals(other:EqualInputsBody<T>):Bool
    return input == other.input;

  public function body(context:BuildContext):ViewRoot {
    var view = make(input);
    if (view == null) throw "An equal-inputs builder returned no view";
    return view.build(context);
  }
}
