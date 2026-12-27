package app.editor.machine;

import app.simulation.MissionController;
import app.simulation.MissionController.MissionViewState;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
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
import toolpathkit.motion.CncSessionProvider;

/** Runtime mission status in a dock panel or viewport card. */
class MissionStatusView {
  public static function build(controller:MissionController,
      tokens:ThemeTokens, ?showSteps:() -> Void):View {
    return MissionStatusContent(controller, tokens, showSteps);
  }

  /** The status line alone, for a card with no room for the rest of `view`; null when `view` is not a mission status. */
  public static function headline(view:View):Null<View>
    return view is MissionStatusContent ? view.headline() : null;

  internal static function describeHeadline(controller:MissionController, tokens:ThemeTokens):View {
    final state = controller.snapshot();
    return Text(state.status, null, statusColor(controller, state, tokens),
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  /** Red for a failure, green once everything is done; the words say it too. */
  static function statusColor(controller:MissionController, state:MissionViewState, tokens:ThemeTokens):Color {
    final progress = state.progress;
    var failed = progress != null && progress.phase == "failed";
    // Without a mission, the status line is the machining job's.
    if (state.mission == null && state.machining != null) {
      failed = CncSessionProvider.failure(controller.simulation)
        != null;
    }
    if (failed) return tokens.danger;
    return progress != null && progress.phase == "complete" ? tokens.success : tokens.textPrimary;
  }

  internal static function describe(controller:MissionController, tokens:ThemeTokens, showSteps:Null<() -> Void>):View {
    final state = controller.snapshot();
    final machiningFailed = state.machining != null && CncSessionProvider.failure(controller.simulation) != null;
    final machining = state.machining;
    // Before Play the robot and the machine say the same, so one line speaks for both.
    final together = state.mission != null && machining != null && state.status == state.machiningStatus;
    final rows:Array<Keyed> = [];
    rows.push(Keyed("status",
      Text(together && machining != null ? machining.label + " · " + state.status : state.status,
      null,
      statusColor(controller, state, tokens),
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    if (state.machiningPreview) {
      rows.push(Keyed("preview",
        Text("Kinematic preview · motor loads are not qualified.",
        null,
        tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    if (state.mission != null && machining != null && !together) {
      rows.push(Keyed("machining",
        Text(machining.label + " · " + state.machiningStatus,
        null,
        machiningFailed ? tokens.danger : tokens.textPrimary,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    if (showSteps != null) {
      rows.push(Keyed("steps",
        Button(state.mission == null ? "Show mission" : "Show steps", null, showSteps)));
    }
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
    return Column(rows, style);
  }
}

private struct MissionStatusContent implements View {
  public function new(final controller:MissionController, final tokens:ThemeTokens, final showSteps:Null<() -> Void>) {}
  public function build(context:BuildContext):ViewRoot {
    return MissionStatusView.describe(controller, tokens, showSteps).build(context);
  }
  public function headline():View return MissionHeadline(controller, tokens);
}

private struct MissionHeadline implements View {
  public function new(final controller:MissionController, final tokens:ThemeTokens) {}
  public function build(context:BuildContext):ViewRoot
    return MissionStatusView.describeHeadline(controller, tokens).build(context);
}
