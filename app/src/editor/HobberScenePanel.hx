package app.editor;

import app.HobbingScenarioControl;
import app.Main.ReferenceEditorApp;
import haxeon.ui.core.View;

/** Process selection and presentation are independent; neither edits the authored assembly. */
@:access(app.Main.ReferenceEditorApp) class HobberScenePanel {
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
    return HobberScenarioSelector.build(app.appearance.theme.tokens, app.session.hobbingScenario ?? defaultScenario,
      !running && !app.documents.blocked(), id -> {
        if (id == app.session.hobbingScenario) return;
        HobbingScenarioControl.select(app.simulation, app.session, id);
        app.invalidateView();
      }, availableWidth > 0 ? availableWidth : app.viewportWidth, player == null ? null : player.scenarioLabel(),
        notice);
  }
}
