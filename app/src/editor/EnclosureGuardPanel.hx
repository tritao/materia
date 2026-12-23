package app.editor;

import app.ApplicationSimulation;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import spatialkit.Metres;

/** Commands are queued to the playback owner; feedback is a coherent published image. */
class EnclosureGuardPanel {
  static function columnStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 6;
    return style;
  }

  /** Buttons side by side, on more lines where the panel is narrow. */
  static function actionStyle():LayoutStyle {
    var style = columnStyle();
    style.rowGap = 6;
    style.wrapMode = LayoutWrapMode.Wrap;
    return style;
  }

  static function paragraph(text:String, ?color:Color):Text
    return new Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function explained(anchor:View, text:String):View
    return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);

  /** Design previews edit the document pose; they never create a simulation or grant cut permission. */
  public static function preview(session:app.ProjectDocumentSession,
      editable:Bool, set:(String, Float) -> Void):Null<View> {
    var motion = session.machineMotion, config = motion == null ? null : motion.enclosureGuard;
    if (config == null) return null;
    var axes = app.MachineControlModel.axes(session).filter(a -> a.id == config.doorJoint);
    if (axes.length != 1) return null;
    var strokeMm = Metres.of(config.stroke).toMillimetres().value;
    var axis = axes[0], closed = Math.abs(axis.value) < 0.5, opened = Math.abs(axis.value - strokeMm) < 0.5;
    var open = new Button("Open door", null, () -> set(config.doorJoint, strokeMm), editable && !opened);
    var close = new Button("Close door", null, () -> set(config.doorJoint, 0), editable && !closed);
    return new Column([
      new Keyed("heading", new Text("ENCLOSURE · DESIGN PREVIEW")),
      new Keyed("status", new Text('Door ${opened?"open":closed?"closed":"partly open"}')),
      new Keyed("actions",
        new Row([new Keyed("open", open), new Keyed("close", close)], actionStyle())),
      new Keyed("hint",
        paragraph(editable ? "Preview geometry only. Press Play for guarded operation."
        : session.scriptOwnership != null ? "The project's script controls the doors."
        : "The doors are locked until the open dialog or file operation finishes."))
    ],
      columnStyle());
  }

  public static function build(simulation:ApplicationSimulation, context:BuildContext):Null<View> {
    var guard = machinekit.process.guard.EnclosureGuardSessionProvider.player(simulation);
    if (guard == null) return null;
    var s = guard.status(), tokens = context.theme.tokens;
    // What the guard waits for while an action is off.
    var waiting = s.fault ? "Clear the guard fault first." : !s.running ? "Resume the simulation first."
      : !s.initialized ? "The guard is still waiting for its first feedback." : null;
    var controls:Array<Keyed> = [];
    function action(label:String, key:String, enabled:Bool, run:Void->Void, does:String,
        needs:String):Void {
      var button = new Button(label, null, () -> simulation.control(run), enabled);
      controls.push(new Keyed(key, explained(button, enabled ? does : needs)));
    }
    action("Open door", "guard-open", s.canOpen, guard.requestOpen, "Unlock and open the door",
      waiting ?? "The door must be closed and the machine idle.");
    action("Close door", "guard-close", s.canClose, guard.requestClose, "Close and lock the door",
      waiting ?? "The door must be fully open.");
    action("Start cut", "guard-start", s.canStartCut, guard.requestCut, "Start the cut behind the locked door",
      waiting ?? "The door must be closed and locked, and the machine stopped.");
    action("Reset guard", "guard-reset", s.canReset, guard.resetGuard, "Clear the guard fault",
      !s.fault ? "There is no guard fault to clear."
      : "The simulation must run with the door closed and locked, and the spindle and axes stopped.");
    var rows:Array<Keyed> = [
      new Keyed("heading", new Text("ENCLOSURE · SIMULATION")),
      new Keyed("status", paragraph(s.message, s.fault ? tokens.danger : tokens.textPrimary)),
      new Keyed("door-feedback", paragraph(s.doorMessage)),
      new Keyed("motion-feedback", paragraph(s.motionMessage)),
      new Keyed("door-actions", new Row(controls.slice(0, 2), actionStyle())),
      new Keyed("cut-actions", new Row(controls.slice(2, 4), actionStyle()))
    ];
    if (s.canResume) {
      rows.push(new Keyed("resume", new Button("Resume simulation", null, simulation.start)));
      rows.push(new Keyed("hint",
        paragraph("Resuming samples feedback and enables guarded door operation. Start cut remains a separate action.")));
    }
    if (s.canResetSimulation) {
      var reset = new Button("Reset simulation", null, () -> {
        simulation.reset();
      });
      rows.push(new Keyed("reset-simulation", reset));
    }
    return new Column(rows, columnStyle());
  }
}
