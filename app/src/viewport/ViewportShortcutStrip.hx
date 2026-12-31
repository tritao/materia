package app.viewport;

import app.EditorApp;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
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
import haxeon.ui.widgets.layout.Box;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.cad.ui.SceneCadAdapter;

private typedef ShortcutHint = {
  final key:String;
  final action:String;
}

/**
 * Quiet docked footer strip along the bottom edge of the active 3D viewport showing
 * mode-specific interaction hints (Sketch, Mate, Move, Simulate, or Design).
 * Adapts the number of visible hints to `availableWidth` so narrow viewports never clip.
 */
class ViewportShortcutStrip {
  static final KeyTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0)),
    TextStyleOverride.paragraph(TextWrap.None));
  static final LabelTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.5)),
    TextStyleOverride.paragraph(TextWrap.None));
  static final ModeTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0)),
    TextStyleOverride.paragraph(TextWrap.None));

  public static function build(app:EditorApp, availableWidth:Float):Null<View> {
    final width = availableWidth > 0.0 ? availableWidth : app.viewportWidth;
    if (width < 220.0) return null;

    final tokens = app.appearance.theme.tokens;
    final vp = app.perspectiveViewport;
    final sketching = SceneCadAdapter.existing(app.scene)?.hasActiveSketchEdit() ?? false;
    final mating = vp != null && vp.matePickMessage() != null;
    final moving = vp != null && (vp.assemblyDragMessage() != null || vp.presentationOffsetEditing());
    final simulating = app.playback.isActive();

    var modeLabel:Null<String> = null;
    var modeDot:Null<Color> = null;
    final hints:Array<ShortcutHint> = if (sketching) {
      modeLabel = "Sketch";
      modeDot = tokens.isDark ? tokens.info : tokens.accent;
      [
        {key: "Click", action: "Place"},
        {key: "D", action: "Dimension"},
        {key: "Esc", action: "Select / Finish"},
        {key: "RMB", action: "Orbit"},
        {key: "Scroll", action: "Zoom"}
      ];
    } else if (mating) {
      modeLabel = "Mate";
      modeDot = tokens.warning;
      [
        {key: "Click face", action: "Pick target"},
        {key: "Esc", action: "Cancel"},
        {key: "RMB", action: "Orbit"},
        {key: "Scroll", action: "Zoom"}
      ];
    } else if (moving) {
      modeLabel = "Move";
      modeDot = tokens.isDark ? tokens.info : tokens.accent;
      [
        {key: "Drag", action: "Adjust"},
        {key: "Esc", action: "Cancel"},
        {key: "RMB", action: "Orbit"},
        {key: "Scroll", action: "Zoom"}
      ];
    } else if (simulating) {
      final running = app.playback.isRunning();
      modeLabel = running ? "Running" : "Paused";
      modeDot = running ? tokens.success : tokens.warning;
      [
        {key: "Space", action: running ? "Pause" : "Resume"},
        {key: "RMB", action: "Orbit"},
        {key: "MMB", action: "Pan"},
        {key: "Scroll", action: "Zoom"},
        {key: "F", action: "Frame"}
      ];
    } else if (app.scene.object(app.scene.selectedId) != null) {
      [
        {key: "RMB", action: "Orbit"},
        {key: "MMB", action: "Pan"},
        {key: "Scroll", action: "Zoom"},
        {key: "F", action: "Frame"},
        {key: "Del", action: "Delete"},
        {key: "Ctrl+K", action: "Commands"}
      ];
    } else {
      [
        {key: "LMB", action: "Select"},
        {key: "RMB", action: "Orbit"},
        {key: "MMB", action: "Pan"},
        {key: "Scroll", action: "Zoom"},
        {key: "Ctrl+K", action: "Commands"}
      ];
    };

    // Reserve horizontal padding + estimated item widths so nothing clips at narrow shell widths.
    var remaining = width - 24.0;
    final items:Array<Keyed> = [];
    if (modeLabel != null && modeDot != null) {
      final badgeWidth = modeLabel.codePointCount() * 7.5 + 32.0;
      if (remaining > badgeWidth + 90.0) {
        items.push(Keyed("mode", modeBadge(modeLabel, modeDot, tokens)));
        items.push(Keyed("mode-sep", Box(LayoutAxis.fixed(1.0), LayoutAxis.fixed(12.0), tokens.border)));
        remaining -= badgeWidth + 16.0;
      }
    }

    for (i in 0...hints.length) {
      final hint = hints[i];
      final est = hint.key.codePointCount() * 7.2 + 16.0 + 5.0 + hint.action.codePointCount() * 6.8 + 14.0;
      if (items.length > 0 && est > remaining) break;
      items.push(Keyed("hint-" + i, hintItem(hint.key, hint.action, tokens)));
      remaining -= est;
    }
    if (items.length == 0) return null;

    final barStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(25.0),
      padding = Insets(10.0, 0.0, 10.0, 0.0),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 12.0,
      background = tokens.surfaceSunken
    };
    barStyle.clipHorizontal = true;
    final strip = RootModifier {
      semantics = Semantics(AccessibilityRole.Group, "Viewport shortcuts")
    }.modify(Row(items, barStyle));

    return Column([
      Keyed("divider", Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      Keyed("strip", strip)
    ], LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit()
    });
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
    final keyStyle = LayoutStyle {
      padding = Insets(5.0, 1.0, 5.0, 1.0),
      background = tokens.surface,
      radius = CornerRadii.all(3.5),
      childAlignY = LayoutAlignmentY.Center
    };
    return Row([
      Keyed("key", Row([
        Keyed("k", Text(key, null, tokens.textPrimary, KeyTextStyle, TextRole.Caption))
      ], keyStyle)),
      Keyed("action", Text(action, null, tokens.textSecondary, LabelTextStyle, TextRole.Caption))
    ], LayoutStyle {
      childGap = 5.0,
      childAlignY = LayoutAlignmentY.Center
    });
  }
}
