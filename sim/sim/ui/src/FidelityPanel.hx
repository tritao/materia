package materia.sim.ui;

import app.core.ui.StudioPanel;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Color;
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
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import materia.sim.SimulationCheck;
import materia.sim.SimulationFidelity;
import std.Observable;
import std.collections.ReadonlyArray;

/** Minimal snapshot of a geometry preview cursor read by `FidelityPanel`. */
typedef FidelityPreviewCursorState = {
  var playing:Bool;
  var completed:Bool;
  var failure:Null<String>;
  var time:Float;
  var furthest:Float;
  var status:String;
}

/** Minimal preview-fidelity host capability implemented directly by `ReferenceEditorApp`. */
interface FidelityPreviewHost extends WorkbenchHost {
  public var previewFidelity:SimulationFidelity {
    get;
    set;
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get;
  }

  public function previewBlockFor(level:SimulationFidelity):Null<String>;
  public function activeFidelityLabel():String;
  public function kinematicPreviewState():Null<FidelityPreviewCursorState>;
  public function kinematicPreviewStockTime():Float;
}

/** A bounded replay of a program's motion, which a geometry preview scrubs through. */
interface GeometryPreviewCursor {
  public var time:Float {
    get;
  }
  public var playing:Bool {
    get;
  }
  public var completed:Bool {
    get;
  }
  public var failure:Null<String> {
    get;
  }
  /** Whether the program waits for an input. */
  public function waitingForInput():Bool;
  public function seek(seconds:Float):Void;
  public function resume():Void;
  public function pause():Void;
  public function pump():Void;
  /** An explicit operator assumption, never a measurement. */
  public function assumeInput():Void;
}

/** Preview level, and the scrubbing of an open geometry preview. */
class FidelityPanel {
  /** Every preview level, in the order they are offered. */
  public static final LEVELS:ReadonlyArray<SimulationFidelity> = [
    SimulationFidelity.Kinematic,
    SimulationFidelity.Ideal,
    SimulationFidelity.Physical
  ];

  /** How the message of a preview that could not be opened starts. */
  static inline final REFUSED = "Preview rejected: ";

