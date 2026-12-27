package app.editor.machine;

import hobber.ui.HobberScenarioSelector;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;
import hobber.ui.HobbingScenarioControl;

/** Process selection and presentation are independent; neither edits the authored assembly. */
class HobberScenePanel {
  /** The narrowest bar with room for the scenarios and the whole of their state side by side. */
  static inline final STATE_IN_BAR = 800.0;
  /** A selector given this width at most shows no state of its own. */
  static inline final SELECTOR_ALONE = 559.0;

  public static function build(app:ReferenceEditorApp, availableWidth:Float = 0):Null<View> {
    final motion = app.session.machineMotion;
    final config = motion?.hobbing;
    final defaultScenario = config?.scenario;
    if (config == null || defaultScenario == null) return null;
    final player = hobber.session.HobbingSessionProvider.player(app.simulation);
    final running = app.simulation.isRunning();
    // A paused run is thrown away by another scenario, so the bar says so before it is chosen.
    final notice = if (running) "Pause to change the scenario" else if (app.documents.blocked())
      "Locked until the open dialog or file operation finishes" else if (app.simulation.isActive())
      "Changing it resets this run" else null;
    final width = availableWidth > 0 ? availableWidth : app.viewportWidth;
    final tokens = app.appearance.theme.tokens;
    final roomy = width >= STATE_IN_BAR;
    final status = player?.scenarioLabel();
    final selector = HobberScenarioSelector.build(tokens, app.session.hobbingScenario ?? defaultScenario,
      !running && !app.documents.blocked(), id -> {
        if (id == app.session.hobbingScenario) return;
        HobbingScenarioControl.select(app.simulation, app.session, id);
        app.invalidateView();
      }, roomy ? width : Math.min(width, SELECTOR_ALONE), status, notice);
    if (roomy || (notice == null && status == null)) return selector;
    // A narrow bar would shorten or drop its state, which must not be left to a tooltip: it goes on a line of its own.
    final state = if (notice == null) status else if (status == null) notice else notice + " · " + status;
    final line = LayoutStyle {width = LayoutAxis.grow(), padding = Insets(8, 0, 8, 4)};
    return Column([
      Keyed("selector", selector),
      Keyed("state", Text(state ?? "", line, tokens.textSecondary, TextStyleOverride.text(Length.px(12))))
    ], LayoutStyle {width = LayoutAxis.grow()});
  }
}
