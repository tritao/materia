package app.editor;

import app.ApplicationSimulation;
import app.CncSessionProvider;
import app.ProgramErrorMessage;
import app.ProjectDocumentSession;
import haxeon.ui.Length;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.component.LiveText;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.ListView.ListViewItemMetadata;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import std.Diffable;
import std.Equatable;
import std.Observable;
import toolpathkit.motion.CncProgramPlayer;
import toolpathkit.motion.ToolpathPlayer;

/** The link to the real printer and the commands that steer it, which the panel's buttons run. */
class PrinterControls {
  public final link:app.PrinterLink;
  public final commands:CommandRegistry;

  public function new(link:app.PrinterLink, commands:CommandRegistry) {
    this.link = link;
    this.commands = commands;
  }
}

/**
 * The CNC dock panel: the running program's G-code with the executing line marked and followed,
 * feed hold and resume, restart from a chosen line, and a speed override. Those steer the simulation; a project with a
 * print job also has a section for the real printer.
 */
@:access(toolpathkit.motion.ToolpathPlayer) class CncPanel implements Observable {
  public static inline final ROW_HEIGHT = 24.0;
  final scroll = new ScrollController();
  /** What the listing shows; a new one replaces it when that changes, which is how the list learns of it. */
  @:unobservable var model = new GcodeListModel([], null, 0, null);
  /** The line the operator picked to restart at; 0 for none. */
  public var selectedLine(default, null):Int = 0;
  var followedLine = 0;
  /** Whether the listing keeps the executing line in view; scrolling it or picking a line stops that. */
  var following = true;
  var source:Null<String>;
  var generation = -1;
  var errorDetails = false;
  var lastFailure:Null<String>;
  /** What the last restart did, until another line is picked. */
  var restartNotice:Null<String> = null;
  /** The same, left by the simulation's own thread for `update` to show. */
  @:unobservable var restartOutcome:Null<String> = null;

  @:unobservable var presentation = new CncPresentation();
  @:unobservable var nextPresentation = new CncPresentation();
  var headingState = new CncHeading(false, false, null);
  var statusState = new CncStatus();
  var controlState = new CncControls();
  var liveLine = 0;
  var liveSpeed = 1.0;
  var displayedFailure:Null<String>;
  final report = new HobbingReportData();
  final nextReport = new HobbingReportData();
  var player:Null<toolpathkit.motion.ToolpathPlayer>;
  var hobbing:Null<hobber.session.HobbingProgramPlayer>;
  /** Bumped when the hobbing report's data, which is edited in place, changes: the report view reads it. */
  var reportRevision = 0;

  /** The simulation was built without the project's print job. */
  var printSkipped = false;
  /** Whether the model follows the real printer, or why it stopped; null when nothing is to be told. */
  @:allow(app.editor.PrinterCommands) var mirrorNote:Null<String> = null;
  /** The real printer's commands, once the editor has registered them. */
  @:allow(app.editor.PrinterCommands) @:unobservable var printerControls:Null<PrinterControls> = null;

  public function new() {}

  /** Sample execution and advance following before checking retained dependencies. */
  public function update(simulation:ApplicationSimulation, ?project:ProjectDocumentSession):Void {
    var nextPlayer = CncSessionProvider.toolpath(simulation),
      nextHobbing = hobber.session.HobbingSessionProvider.player(simulation);
    var cnc = project == null ? null : project.cncJob, print = project == null ? null : project.printJob;
    var text = nextPlayer != null ? nextPlayer.sourceText() : cnc != null ? cnc.source : print != null
      ? print.source : null;
    var nextGeneration = project == null ? -1 : project.generation;
    if (source != text || generation != nextGeneration) {
      source = text;
      generation = nextGeneration;
      selectedLine = 0;
      followedLine = 0;
      following = true;
      restartNotice = null;
      restartOutcome = null;
      scroll.jumpTo(0, 0);
    }
    var outcome = restartOutcome;
    if (outcome != null) {
      restartOutcome = null;
      restartNotice = outcome;
    }
    var failure = nextPlayer == null ? null : nextPlayer.failure;
    if (failure != lastFailure) {
      lastFailure = failure;
      errorDetails = false;
    }
    if (following && nextPlayer != null && nextPlayer.currentLine > 0 && nextPlayer.currentLine != followedLine) {
      showLine(nextPlayer.currentLine);
    }
    nextPresentation.source = text;
    nextPresentation.generation = nextGeneration;
    nextPresentation.print = print != null;
    nextPresentation.running = simulation.isRunning();
    nextPresentation.line = nextPlayer == null ? 0 : nextPlayer.currentLine;
    nextPresentation.failure = failure;
    nextPresentation.held = nextPlayer != null && nextPlayer.held();
    nextPresentation.finished = nextPlayer != null && nextPlayer.finished();
    nextPresentation.started = nextPlayer != null && nextPlayer.hasStarted();
    nextPresentation.restart = nextPlayer != null && nextPlayer.canRestart();
    nextPresentation.speed = nextPlayer == null ? 1 : nextPlayer.speedOverride;
    nextPresentation.title = nextPlayer == null ? null : nextPlayer.title();
    nextPresentation.detail = nextPlayer == null ? null : nextPlayer.statusDetail();
    var reportChanged = false;
    var mask = std.Diff.mask(presentation, nextPresentation);
    if (mask != 0) {
      presentation = nextPresentation;
      var nextStatus = CncStatus.fromPresentation(nextPresentation);
      if (statusState != nextStatus) statusState = nextStatus;
      var nextControls = CncControls.fromPresentation(nextPresentation);
      if (controlState != nextControls) controlState = nextControls;
      if (liveLine != nextPresentation.line) liveLine = nextPresentation.line;
      if (liveSpeed != nextPresentation.speed) liveSpeed = nextPresentation.speed;
      if (displayedFailure != nextPresentation.failure) displayedFailure = nextPresentation.failure;
    }
    var nextHeading = new CncHeading(nextPlayer != null, nextPresentation.print, nextPresentation.title);
    if (headingState != nextHeading) headingState = nextHeading;
    if (nextHobbing != null) {
      reportData(nextHobbing, nextReport);
      var reportMask = std.Diff.mask(report.telemetry, nextReport.telemetry);
      if (report.measurement != nextReport.measurement) {
        report.measurement = nextReport.measurement;
        reportChanged = true;
      }
      if (reportMask != 0) {
        report.telemetry = nextReport.telemetry;
        reportChanged = true;
      }
    }
    var skipped = print != null && nextPlayer == null && simulation.isActive();
    if (printSkipped != skipped) printSkipped = skipped;
    player = nextPlayer;
    hobbing = nextHobbing;
    if (reportChanged) reportRevision++;
  }

  function showLine(line:Int):Void {
    followedLine = line;
    scroll.jumpTo(scroll.offsetX, Math.max(0.0, (line - 4) * ROW_HEIGHT));
  }

  /** Describe the last explicit update; `printer` supplies the connected device's current summary, if any. */
  public function build(simulation:ApplicationSimulation,
      tokens:ThemeTokens,
      ?printer:String,
      ?printerLink:app.PrinterLink,
      ?onPrinterChanged:Void->Void):View {
    return new CncPanelView(this, simulation, tokens, printer, printerLink, onPrinterChanged);
  }

  function describe(simulation:ApplicationSimulation,
      tokens:ThemeTokens,
      printer:Null<String>,
      printerLink:Null<app.PrinterLink>,
      onPrinterChanged:Null<Void->Void>):View {
    var style = fill();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = tokens.surface;
    // Reading the revision makes this description depend on the report's in-place edits.
    if (hobbing != null && reportRevision >= 0) return new HobbingGearReport(report);
    var player = this.player, text = source;
    var heading = new Keyed("heading", new TrackedScope("heading", () -> {
      var props = headingState;
      return new EqualInputs<CncHeading>("label", props,
        value -> sectionTitle(value.printing ? "SIMULATED PRINT"
        : value.live && value.title != null ? value.title : "CNC PROGRAM", tokens));
    }));
    var printerError = printerLink == null ? null : printerLink.errorMessage();
    // A project with a print job can always reach its printer from here; a link outlives the project it was opened for.
    var linked = printer != null || printerError != null || headingState.printing;
    var link = new Keyed("printer", printerBlock(printer, printerError, printerLink, onPrinterChanged, tokens));
    if (player == null) {
      var items = linked ? [link, heading] : [heading];
      if (text == null) items.push(new Keyed("empty", new Text("This project has no machining or print program.", null,
        tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      else {
        final previewText = text;
        items.push(new Keyed("status", printSkipped
          ? new Text(app.PrintSessionProvider.SKIPPED, null, tokens.danger,
          TextStyleOverride.paragraph(TextWrap.WordCharacter)) : new Text("Ready · Play to start")));
        items.push(new Keyed("gcode", new TrackedScope("preview-list", () -> {
          return programList(previewText, 0, tokens.surfaceSunken);
        }, fill())));
      }
      return new Column(items, style);
    }
    final activePlayer = player;
    var failure = displayedFailure;
    var problem = failure == null ? null : ProgramErrorMessage.fromFailure(failure);
    var buttonsStyle = new LayoutStyle();
    buttonsStyle.width = LayoutAxis.grow();
    buttonsStyle.childGap = 6.0;
    buttonsStyle.rowGap = 6.0;
    buttonsStyle.wrapMode = LayoutWrapMode.Wrap;
    var buttons = new Keyed("buttons", new TrackedScope("controls", () -> {
      var controls = controlState, line = selectedLine;
      var hold = new Button("Hold", null, () -> simulation.control(() -> activePlayer.hold()),
        holdBlocked(controls) == null);
      var resume = new Button("Resume", null, () -> simulation.control(() -> activePlayer.resume()),
        controls.held && !controls.failed);
      var move = line > 0 ? firstMoveFrom(activePlayer, line) : 0;
      var blocked = restartBlocked(activePlayer, line, move, controls.restart);
      var restart = new Tooltip(new Button(line > 0 ? 'Restart at line $line' : "Restart at line", null,
        () -> restartAt(simulation, line, move), blocked == null),
        new Text(blocked == null ? 'Run the program again from line $move' : blocked),
        placement: TooltipPlacement.Below);
      var holdHelp = explained(hold, holdBlocked(controls)
        ?? "Feed hold: the machine slows to a stop on its path while the simulation runs on. Pause stops the simulation.");
      var resumeHelp = explained(resume, controls.held && !controls.failed ? "Carry on from where the feed was held"
        : "Resume ends a feed hold. The program is not held.");
      var rows = [new Keyed("actions",
        new Row([new Keyed("hold", holdHelp), new Keyed("resume", resumeHelp), new Keyed("restart", restart)],
        buttonsStyle))];
      // A picked line that cannot restart says why without hovering; otherwise the last restart's result.
      var note = line > 0 && blocked != null ? blocked : restartNotice;
      if (note != null) rows.push(new Keyed("restart-note",
        new Text(note, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      if (!following) rows.push(new Keyed("follow", new Button("Follow current line", null, () -> {
        following = true;
        showLine(liveLine);
      })));
      var controlsStyle = wide();
      controlsStyle.childGap = 6.0;
      return new Column(rows, controlsStyle);
    }, wide()));
    var state = new Keyed("status", new LiveText("status", () -> statusText(statusState), null,
      problem == null ? null : tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter)));
    var speedReason = activePlayer.speedOverrideUnavailableReason();
    var speedRow = new Keyed("speed", new TrackedScope("speed", () -> {
      var speed = liveSpeed;
      var full = new Button("100%", null, () -> simulation.control(() -> activePlayer.setSpeedOverride(1.0)),
        speedReason == null && speed != 1.0, accessibilityLabel: "Reset speed override to 100%");
      var label = new Text('Speed override · ${Math.round(speed * 100)}%', null,
        speedReason == null ? tokens.textPrimary : tokens.textDisabled);
      var sliderStyle = new LayoutStyle();
      sliderStyle.width = LayoutAxis.grow(100.0, 220.0);
      var slider = new Slider("Speed override", speed, 0.05, 1.0, 0.05,
        value -> simulation.control(() -> activePlayer.setSpeedOverride(value)), sliderStyle, speedReason == null);
      var rowStyle = wide();
      rowStyle.childGap = 8.0;
      rowStyle.rowGap = 4.0;
      rowStyle.wrapMode = LayoutWrapMode.Wrap;
      rowStyle.childAlignY = LayoutAlignmentY.Center;
      var speedStyle = wide();
      speedStyle.childGap = 4.0;
      return new Column([
        new Keyed("label", label),
        new Keyed("control", new Row([
          new Keyed("slider", slider),
          new Keyed("full", explained(full, speedReason ?? "Return to the programmed feed"))
        ], rowStyle))
      ], speedStyle);
    }, wide()));
    var gcode = new Keyed("gcode", new TrackedScope("live-list", () -> {
      return programList(text ?? "", liveLine, tokens.surfaceSunken);
    }, fill()));
    var items:Array<Keyed> = linked ? [link, heading, state] : [heading, state];
    if (speedReason != null) items.push(new Keyed("cnc-speed-reason",
      new Text(speedReason, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    if (problem != null) {
      items.push(new Keyed("recovery",
        new Text(problem.recovery, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      var reset = new Button("Reset program", null, () -> {
        simulation.reset();
      });
      var details = new Button(errorDetails ? "Hide technical details" : "Technical details",
        null,
        () -> {
          errorDetails = !errorDetails;
        });
      items.push(new Keyed("recovery-actions",
        new Row([new Keyed("reset", reset), new Keyed("details", details)], buttonsStyle)));
      if (errorDetails && failure != null) items.push(new Keyed("error-details",
        new Text(failure, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    items.push(buttons);
    items.push(speedRow);
    items.push(gcode);
    return new Column(items, style);
  }

  /** The state of the real printer and the orders it takes now; a disabled one says why on hover. */
  function printerBlock(printer:Null<String>,
      printerError:Null<String>,
      printerLink:Null<app.PrinterLink>,
      onPrinterChanged:Null<Void->Void>,
      tokens:ThemeTokens):View {
    var rows = [
      new Keyed("title", sectionTitle("REAL PRINTER", tokens)),
      new Keyed("summary",
        new Text("Printer: " + (printer ?? "Not connected"), null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ];
    if (printerError != null) rows.push(new Keyed("error",
      new Text(printerError, null, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    var note = mirrorNote;
    if (note != null) rows.push(new Keyed("mirror",
      new Text(note, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    var actions:Array<Keyed> = [];
    final changed:Void->Void = onPrinterChanged ?? () -> {};
    var controls = printerControls;
    if (controls != null) {
      final link = controls.link, commands = controls.commands;
      function add(label:String, id:String, help:String):Void {
        actions.push(new Keyed(id, explained(new Button(label, null, () -> {
          commands.execute(id);
          changed();
        }, commands.get(id)?.isEnabled() ?? false), help)));
      }
      if (link.reconnecting()) add("Reconnect", "printer.reconnect", "Try to reach the printer again now");
      if (link.active()) add("Disconnect", "printer.disconnect", "Close the link; a print goes on without it");
      else {
        add("Connect", "printer.connect", "Connect to the address under Editor Settings > Machine > Printer");
        add("Open printer settings", "printer.settings", "Set the printer's address and its Klipper config file");
      }
      if (headingState.printing) add("Upload & print…", "printer.send",
        link.sendProgress() != null ? "A program is still being sent."
        : link.connecting() ? "The printer has not answered yet."
        : link.printing() ? "The printer is already printing." : "Send this program to the printer and start it");
      add("Pause print", "printer.pause", link.pauseBlocked() ?? "Pause the print on the real printer");
      add("Resume print", "printer.resume", link.resumeBlocked() ?? "Resume the print on the real printer");
      add("Cancel print…", "printer.cancel", link.cancelBlocked() ?? "End the print on the real printer");
    }
    if (printerLink != null && printerLink.dismissable()) actions.push(new Keyed("dismiss",
      new Button("Dismiss", null, () -> {
        printerLink.clearError();
        changed();
      })));
    if (actions.length > 0) {
      var rowStyle = wide();
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      rowStyle.wrapMode = LayoutWrapMode.Wrap;
      rows.push(new Keyed("actions", new Row(actions, rowStyle)));
    }
    var blockStyle = wide();
    blockStyle.childGap = 4.0;
    return new Column(rows, blockStyle);
  }

  static function sectionTitle(text:String, tokens:ThemeTokens):View return new Text(text, null, tokens.textSecondary,
    TextStyleOverride.text(Length.px(11.0), Length.px(0.8)));

  static function explained(anchor:View, text:String):View
    return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);

  /** Why the feed cannot be held now, or null when it can. */
  static function holdBlocked(controls:CncControls):Null<String> {
    return controls.failed ? "The program stopped with an error. Reset it to run again."
      : controls.held ? "The feed is already held."
      : controls.finished ? "The program has finished."
      : !controls.started ? "The program has not started. Press Play to run it." : null;
  }

  /** The first line from `line` on that moves the machine, where a restart there begins; 0 when none does. */
  static function firstMoveFrom(player:ToolpathPlayer, line:Int):Int {
    var first = 0;
    for (entry in player.sourceMap.entries) {
      var at = entry.provenance.line;
      if (at >= line && entry.endDistance > entry.startDistance && (first == 0 || at < first)) first = at;
    }
    return first;
  }

  /** Why the program cannot restart at `line`, or null when it can. */
  static function restartBlocked(player:ToolpathPlayer, line:Int, move:Int, ready:Bool):Null<String> {
    if (!(player is CncProgramPlayer)) return "Print programs cannot restart at a line.";
    if (line <= 0) return "Pick a program line to restart at.";
    if (move == 0) return 'Nothing moves from line $line on. Pick an earlier line.';
    return ready ? null : "Restart needs the door closed, the part clamped and detected, air pressure on, "
      + "and the robot out of the machine.";
  }

  function restartAt(simulation:ApplicationSimulation, line:Int, move:Int):Void {
    var where = move == line ? 'line $line' : 'line $move, the first move after line $line';
    var next = simulation.isRunning() ? "" : " Press Play to run it.";
    restartNotice = 'Restarting at $where…';
    following = true;
    followedLine = 0;
    simulation.control(() -> {
      restartOutcome = simulation.restartToolpath(line) ? 'Restarted at $where.$next'
        : 'Could not restart at line $line: the machine is not ready.';
    });
  }

  static function statusText(value:CncStatus):String {
    var problem = value.failure == null ? null : ProgramErrorMessage.fromFailure(value.failure);
    return problem != null ? problem.title + (value.line > 0 ? ' · line ${value.line}' : "")
      : (value.finished ? "Completed" : !value.started ? "Ready" : !value.running ? "Paused"
      : value.held ? "Held" : "Running") + (value.line > 0 ? ' · line ${value.line}' : "")
      + value.detail + ' · speed ${Math.round(value.speed * 100)}%';
  }

  function programList(program:String, running:Int, tint:Color):View {
    model = model.showing(program, running, tint);
    var style = fill();
    style.clipVertical = true;
    var list = new ListView(model, style, scroll, 300.0, selectedLine - 1, index -> {
      selectedLine = index + 1;
      restartNotice = null;
      if (player != null) following = false;
    }, itemMetadata: model, onScroll: _ -> if (player != null && following) following = false);
    return list;
  }

  static function reportData(player:hobber.session.HobbingProgramPlayer, data:HobbingReportData):Void {
    var stock = player.stock;
    var telemetry = data.telemetry;
    telemetry.complete = player.completed;
    telemetry.failure = player.failure;
    telemetry.status = player.failure != null
      ? "Stopped" : player.handling != null ? player.handling.phase : player.completed ? "Cycle complete" : "Cutting";
    telemetry.seconds = player.elapsed;
    telemetry.syncArcsec = player.syncError * 648000 / Math.PI;
    telemetry.contacts = stock.collisions;
    telemetry.windows = stock.stream.passes;
    telemetry.poses = stock.stream.poses;
    telemetry.buffered = stock.stream.peakFrames;
    telemetry.stockKiB = Math.round(stock.maxBytes / 1024);
    telemetry.cutting = stock.forces.maxTangential;
    telemetry.radial = stock.forces.maxRadial;
    telemetry.power = stock.forces.maxPower;
    telemetry.hobTorque = stock.forces.maxHobTorque;
    telemetry.tableTorque = stock.forces.maxTableTorqueBound;
    telemetry.materialBasis = stock.forces.material.basis;
    data.measurement = stock.measurement;
    telemetry.inspectionFailure = stock.measurementFailure;
    data.telemetry = telemetry;
  }

  static function fill():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.grow();
    return style;
  }

  static function wide():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    return style;
  }
}

/** A program's G-code lines, numbered, with the executing line tinted. */
private class GcodeListModel implements ListViewModel implements ListViewItemMetadata {
  final lines:Array<String>;
  final source:Null<String>;
  final running:Int;
  final tint:Null<Color>;

  public function new(lines:Array<String>, source:Null<String>, running:Int, tint:Null<Color>) {
    this.lines = lines;
    this.source = source;
    this.running = running;
    this.tint = tint;
  }

  /** The model of `source` with line `running` tinted: this one when it is already that. */
  public function showing(source:String, running:Int, tint:Color):GcodeListModel {
    var same = source == this.source;
    if (same && running == this.running && tint == this.tint) return this;
    return new GcodeListModel(same ? lines : source.split("\n"), source, running, tint);
  }

  public function count():Int return lines.length;
  public function keyAt(index:Int):String return 'line-$index';
  public function estimatedExtent():Float return CncPanel.ROW_HEIGHT;
  public function extentIsUniform():Bool return true;
  public function extentAt(index:Int):Float return CncPanel.ROW_HEIGHT;
  public function extentRevisionAt(index:Int):Int return 0;
  public function totalExtent():Null<Float> return lines.length * CncPanel.ROW_HEIGHT;

  /** Names the row by its number, which tells repeated lines apart. */
  public function labelAt(index:Int):String {
    var line = lines[index].trim();
    return 'Line ${index + 1}: ' + (line == "" ? "blank" : line);
  }

  public function enabledAt(index:Int):Bool return true;

  public function buildItem(index:Int):View {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.fixed(CncPanel.ROW_HEIGHT);
    style.padding = new Insets(6.0, 2.0, 6.0, 2.0);
    if (index + 1 == running && tint != null) style.background = tint;
    style.childAlignY = LayoutAlignmentY.Center;
    // One row holds one line: a line longer than the dock ends in an ellipsis.
    var text = new MiddleEllipsisText('${index + 1}'.padStart(5, " ") + "  " + lines[index], false);
    return new Row([new Keyed("text", text)], style);
  }
}



private struct CncPresentation implements Equatable implements Diffable {
  public var source:Null<String>;
  public var generation:Int;
  public var print:Bool;
  public var running:Bool;
  public var line:Int;
  public var failure:Null<String>;
  public var held:Bool;
  public var finished:Bool;
  public var started:Bool;
  public var restart:Bool;
  public var speed:Float;
  public var title:Null<String>;
  public var detail:Null<String>;
  public function new() {
    source = null;
    generation = -1;
    print = false;
    running = false;
    line = 0;
    failure = null;
    held = false;
    finished = false;
    started = false;
    restart = false;
    speed = 1.0;
    title = null;
    detail = null;
  }
}

private struct CncHeading implements Equatable {
  public var live:Bool;
  public var printing:Bool;
  public var title:Null<String>;
  public function new(live:Bool, printing:Bool, title:Null<String>) {
    this.live = live;
    this.printing = printing;
    this.title = title;
  }
}

private struct CncStatus implements Equatable {
  public var line:Int;
  public var failure:Null<String>;
  public var finished:Bool;
  public var started:Bool;
  public var running:Bool;
  public var held:Bool;
  public var detail:Null<String>;
  public var speed:Float;
  public function new() {
    line = 0;
    failure = null;
    finished = false;
    started = false;
    running = false;
    held = false;
    detail = null;
    speed = 1.0;
  }
  public static function fromPresentation(value:CncPresentation):CncStatus {
    var result = new CncStatus();
    result.line = value.line;
    result.failure = value.failure;
    result.finished = value.finished;
    result.started = value.started;
    result.running = value.running;
    result.held = value.held;
    result.detail = value.detail;
    result.speed = value.speed;
    return result;
  }
}

private struct CncControls implements Equatable {
  public var held:Bool;
  public var failed:Bool;
  public var restart:Bool;
  public var started:Bool;
  public var finished:Bool;
  public function new() {
    held = false;
    failed = false;
    restart = false;
    started = false;
    finished = false;
  }
  public static function fromPresentation(value:CncPresentation):CncControls {
    var result = new CncControls();
    result.held = value.held;
    result.failed = value.failure != null;
    result.restart = value.restart;
    result.started = value.started;
    result.finished = value.finished;
    return result;
  }
}

@:access(app.editor.CncPanel) private class CncPanelView implements View {
  final panel:CncPanel;
  final simulation:ApplicationSimulation;
  final tokens:ThemeTokens;
  final printer:Null<String>;
  final printerLink:Null<app.PrinterLink>;
  final onPrinterChanged:Null<Void->Void>;
  public function new(panel:CncPanel,
      simulation:ApplicationSimulation,
      tokens:ThemeTokens,
      printer:Null<String>,
      printerLink:Null<app.PrinterLink>,
      onPrinterChanged:Null<Void->Void>) {
    this.panel = panel;
    this.simulation = simulation;
    this.tokens = tokens;
    this.printer = printer;
    this.printerLink = printerLink;
    this.onPrinterChanged = onPrinterChanged;
  }
  public function build(context:BuildContext):ViewRoot {
    return panel.describe(simulation, tokens, printer, printerLink, onPrinterChanged).build(context);
  }
}