  public static function build(app:FidelityPreviewHost):View {
    final style = LayoutStyle {width = LayoutAxis.stretch(), childGap = 6.0};
    final levelEditable = !app.isSimulationTransitioning() && !app.isSimulationActive();
    final buttons:Array<Keyed> = [];
    final reasons:Array<Keyed> = [];
    if (!levelEditable) reasons.push(Keyed("locked", paragraph("Stop the simulation to choose another level.")));
    for (level in LEVELS) {
      final chosen = level;
      final label = SimulationCheck.label(chosen);
      final blocked = app.previewBlockFor(chosen);
      final button = Button(label, null, () -> {
        app.previewFidelity = chosen;
        app.invalidateView();
      }, enabled: levelEditable && blocked == null, selected: blocked == null && app.previewFidelity == chosen);
      buttons.push(Keyed(label, button));
      if (blocked != null) {
        reasons.push(Keyed("blocked-" + label,
          paragraph(label + " is unavailable: " + blocked)));
      }
    }
    final cursor = app.kinematicPreviewState();
    final tokens = app.themeTokens();
    final danger = tokens.danger;
    final activeTint = cursor != null || app.isSimulationActive() ? tokens.accent : tokens.textSecondary;
    final actual = if (cursor != null) "Kinematic · geometry only" else if (app.isSimulationActive())
      app.activeFidelityLabel() else "No active session";
    final levelsStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      wrapMode = LayoutWrapMode.Wrap,
      childGap = 6.0,
      rowGap = 4.0
    };
    // Why the level was refused, beside the button that asked for it: the status bar is far from it.
    final failure = app.lastFailureMessage();
    final refusals:Array<Keyed> = [];
    if (failure != null && failure.startsWith(REFUSED)) refusals.push(Keyed("reason", paragraph(failure, danger)));
    final rows:Array<Keyed> = [
      Keyed("actual", StudioPanel.badge("Active: " + actual, activeTint, tokens)),
      Keyed("levels", Row(buttons, levelsStyle)),
      Keyed("reasons", Column(reasons, style)),
      Keyed("refused", Column(refusals, style)),
      Keyed("contract",
        paragraph("Kinematic: geometry and scrubbing. Play resumes an open geometry preview, and otherwise uses "
        + "physical dynamics; Test stays diagnostic."))
    ];
    final transport = app.previewTransport;
    final session:Array<Keyed> = [];
    // An open geometry preview is played on and paused below; opening it again would do nothing new.
    if (cursor == null || app.previewFidelity != SimulationFidelity.Kinematic) {
      final previewLabel = "Preview " + SimulationCheck.label(app.previewFidelity);
      rows.insert(3, Keyed("preview", app.previewBlockFor(app.previewFidelity) == null
        ? CommandButton("sim.preview", app.commands, displayLabel: previewLabel)
        : Button(previewLabel, null, () -> {}, enabled: false)));
    }
    if (cursor != null && transport != null) {
      final waiting = transport.waitingForInput();
      final play =
        Button(if (cursor.playing) "Pause preview" else if (cursor.completed) "Replay preview" else "Continue preview",
        null, () -> _ = app.commands.execute("sim.toggle"), enabled: cursor.failure == null && !waiting);
      session.push(Keyed("transport", Row([
        Keyed("play",
          explained(play, if (cursor.failure != null) "The preview stopped with an error. Scrub back or close it."
          else if (waiting) "The program waits for an input. Assume it below to go on."
          else "Plays the program's motion, without forces or devices.")),
        Keyed("close", CommandButton("sim.stop", app.commands, displayLabel: "Close preview"))
      ], levelsStyle)));
      session.push(Keyed("physics",
        CommandButton("sim.play", app.commands, displayLabel: "Close preview and start physics")));
      session.push(Keyed("status", paragraph(transport.computing() ? "Computing…" : cursor.status,
        cursor.failure == null ? null : danger)));
      session.push(Keyed("time",
        paragraph('Geometry time ${cursor.time.roundTo(3)} s · '
        + 'computed through ${cursor.furthest.roundTo(3)} s')));
      session.push(Keyed("material-time",
        paragraph('Material sampled through ${app.kinematicPreviewStockTime().roundTo(4)} s')));
      final scrubStyle = LayoutStyle {width = LayoutAxis.grow(100.0, 220.0)};
      session.push(Keyed("scrub",
        Slider("Geometry time (seconds)", transport.shownTime(), 0.0, Math.max(1.0, cursor.furthest), 0.001,
        value -> {
          transport.scrub(value);
          app.invalidateView();
        }, scrubStyle)));
      final assume = Button("Assume input now", null, () -> {
        try transport.assumeInput() catch (error:Exception) app.log("Preview assumption rejected: " + '$error');
        app.invalidateView();
      }, enabled: waiting, accessibilityLabel: "Assume input satisfied now (0 s wait)");
      session.push(Keyed("assumption", explained(assume, waiting
        ? "Goes on as if the machine had reported this input. Nothing is measured."
        : "The program is not waiting for an input now.")));
    }
    final cards = [Keyed("level-card", StudioPanel.card(rows))];
    if (session.length > 0) cards.push(Keyed("session-card", StudioPanel.card(session)));
    return Column(cards, style);
  }

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  static function paragraph(text:String, ?color:Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));
}

/**
 * Drives a geometry preview's cursor for the transport commands and the time slider. Going back replays the program
 * from its start, so a backward drag seeks once, when the slider rests, and the replay repeats the inputs the user
 * already assumed instead of stopping at each of them again.
 */
class GeometryPreviewTransport implements Observable {
  /** How long the slider rests before a backward seek starts its replay. */
  static inline final SETTLE_SECONDS:Float = 0.15;

  /** The time asked for while the cursor is not there yet. */
  var requested:Null<Float> = null;
  /** When the slider last moved to a time a replay has to reach; null when no seek is waiting. */
  @:unobservable var movedAt:Null<Float> = null;
  /** The program waits for inputs in a fixed order, so counting them identifies which ones were assumed. */
  @:unobservable var assumedInputs:Int = 0;
  @:unobservable var passedInputs:Int = 0;

  public function new(final cursor:GeometryPreviewCursor, final log:(String) -> Void) {}

  /** The time the slider shows: the requested one until the cursor has reached it. */
  public function shownTime():Float return requested ?? cursor.time;

  /** Whether the cursor is still on its way to the requested time. */
  public function computing():Bool return requested != null && (movedAt != null || !waitingForInput());

  public function waitingForInput():Bool return cursor.waitingForInput();

  public function scrub(seconds:Float):Void {
    if (seconds < cursor.time) {
      cursor.pause();
      movedAt = std.time.Clock.unixTime();
    } else {
      seek(seconds);
    }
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
    final target = requested;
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
    final target = requested;
    final moved = movedAt;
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
