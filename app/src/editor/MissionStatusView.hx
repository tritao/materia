package app.editor;

import app.CncSessionProvider;
import app.MissionController;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;

/** Runtime mission status in a dock panel or viewport card. */
@:access(app.MissionController) class MissionStatusView {
  public static function build(controller:MissionController,
      tokens:ThemeTokens, ?showSteps:Void->Void):View {
    return new MissionStatusContent(controller, tokens, showSteps);
  }

  static function describe(controller:MissionController, tokens:ThemeTokens, showSteps:Null<Void->Void>):View {
    var state = controller.snapshot();
    var stepFailed = state.progress != null && state.progress.phase == "failed";
    var machiningFailed = state.machining != null && CncSessionProvider.failure(controller.simulation) != null;
    // Without a mission, the status line is the machining job's.
    var statusFailed = stepFailed || (state.mission == null && machiningFailed);
    var rows:Array<Keyed> = [];
    rows.push(new Keyed("status",
      new Text(state.status,
      null,
      statusFailed ? tokens.danger : tokens.textPrimary,
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    if (state.machiningPreview) rows.push(new Keyed("preview",
      new Text("Kinematic preview · motor loads are not qualified.",
      null,
      tokens.textSecondary,
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    if (state.mission != null && state.machining != null) rows.push(new Keyed("machining",
      new Text(state.machining.label + " · " + state.machiningStatus,
      null,
      machiningFailed ? tokens.danger : tokens.textPrimary)));
    if (showSteps != null) rows.push(new Keyed("steps",
      new Button(state.mission == null ? "Show mission" : "Show steps", null, showSteps)));
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 6.0;
    return new Column(rows, style);
  }
}

@:access(app.editor.MissionStatusView) private class MissionStatusContent implements View {
  final controller:MissionController;
  final tokens:ThemeTokens;
  final showSteps:Null<Void->Void>;
  public function new(controller:MissionController, tokens:ThemeTokens, showSteps:Null<Void->Void>) {
    this.controller = controller;
    this.tokens = tokens;
    this.showSteps = showSteps;
  }
  public function build(context:BuildContext):ViewRoot {
    return MissionStatusView.describe(controller, tokens, showSteps).build(context);
  }
}
