package app.editor;

import haxeon.ui.core.RootModifier;
import haxeon.ui.core.*;
import haxeon.ui.widgets.collections.TreeView;

/** Space belongs to the focused tree, not to the application's global shortcuts. */
class HierarchyTreeView implements View {
  final tree:TreeView;
  final toggle:Void->Void;
  public function new(tree:TreeView, toggle:Void->Void) {
    this.tree = tree;
    this.toggle = toggle;
  }
  public function build(context:BuildContext):ViewRoot {
    return new RootModifier().on(UiEventKind.KeyDown,
      function(event) handleKey(event, toggle)).on(UiEventKind.KeyRepeat,
      function(event) {
        if (event.key == UiKey.Space && event.modifiers.isEmpty()) {
          event.preventDefault();
          event.stopPropagation();
        }
      }).modify(tree).build(context);
  }
  public static function handleKey(event:UiEvent, toggle:Void->Void):Void {
    if (event.key != UiKey.Space || !event.modifiers.isEmpty() || event.kind != UiEventKind.KeyDown) return;
    event.preventDefault();
    event.stopPropagation();
    toggle();
  }
}
