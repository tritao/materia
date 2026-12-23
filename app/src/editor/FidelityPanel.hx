package app.editor;

import app.KinematicPreview;
import app.Main.ReferenceEditorApp;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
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
import std.Observable;

/** Preview level, and the scrubbing of an open geometry preview. */
@:access(app.Main.ReferenceEditorApp)
class FidelityPanel {
  /** Every preview level, in the order they are offered. */
  public static final LEVELS:Array<SimulationFidelity> = [
    SimulationFidelity.Kinematic,
    SimulationFidelity.Ideal,
    SimulationFidelity.Physical
  ];

  public static function build(app:ReferenceEditorApp):View {
    var style = new LayoutStyle();
    style.childGap = 6.0;
    var levelEditable = app.simulationBuild == null && app.simulationStop == null && !app.simulation.isActive();
    var buttons:Array<Keyed> = [], reasons:Array<Keyed> = [];
    for (level in LEVELS) {
      var chosen = level;
      var label = SimulationCheck.label(chosen);
      var blocked = app.simulation.previewBlock(chosen, app.session);
      var button = new Button(label, null, () -> {
        app.previewFidelity = chosen;
        app.invalidateView();
      }, enabled: levelEditable && blocked == null, selected: app.previewFidelity == chosen);
      buttons.push(new Keyed(label, button));
      if (blocked != null) reasons.push(new Keyed("blocked-" + label,
        paragraph(label + " is unavailable: " + blocked)));
    }
    var preview = app.kinematicPreview;
    var actual = preview != null ? "Kinematic · geometry only" : app.simulation.isActive()
      ? app.simulation.fidelityLabel() : "No active session";
    var start = new CommandButton("sim.preview",
      app.commands,
      displayLabel: "Preview " + SimulationCheck.label(app.previewFidelity));
    var levelsStyle = new LayoutStyle();
    levelsStyle.width = LayoutAxis.stretch();
    levelsStyle.wrapMode = LayoutWrapMode.Wrap;
    levelsStyle.childGap = 6.0;
    levelsStyle.rowGap = 4.0;
    var rows:Array<Keyed> = [
      new Keyed("actual", new Text("Active: " + actual)),
      new Keyed("levels", new Row(buttons, levelsStyle)),
      new Keyed("reasons", new Column(reasons, style)),
      new Keyed("preview", start),
      new Keyed("contract",
        paragraph("Kinematic: geometry and scrubbing. Play resumes an open geometry preview, and otherwise uses "
        + "physical dynamics; Test stays diagnostic."))
    ];
    var transport = app.previewTransport;
    if (preview != null && transport != null) {
      var cursor = preview.cursor;
      rows.push(new Keyed("physics",
        new CommandButton("sim.play", app.commands, displayLabel: "Close preview and start physics")));
      rows.push(new Keyed("status", new Text(transport.computing() ? "Computing…" : cursor.status())));
      rows.push(new Keyed("time",
        new Text('Geometry time ${Math.round(cursor.time * 1000) / 1000} s · '
        + 'computed through ${Math.round(cursor.furthest * 1000) / 1000} s')));
      rows.push(new Keyed("material-time",
        new Text('Material sampled through ${Math.round(preview.stockTime * 10000) / 10000} s')));
      rows.push(new Keyed("scrub",
        new Slider("Geometry time (seconds)", transport.shownTime(), 0.0, Math.max(1.0, cursor.furthest), 0.001,
        value -> {
          transport.scrub(value);
          app.invalidateView();
        })));
      var assume = new Button("Assume input satisfied now (0 s wait)", null, () -> {
        try transport.assumeInput() catch (error:Exception) app.log("Preview assumption rejected: " + '$error');
        app.invalidateView();
      }, enabled: transport.waitingForInput());
      rows.push(new Keyed("assumption", assume));
    }
    return new Column(rows, style);
  }

  static function paragraph(text:String):Text
    return new Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter));
}

/**
 * Drives a geometry preview's cursor for the transport commands and the time slider. Going back replays the program
 * from its start, so a backward drag seeks once, when the slider rests, and the replay repeats the inputs the user
 * already assumed instead of stopping at each of them again.
 */
class GeometryPreviewTransport implements Observable {
  /** How long the slider rests before a backward seek starts its replay. */
  static inline final SETTLE_SECONDS:Float = 0.15;

  final cursor:KinematicPreview;
  final log:String->Void;
  /** The time asked for while the cursor is not there yet. */
  var requested:Null<Float> = null;
  /** When the slider last moved to a time a replay has to reach; null when no seek is waiting. */
  @:unobservable var movedAt:Null<Float> = null;
  /** The program waits for inputs in a fixed order, so counting them identifies which ones were assumed. */
  @:unobservable var assumedInputs:Int = 0;
  @:unobservable var passedInputs:Int = 0;

  public function new(cursor:KinematicPreview, log:String->Void) {
    this.cursor = cursor;
    this.log = log;
  }

  /** The time the slider shows: the requested one until the cursor has reached it. */
  public function shownTime():Float return requested ?? cursor.time;

  /** Whether the cursor is still on its way to the requested time. */
  public function computing():Bool return requested != null && (movedAt != null || !waitingForInput());

  public function waitingForInput():Bool return switch cursor.barrier {
    case WaitInput(_, _, _):
      true;
    case _:
      false;
  };

  public function scrub(seconds:Float):Void {
    if (seconds < cursor.time) {
      cursor.pause();
      movedAt = std.time.Clock.unixTime();
    } else seek(seconds);
    requested = seconds;
  }

  public function step(seconds:Float):Void scrub((waitingForInput() ? cursor.time : shownTime()) + seconds);

  public function pause():Void {
    movedAt = null;
    requested = null;
    cursor.pause();
  }

  /** Continues from the shown time, or from the start once the program has finished or failed. */
  public function resume():Void {
    var target = requested;
    if (movedAt != null && target != null) seek(target);
    else if (cursor.completed || cursor.failure != null) seek(0.0);
    requested = null;
    if (cursor.failure == null) cursor.resume();
  }

  /** Returns to the start, where the inputs are no longer assumed. */
  public function reset():Void {
    seek(0.0);
    requested = null;
    assumedInputs = passedInputs;
  }

  public function assumeInput():Void {
    cursor.assumeInput();
    passedInputs++;
    if (passedInputs > assumedInputs) assumedInputs = passedInputs;
  }

  /** One frame of work: starts a settled seek, replays towards the target, and passes inputs assumed before. */
  public function advance():Void {
    var target = requested, moved = movedAt;
    try {
      if (moved != null && target != null) {
        if (std.time.Clock.unixTime() - moved < SETTLE_SECONDS) return;
        seek(target);
      }
      cursor.pump();
      if (passedInputs < assumedInputs && waitingForInput()) assumeInput();
    } catch (error:Exception) {
      // Without this the same input would be tried again on every frame.
      assumedInputs = passedInputs;
      requested = null;
      log("Geometry preview seek failed: " + '$error');
    }
    if (!cursor.playing && !waitingForInput()) requested = null;
  }

  function seek(seconds:Float):Void {
    movedAt = null;
    if (seconds < cursor.time) passedInputs = 0;
    cursor.seek(seconds);
  }
}
