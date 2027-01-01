package materia.machine.pressbrake.ui;

import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import materia.machine.pressbrake.ui.SheetWorkflowState.SheetSection;
import materia.machine.pressbrake.ui.SheetWorkflowState;

internal class SheetWorkflowFeedback {
  /**
   * A button that shows the text `action` returns, or the reason it failed, in `section`. `reason`, when there is one,
   * keeps it off and explains why on hover.
   */
  public static function button(app:WorkbenchHost,
      state:SheetWorkflowState,
      section:SheetSection,
      label:String,
      action:() -> String,
      ?reason:String,
      ?accessibilityLabel:String):View
    return explained(Button(label, null, () -> attempt(app, state, section, action),
      enabled: reason == null, accessibilityLabel:), reason);

  public static function attempt(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, action:() -> String):Void {
    try {
      final result = action();
      succeed(app, state, section, result);
      app.log("Cutting plan: " + result);
    } catch (error:Exception) fail(app, state, section, error.message);
  }

  public static function succeed(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, result:String):Void {
    // The status bar would otherwise keep showing a failure that no longer holds.
    if (state.failed && app.lastFailureMessage() == "Cutting plan: " + state.message) app.clearFailure();
    state.clear();
    state.section = section;
    state.message = result;
  }

  public static function fail(app:WorkbenchHost,
      state:SheetWorkflowState, section:SheetSection, reason:String):Void {
    state.clear();
    state.section = section;
    state.message = reason;
    state.failed = true;
    app.reportFailure("Cutting plan: " + reason);
  }

  public static function pushResult(rows:Array<Keyed>,
      state:SheetWorkflowState, section:SheetSection, tokens:ThemeTokens):Void {
    if (state.message != "" && state.section == section) {
      rows.push(Keyed("result",
        paragraph(state.message, state.failed ? tokens.danger : tokens.textSecondary)));
    }
  }

  public static function paragraph(text:String, color:Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  public static function explained(button:Button, reason:Null<String>):View
    return reason == null ? button : Tooltip(button, Text(reason), placement: TooltipPlacement.Below);

  public static function sectionStyle():LayoutStyle {
    final result = EditorStyles.fillStyle();
    result.height = LayoutAxis.fit();
    result.childGap = 6.0;
    return result;
  }

  public static function fmt(value:Float):String return '${value.roundTo(3)}';
}
