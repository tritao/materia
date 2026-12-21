package app.editor;

import app.ApplicationSimulation;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import spatialkit.Metres;

/** Commands are queued to the playback owner; feedback is a coherent published image. */
class EnclosureGuardPanel {
  /** Design previews edit the document pose; they never create a simulation or grant cut permission. */
  public static function preview(session:app.ProjectDocumentSession,
      editable:Bool, set:(String, Float) -> Void):Null<View> {
    var motion = session.machineMotion, config = motion == null ? null : motion.enclosureGuard;
    if (config == null) return null;
    var axes = app.MachineControlModel.axes(session).filter(a -> a.id == config.doorJoint);
    if (axes.length != 1) return null;
    var strokeMm = Metres.of(config.stroke).toMillimetres().value;
    var axis = axes[0], closed = Math.abs(axis.value) < 0.5, opened = Math.abs(axis.value - strokeMm) < 0.5;
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 6;
    var open = new Button("Open door", null, () -> set(config.doorJoint, strokeMm), editable && !opened);
    var close = new Button("Close door", null, () -> set(config.doorJoint, 0), editable && !closed);
    return new Column([
      new Keyed("heading", new Text("ENCLOSURE · DESIGN PREVIEW")),
      new Keyed("status", new Text('Door ${opened?"open":closed?"closed":"partly open"}')),
      new Keyed("actions",
        new Row([new Keyed("open", open), new Keyed("close", close)], style)),
      new Keyed("hint",
        new Text(editable ? "Preview geometry only. Press Play for guarded operation."
        : "Stop simulation or release project control to preview the doors."))
    ],
      style);
  }

  public static function build(simulation:ApplicationSimulation, context:BuildContext):Null<View> {
    var guard = machinekit.process.guard.EnclosureGuardSessionProvider.player(simulation);
    if (guard == null) return null;
    var s = guard.status(), style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 6;
    var controls:Array<Keyed> = [];
    function action(label:String, key:String, enabled:Bool, run:Void->Void):Void {
      var button = new Button(label, null, () -> simulation.control(run), enabled);
      controls.push(new Keyed(key, button));
    }
    action("Open door", "guard-open", s.canOpen, guard.requestOpen);
    action("Close door", "guard-close", s.canClose, guard.requestClose);
    action("Start cut", "guard-start", s.canStartCut, guard.requestCut);
    action("Reset guard", "guard-reset", s.canReset, guard.resetGuard);
    var rows:Array<Keyed> = [
      new Keyed("heading", new Text("ENCLOSURE · SIMULATION")),
      new Keyed("status", new Text(s.message)),
      new Keyed("door-feedback", new Text(s.doorMessage)),
      new Keyed("motion-feedback", new Text(s.motionMessage)),
      new Keyed("door-actions", new Row(controls.slice(0, 2), style)),
      new Keyed("cut-actions", new Row(controls.slice(2, 4), style))
    ];
    if (s.canResume) {
      rows.push(new Keyed("resume", new Button("Resume simulation", null, simulation.start)));
      rows.push(new Keyed("hint",
        new Text("Resuming samples feedback and enables guarded door operation. Start cut remains a separate action.")));
    }
    if (s.canResetSimulation) {
      var reset = new Button("Reset simulation", null, () -> {
        simulation.reset();
      });
      rows.push(new Keyed("reset-simulation", reset));
    }
    return new Column(rows, style);
  }
}
