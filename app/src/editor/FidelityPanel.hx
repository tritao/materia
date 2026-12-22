package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import nativekit.sim.SimulationCheck;
import nativekit.sim.SimulationFidelity;

/** Explicit geometry preview; never changes the meaning of the Play command. */
@:access(app.Main.ReferenceEditorApp)
class FidelityPanel {
  public static function build(app:ReferenceEditorApp):View {
    var style = new LayoutStyle();
    style.childGap = 6.0;
    var levelEditable = app.simulationBuild == null && app.simulationStop == null && !app.simulation.isActive();
    var buttons:Array<Keyed> = [];
    for (level in [SimulationFidelity.Kinematic, SimulationFidelity.Ideal, SimulationFidelity.Physical]) {
      var chosen = level;
      var label = SimulationCheck.label(chosen);
      var button = new Button(label, null, () -> {
        app.previewFidelity = chosen;
        app.invalidateView();
      }, enabled: levelEditable, selected: app.previewFidelity == chosen);
      buttons.push(new Keyed(label, button));
    }
    var preview = app.kinematicPreview;
    var actual = preview != null ? "Kinematic · geometry only" : app.simulation.isActive()
      ? app.simulation.fidelityLabel() : "No active session";
    var start = new CommandButton("sim.preview",
      app.commands,
      displayLabel: "Preview " + SimulationCheck.label(app.previewFidelity));
    var rows:Array<Keyed> = [
      new Keyed("actual", new Text("Active: " + actual)),
      new Keyed("levels", new Row(buttons, style)),
      new Keyed("preview", start),
      new Keyed("contract",
        new Text("Kinematic: geometry and scrubbing. Play uses physical dynamics; Test stays diagnostic."))
    ];
    if (preview != null) {
      var cursor = preview.cursor;
      rows.push(new Keyed("status", new Text(cursor.status())));
      rows.push(new Keyed("time", new Text('Geometry time ${Math.round(cursor.time * 1000) / 1000} s')));
      rows.push(new Keyed("material-time",
        new Text('Material sampled through ${Math.round(preview.stockTime * 10000) / 10000} s')));
      rows.push(new Keyed("scrub",
        new Slider("Geometry time (seconds)", cursor.time, 0.0, Math.max(1.0, cursor.furthest), 0.001, value -> {
          cursor.seek(value);
          app.invalidateView();
        })));
      var waitingInput = switch cursor.barrier {
        case WaitInput(_, _, _):
          true;
        case _:
          false;
      };
      var assume = new Button("Assume input satisfied now (0 s wait)", null, () -> {
        try cursor.assumeInput() catch (error:Exception) app.log("Preview assumption rejected: " + '$error');
        app.invalidateView();
      }, enabled: waitingInput);
      rows.push(new Keyed("assumption", assume));
    }
    return new Column(rows, style);
  }
}
