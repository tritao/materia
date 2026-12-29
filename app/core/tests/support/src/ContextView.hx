package app.core.testing;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** A view made during the build, for editor helpers that measure with the BuildContext. */
struct ContextView implements View {
  final make:(BuildContext) -> View;

  public function new(make:(BuildContext) -> View) this.make = make;

  public function build(context:BuildContext):ViewRoot return make(context).build(context);
}
