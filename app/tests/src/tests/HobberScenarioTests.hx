package tests;

import app.core.ui.EditorStyles;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;
import haxeon.ui.theme.Theme;
import hobber.ui.HobberScenarioSelector;

class HobberScenarioTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;
  static function find(root:RenderNode, label:String):RenderNode {
    var found:Null<RenderNode> = null;
    root.walk(node -> {
      if (node.semantics != null && node.semantics.role != AccessibilityRole.Text
        && node.semantics.label == label) {
        found = node;
      }
    });
    if (found == null) throw "Missing control: " + label;
    return found;
  }
  public static function main():Int {
    final runtime = Runtime.start();
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    for (theme in [Theme.light(), Theme.dark()]) {
      for (width in [200, 260, 439, 440, 640, 1000]) {
        final ui = UiContext(null, fonts, theme);
        // The selector's flat buttons are drawn by the editor's sheet, which the editor layers over the theme.
        ui.setStyleSheet(EditorStyles.styles());
        ui.buildContext.environment.reducedMotion = true;
        final changes:Array<String> = [];
        final view = HobberScenarioSelector.build(theme.tokens, "cutting", true, id -> changes.push(id), width, null);
        final frame = LayoutFrame(width, 80);
        var root = ui.submit(view, frame);
        check(root.globalBounds().height <= 34, "scenario bar became taller than one compact row");
        root.walk(node -> {
          if (node.text != "") check(!node.text.contains("Select a scenario"), "idle instructions occupy the toolbar");
          if (node.focusable && node.resolved != null) {
            final bounds = node.globalBounds();
            check(bounds.x >= 0 && bounds.x + bounds.width <= width + 0.5, "scenario control overflows its pane");
          }
        });
        if (width >= 440) {
          final current = find(root, "Scenario: Cutting");
          final semantics = current.semantics;
          if (semantics == null) throw "missing scenario semantics";
          check(semantics.states.contains(AccessibilityState.Selected), "current scenario has no selected state");
          final idle = find(root, "Scenario: Idle / doors");
          final fill = idle.style.background;
          check(fill != null && fill.alpha == 0, "inactive scenario has a filled background");
          final currentFill = current.style.background;
          check(currentFill != null && currentFill.alpha > 0, "selected scenario has no highlight");
          final bounds = current.globalBounds();
          ui.pointerDown(bounds.x + 4, bounds.y + 4, 0);
          ui.pointerUp(bounds.x + 4, bounds.y + 4, 0);
          check(changes.length == 0, "clicking the current scenario resets playback");
          ui.focusWidget(idle.id);
          ui.key(UiEventKind.KeyDown, UiKey.Enter);
          ui.key(UiEventKind.KeyUp, UiKey.Enter);
          check(changes.join(",") == "idle", "keyboard scenario selection failed");
        } else {
          final select = find(root, "Scenario");
          final semantics = select.semantics;
          if (semantics == null) throw "missing dropdown semantics";
          check(semantics.role == AccessibilityRole.ComboBox, "narrow pane has no scenario dropdown");
          ui.focusWidget(select.id);
          ui.key(UiEventKind.KeyDown, UiKey.Down);
          ui.key(UiEventKind.KeyUp, UiKey.Down);
          root = ui.submit(view, frame);
          final popup = find(root, "Idle / doors");
          ui.focusWidget(popup.id);
          ui.key(UiEventKind.KeyDown, UiKey.Enter);
          ui.key(UiEventKind.KeyUp, UiKey.Enter);
          check(changes.join(",") == "idle", "dropdown scenario selection failed");
        }
        ui.clearFocus();
        ui.pointerLeave();
        final disabled = HobberScenarioSelector.build(theme.tokens, "cutting", false, id -> changes.push(id), width,
          "Cutting");
        root = ui.submit(disabled, frame);
        final target = find(root, width >= 440 ? "Scenario: Idle / doors" : "Scenario");
        check(!target.enabled, "scenario changes remain enabled during playback");
        ui.dispose();
      }
    }
    fonts.dispose();
    runtime.dispose();
    println("PASS: scenario selection fits wide/narrow panes in both themes, supports keyboard input and preserves playback locks");
    return 0;
  }
}
