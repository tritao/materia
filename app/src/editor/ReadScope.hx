package app.editor;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;

/**
 * A component keyed `key` whose body depends only on what it reads: it runs again when one of those reads changes,
 * and otherwise keeps its tree, whichever builder the next description brings.
 */
struct ReadScope implements View {
  /** The kind of every read scope; each is placed at its own key's slot. */
  public static final Kind = new StyleType("read-scope");

  final key:Key;
  final scope:ReadScopeBody;

  public function new(key:String, make:(BuildContext) -> View) {
    if (key == null || key == "" || make == null) throw "A read scope needs a key and builder";
    this.key = new Key(key);
    scope = new ReadScopeBody(make);
  }

  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(key, scope);
}

/** The component a `ReadScope` mounts at its key. */
private struct ReadScopeBody implements Component implements Equatable {
  final make:(BuildContext) -> View;

  public function new(make:(BuildContext) -> View)
    this.make = make;

  public function kind():StyleType
    return ReadScope.Kind;

  /** Always: the body depends only on what it reads, not on which builder describes it. */
  public function equals(other:ReadScopeBody):Bool
    return true;

  public function body(context:BuildContext):ViewRoot {
    var view = make(context);
    if (view == null) throw "A read scope builder returned no view";
    return view.build(context);
  }
}
