package app.viewport;

import app.EditorApp;
import app.chrome.EditorChrome;
import app.core.workbench.Workbench.ViewportShortcutHint;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.theme.TextRole;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.ShortcutKeycaps;
import haxeon.ui.widgets.layout.Box;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/**
 * Quiet docked footer strip along the bottom edge of the active 3D viewport showing
 * mode-specific interaction hints contributed by the active workbench (e.g. Sketch) or
 * built-in viewport/simulation modes (Mate, Move, Simulate, Design).
 * Adapts the number of visible hints to `availableWidth` so narrow viewports never clip.
 */
class ViewportShortcutStrip {
  static final LabelTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.5)),
    TextStyleOverride.paragraph(TextWrap.None));
  static final ModeTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0)),
    TextStyleOverride.paragraph(TextWrap.None));

  public static function build(app:EditorApp, availableWidth:Float):Null<View> {
    final width = availableWidth > 0.0 ? availableWidth : app.viewportWidth;
    final inlineRow = buildInline(app, width - 24.0);
    if (inlineRow == null) return null;
    final tokens = app.appearance.theme.tokens;
    final barStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(25.0),
      padding = Insets(10.0, 0.0, 10.0, 0.0),
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceSunken
    };
    barStyle.clipHorizontal = true;
    return Column([
      Keyed("divider", Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      Keyed("strip", Row([Keyed("inline", inlineRow)], barStyle))
    ], LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit()
    });
  }

  /**
   * Compact inline row of mode badge + mode-specific keycap hints designed to live directly inside
   * the unified bottom status bar without adding a second stacked footer strip.
   */
  public static function buildInline(app:EditorApp, maxWidth:Float):Null<View> {
    if (maxWidth < 120.0) return null;

    final tokens = app.appearance.theme.tokens;
    final vp = app.perspectiveViewport;
    final contributed = app.session.workbenches().findViewportShortcuts(app);
    final mating = vp != null && vp.matePickMessage() != null;
    final moving = vp != null && (vp.assemblyDragMessage() != null || vp.presentationOffsetEditing());
    final simulating = app.playback.isActive();

    var modeLabel:Null<String> = null;
    var modeDot:Null<Color> = null;
    final hints:Array<ViewportShortcutHint> = if (contributed != null) {
      modeLabel = contributed.modeLabel;
      modeDot = contributed.modeDot ?? if (tokens.isDark) tokens.info else tokens.accent;
      contributed.hints;
    } else if (mating) {
      modeLabel = "Mate";
      modeDot = tokens.warning;
      [
        ViewportShortcutHint("Click", "Pick face"),
        ViewportShortcutHint("Esc", "Cancel"),
        ViewportShortcutHint("RMB", "Orbit")
      ];
    } else if (moving) {
      modeLabel = "Move";
      modeDot = tokens.isDark ? tokens.info : tokens.accent;
      [
        ViewportShortcutHint("Drag", "Adjust"),
        ViewportShortcutHint("Esc", "Cancel"),
        ViewportShortcutHint("RMB", "Orbit")
      ];
    } else if (simulating) {
      final running = app.playback.isRunning();
      modeLabel = running ? "Running" : "Paused";
      modeDot = running ? tokens.success : tokens.warning;
      [
        ViewportShortcutHint(commandKey(app, "sim.toggle", "Space"), running ? "Pause" : "Resume"),
        ViewportShortcutHint("RMB", "Orbit"),
        ViewportShortcutHint("Scroll", "Zoom")
      ];
    } else if (app.scene.object(app.scene.selectedId) != null) {
      [
        ViewportShortcutHint("RMB", "Orbit"),
        ViewportShortcutHint("MMB", "Pan"),
        ViewportShortcutHint(commandKey(app, "scene.frame-selected", "F"), "Frame"),
        ViewportShortcutHint(commandKey(app, "scene.delete", "Del"), "Delete"),
        ViewportShortcutHint(commandKey(app, "editor.command-palette", "Ctrl+K"), "Commands")
      ];
    } else {
      [
        ViewportShortcutHint("RMB", "Orbit"),
        ViewportShortcutHint("MMB", "Pan"),
        ViewportShortcutHint("Scroll", "Zoom"),
        ViewportShortcutHint(commandKey(app, "editor.command-palette", "Ctrl+K"), "Commands")
      ];
    };

    // Reserve horizontal budget so adjacent status-bar text never clips at narrow widths.
    var remaining = maxWidth;
    final items:Array<Keyed> = [];
    if (modeLabel != null && modeDot != null) {
      final badgeWidth = modeLabel.codePointCount() * 7.5 + 24.0;
      if (remaining > badgeWidth + 20.0) {
        items.push(Keyed("mode", modeBadge(modeLabel, modeDot, tokens)));
        remaining -= badgeWidth + 10.0;
      }
    }

    for (i in 0...hints.length) {
      final hint = hints[i];
      final keyWidth = estimateKeycapsWidth(hint.key);
      final est = keyWidth + 5.0 + hint.action.codePointCount() * 6.8 + 14.0;
      if (est > remaining) break;
      if (items.length == 1 && modeLabel != null) {
        items.push(Keyed("mode-sep", Box(LayoutAxis.fixed(1.0), LayoutAxis.fixed(12.0), tokens.border)));
        remaining -= 12.0;
      }
      items.push(Keyed("hint-" + i, hintItem(hint.key, hint.action, tokens)));
      remaining -= est;
    }
    if (items.length == 0) return null;

    final rowStyle = LayoutStyle {
      height = LayoutAxis.fit(),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 10.0
    };
    rowStyle.clipHorizontal = true;
    return RootModifier {
      semantics = Semantics(AccessibilityRole.Group, "Viewport shortcuts")
    }.modify(Row(items, rowStyle));
  }

  static function commandKey(app:EditorApp, commandId:String, fallback:String):String {
    final key = EditorChrome.shortcutLabel(app, commandId, fallback) ?? fallback;
    return key == "Delete" ? "Del" : key;
  }

  static function estimateKeycapsWidth(shortcut:String):Float {
    var total = 0.0;
    final parts = shortcut.split("+");
    for (i in 0...parts.length) {
      if (i > 0) total += 13.0;
      total += Math.max(18.0, parts[i].codePointCount() * 6.8 + 10.0);
    }
    return total;
  }

  static function modeBadge(label:String, dotColor:Color, tokens:ThemeTokens):View {
    return Row([
      Keyed("dot", Box(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0), dotColor, 3.0)),
      Keyed("text", Text(label, null, tokens.textPrimary, ModeTextStyle, TextRole.Caption))
    ], LayoutStyle {
      childGap = 6.0,
      childAlignY = LayoutAlignmentY.Center
    });
  }

  static function hintItem(key:String, action:String, tokens:ThemeTokens):View {
    return Row([
      Keyed("key", ShortcutKeycaps(key, false, true)),
      Keyed("action", Text(action, null, tokens.textSecondary, LabelTextStyle, TextRole.Caption))
    ], LayoutStyle {
      childGap = 5.0,
      childAlignY = LayoutAlignmentY.Center
    });
  }
}
