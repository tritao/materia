package app.editor;

import app.HobbingScenarioControl;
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

/** Process selection and presentation are independent; neither edits the authored assembly. */
@:access(app.Main.ReferenceEditorApp) class HobberScenePanel {
  /** The narrowest bar with room for the scenarios and the whole of their state side by side. */
  static inline var STATE_IN_BAR = 800.0;
  /** A selector given this width at most shows no state of its own. */
  static inline var SELECTOR_ALONE = 559.0;

  public static function build(app:ReferenceEditorApp, availableWidth:Float = 0):Null<View> {
    var motion = app.session.machineMotion, config = motion == null ? null : motion.hobbing;
    var defaultScenario = config == null ? null : config.scenario;
    if (config == null || defaultScenario == null) return null;
    var player = hobber.session.HobbingSessionProvider.player(app.simulation);
    var running = app.simulation.isRunning();
    // A paused run is thrown away by another scenario, so the bar says so before it is chosen.
    var notice = running ? "Pause to change the scenario" : app.documents.blocked()
      ? "Locked until the open dialog or file operation finishes"
      : app.simulation.isActive() ? "Changing it resets this run" : null;
    var width = availableWidth > 0 ? availableWidth : app.viewportWidth, tokens = app.appearance.theme.tokens;
    var roomy = width >= STATE_IN_BAR, status = player == null ? null : player.scenarioLabel();
    var selector = HobberScenarioSelector.build(tokens, app.session.hobbingScenario ?? defaultScenario,
      !running && !app.documents.blocked(), id -> {
        if (id == app.session.hobbingScenario) return;
        HobbingScenarioControl.select(app.simulation, app.session, id);
        app.invalidateView();
      }, roomy ? width : Math.min(width, SELECTOR_ALONE), status, notice);
    if (roomy || (notice == null && status == null)) return selector;
    // A narrow bar would shorten or drop its state, which must not be left to a tooltip: it goes on a line of its own.
    var state = notice == null ? status : status == null ? notice : notice + " · " + status;
    var line = new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(8, 0, 8, 4)};
    return new Column([
      new Keyed("selector", selector),
      new Keyed("state", new Text(state ?? "", line, tokens.textSecondary, TextStyleOverride.text(Length.px(12))))
    ], new LayoutStyle {width = LayoutAxis.grow()});
  }
}
