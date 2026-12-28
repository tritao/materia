package app.editor.chrome;

import app.core.editor.ObjectKindRegistry;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.widgets.overlays.Menu.MenuItem;

/** Creation and import choices; selected-object operations belong to the inspector/context menu. */
class SceneAddMenu {
  public static function items(commands:CommandRegistry, context:CommandContext,
      onSelected:() -> Void, objectKinds:ObjectKindRegistry):Array<MenuItem> {
    final result:Array<MenuItem> = [MenuItem.section("geometry-heading", "Geometry")];
    function addKinds(sections:Array<String>, separator:Bool):Void {
      var first = true;
      for (provider in objectKinds.all()) {
        if (!sections.contains(provider.addSection()) || provider.addCommand() == "") continue;
        // Legacy JSON `cad-part` is retired from creation menus in favor of `.part.hxon` (`editor.new-part`).
        final commandId = provider.id() == "cad-part" ? "editor.new-part" : provider.addCommand();
        final command = commands.get(commandId);
        if (command == null) continue;
        var label = provider.id() == "cad-part" ? "New part" : provider.addLabel();
        if (provider.addSection() == "Import") label = "Import " + label + "…";
        result.push(MenuItem(commandId, label, () -> {
          commands.executeContext(commandId, context);
          onSelected();
        }, command.isEnabled(context), null, separator && first));
        first = false;
      }
    }
    addKinds(["Primitive", "CAD"], false);
    addKinds(["Machining", "People"], true);
    addKinds(["Import"], true);
    return result;
  }
}
