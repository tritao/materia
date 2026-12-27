package app.editor;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.collections.TreeView;

/** Space belongs to the focused tree, not to the application's global shortcuts. */
struct HierarchyTreeView implements View {
  final tree:TreeView;
  final toggle:() -> Void;
  public function new(tree:TreeView, toggle:() -> Void) {
    this.tree = tree;
    this.toggle = toggle;
  }
  public function build(context:BuildContext):ViewRoot {
    return new RootModifier().on(UiEventKind.KeyDown,
      event -> handleKey(event, toggle)).on(UiEventKind.KeyRepeat,
      event -> {
        if (event.key == UiKey.Space && event.modifiers.isEmpty()) {
          event.preventDefault();
          event.stopPropagation();
        }
      }).modify(tree).build(context);
  }
  public static function handleKey(event:UiEvent, toggle:() -> Void):Void {
    if (event.key != UiKey.Space || !event.modifiers.isEmpty() || event.kind != UiEventKind.KeyDown) return;
    event.preventDefault();
    event.stopPropagation();
    toggle();
  }
}
