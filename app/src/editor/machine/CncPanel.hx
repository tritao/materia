package app.editor.machine;

import hobber.ui.HobbingGearReport;
import hobber.ui.HobbingReportData;

import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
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
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.collections.ListView.ListViewItemMetadata;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import projectkit.scene.ProgramErrorMessage;
import std.Diffable;
import std.Equatable;
import std.Observable;
import toolpathkit.motion.CncProgramPlayer;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.ToolpathPlayer;

/** The link to the real printer and the commands that steer it, which the panel's buttons run. */
class PrinterControls {

  public function new(public final link:processkit.moonraker.PrinterLink, public final commands:CommandRegistry) {}
}

/**
 * The CNC dock panel: the running program's G-code with the executing line marked and followed,
 * feed hold and resume, restart from a chosen line, and a speed override. Those steer the simulation; a project with a
 * print job also has a section for the real printer.
 */
class CncPanel implements Observable {
  public static inline final ROW_HEIGHT = 24.0;
  final scroll = ScrollController();
  final model = GcodeListModel();
  /** The line the operator picked to restart at; 0 for none. */
  public private(set) var selectedLine:Int = 0;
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

  @:unobservable var presentation = CncPresentation();
  @:unobservable var nextPresentation = CncPresentation();
  var headingState = CncHeading(false, false, null);
  var statusState = CncStatus();
  var controlState = CncControls();
  var liveSpeed = 1.0;
  var displayedFailure:Null<String>;
  final report = HobbingReportData();
  final nextReport = HobbingReportData();
  var player:Null<ToolpathPlayer>;
  var hobbing:Null<hobber.session.HobbingProgramPlayer>;
  /** Bumped when the hobbing report's data, which is edited in place, changes: the report view reads it. */
  var reportRevision = 0;

  /** The simulation was built without the project's print job. */
  var printSkipped = false;
  /** Whether the model follows the real printer, or why it stopped; null when nothing is to be told. */
  public var mirrorNote:Null<String> = null;
  /** The real printer's commands, once the editor has registered them. */
  @:unobservable public var printerControls:Null<PrinterControls> = null;

  public function new() {}

  /** Sample execution and advance following before checking retained dependencies. */
  public function update(simulation:ApplicationSimulation, ?project:ProjectDocumentSession):Void {
    final nextPlayer = CncSessionProvider.toolpath(simulation);
    final nextHobbing = hobber.session.HobbingSessionProvider.player(simulation);
    final cnc = project?.cncJob;
    final print = project?.printJob;
    final wire = project?.wireJob;
    final text:Null<String> = nextPlayer != null ? nextPlayer.sourceText() : cnc != null ? cnc.source : print != null
      ? print.source : wire?.specification?.program?.source;
    final nextGeneration = project?.generation ?? -1;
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
    final outcome = restartOutcome;
    if (outcome != null) {
      restartOutcome = null;
      restartNotice = outcome;
    }
    final failure = nextPlayer?.failure;
    if (failure != lastFailure) {
      lastFailure = failure;
      errorDetails = false;
    }
    if (following && nextPlayer != null && nextPlayer.currentLine > 0 && nextPlayer.currentLine != followedLine) {
      showLine(nextPlayer.currentLine);
    }
    model.show(text, nextPlayer?.currentLine ?? 0);
    nextPresentation.source = text;
    nextPresentation.generation = nextGeneration;
    nextPresentation.print = print != null;
    nextPresentation.running = simulation.isRunning();
    nextPresentation.line = nextPlayer?.currentLine ?? 0;
    nextPresentation.failure = failure;
    nextPresentation.held = nextPlayer != null && nextPlayer.held();
    nextPresentation.finished = nextPlayer != null && nextPlayer.finished();
    nextPresentation.started = nextPlayer != null && nextPlayer.hasStarted();
    nextPresentation.restart = nextPlayer != null && nextPlayer.canRestart();
    nextPresentation.speed = nextPlayer?.speedOverride ?? 1;
    nextPresentation.title = nextPlayer != null ? nextPlayer.title() : wire != null ? "WIRE PROGRAM" : null;
    nextPresentation.detail = nextPlayer?.statusDetail();
    var reportChanged = false;
    final mask = std.Diff.mask(presentation, nextPresentation);
    if (mask != 0) {
      presentation = nextPresentation;
      final nextStatus = CncStatus.fromPresentation(nextPresentation);
      if (statusState != nextStatus) statusState = nextStatus;
      final nextControls = CncControls.fromPresentation(nextPresentation);
      if (controlState != nextControls) controlState = nextControls;
      if (liveSpeed != nextPresentation.speed) liveSpeed = nextPresentation.speed;
      if (displayedFailure != nextPresentation.failure) displayedFailure = nextPresentation.failure;
    }
    final nextHeading = CncHeading(nextPlayer != null, nextPresentation.print, nextPresentation.title);
    if (headingState != nextHeading) headingState = nextHeading;
    if (nextHobbing != null) {
      reportData(nextHobbing, nextReport);
      final reportMask = std.Diff.mask(report.telemetry, nextReport.telemetry);
      if (report.measurement != nextReport.measurement) {
        report.measurement = nextReport.measurement;
        reportChanged = true;
      }
      if (reportMask != 0) {
        report.telemetry = nextReport.telemetry;
        reportChanged = true;
      }
    }
    final skipped = print != null && nextPlayer == null && simulation.isActive();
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
      ?printerLink:processkit.moonraker.PrinterLink,
      ?onPrinterChanged:() -> Void):View {
    return CncPanelView(this, simulation, tokens, printer, printerLink, onPrinterChanged);
  }

  internal function describe(simulation:ApplicationSimulation,
      tokens:ThemeTokens,
      printer:Null<String>,
      printerLink:Null<processkit.moonraker.PrinterLink>,
      onPrinterChanged:Null<() -> Void>):View {
    final style = fill();
    style.padding = Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = tokens.surface;
    // Reading the revision makes this description depend on the report's in-place edits.
    if (hobbing != null && reportRevision >= 0) return HobbingGearReport(report);
    final player = this.player;
    final text = source;
    final heading = Keyed("heading", TrackedScope("heading", () -> {
      final props = headingState;
      return EqualInputs<CncHeading>("label", props,
        value -> sectionTitle(value.printing ? "SIMULATED PRINT" : value.title ?? "CNC PROGRAM", tokens));
    }));
    final printerError = printerLink?.errorMessage();
    // A project with a print job can always reach its printer from here; a link outlives the project it was opened for.
    final linked = printer != null || printerError != null || headingState.printing;
    final link = Keyed("printer", printerBlock(printer, printerError, printerLink, onPrinterChanged, tokens));
    if (player == null) {
      final items = linked ? [link, heading] : [heading];
      if (text == null) {
        items.push(Keyed("empty", Text("This project has no machining or print program.", null,
          tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
      else {
        items.push(Keyed("status", printSkipped
          ? Text(toolpathkit.motion.PrintSessionProvider.SKIPPED, null, tokens.danger,
          TextStyleOverride.paragraph(TextWrap.WordCharacter)) : Text("Ready · Play to start")));
        items.push(Keyed("gcode", TrackedScope("preview-list", programList, fill())));
      }
      return Column(items, style);
    }
    final activePlayer = player;
    final failure = displayedFailure;
    final problem = failure == null ? null : ProgramErrorMessage.fromFailure(failure);
    final buttonsStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      rowGap = 6.0,
      wrapMode = LayoutWrapMode.Wrap
    };
    final buttons = Keyed("buttons", TrackedScope("controls", () -> {
      final controls = controlState, line = selectedLine;
      final hold = Button("Hold", null, () -> simulation.control(() -> activePlayer.hold()),
        holdBlocked(controls) == null);
      final resume = Button("Resume", null, () -> simulation.control(() -> activePlayer.resume()),
        controls.held && !controls.failed);
      final move = line > 0 ? activePlayer.firstMoveFrom(line) : 0;
      final blocked = restartBlocked(activePlayer, line, move, controls.restart);
      final restart = Tooltip(Button(line > 0 ? 'Restart at line $line' : "Restart at line", null,
        () -> restartAt(simulation, line, move), blocked == null),
        Text(blocked ?? 'Run the program again from line $move'),
        placement: TooltipPlacement.Below);
      final holdHelp = explained(hold, holdBlocked(controls)
        ?? "Feed hold: the machine slows to a stop on its path while the simulation runs on. Pause stops the simulation.");
      final resumeHelp = explained(resume, controls.held && !controls.failed ? "Carry on from where the feed was held"
        : "Resume ends a feed hold. The program is not held.");
      final rows = [Keyed("actions",
        Row([Keyed("hold", holdHelp), Keyed("resume", resumeHelp), Keyed("restart", restart)],
        buttonsStyle))];
      // A picked line that cannot restart says why without hovering; otherwise the last restart's result.
      final note = line > 0 && blocked != null ? blocked : restartNotice;
      if (note != null) {
        rows.push(Keyed("restart-note",
          Text(note, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
      if (!following) {
        rows.push(Keyed("follow", Button("Follow current line", null, () -> {
          following = true;
          showLine(presentation.line);
        })));
      }
      final controlsStyle = wide();
      controlsStyle.childGap = 6.0;
      return Column(rows, controlsStyle);
    }, wide()));
    final state = Keyed("status", LiveText("status", () -> statusText(statusState), null,
      problem == null ? null : tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter)));
    final speedReason = activePlayer.speedOverrideUnavailableReason();
    final speedRow = Keyed("speed", TrackedScope("speed", () -> {
      final speed = liveSpeed;
      final full = Button("100%", null, () -> simulation.control(() -> activePlayer.setSpeedOverride(1.0)),
        speedReason == null && speed != 1.0, accessibilityLabel: "Reset speed override to 100%");
      final label = Text('Speed override · ${Math.round(speed * 100)}%', null,
        speedReason == null ? tokens.textPrimary : tokens.textDisabled);
      final sliderStyle = LayoutStyle();
      sliderStyle.width = LayoutAxis.grow(100.0, 220.0);
      final slider = Slider("Speed override", speed, 0.05, 1.0, 0.05,
        value -> simulation.control(() -> activePlayer.setSpeedOverride(value)), sliderStyle, speedReason == null);
      final rowStyle = wide();
      rowStyle.childGap = 8.0;
      rowStyle.rowGap = 4.0;
      rowStyle.wrapMode = LayoutWrapMode.Wrap;
      rowStyle.childAlignY = LayoutAlignmentY.Center;
      final speedStyle = wide();
      speedStyle.childGap = 4.0;
      return Column([
        Keyed("label", label),
        Keyed("control", Row([
          Keyed("slider", slider),
          Keyed("full", explained(full, speedReason ?? "Return to the programmed feed"))
        ], rowStyle))
      ], speedStyle);
    }, wide()));
    final gcode = Keyed("gcode", TrackedScope("live-list", programList, fill()));
    final items:Array<Keyed> = linked ? [link, heading, state] : [heading, state];
    if (speedReason != null) {
      items.push(Keyed("cnc-speed-reason",
        Text(speedReason, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    if (problem != null) {
      items.push(Keyed("recovery",
        Text(problem.recovery, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      final reset = Button("Reset program", null, () -> {
        simulation.reset();
      });
      final details = Button(errorDetails ? "Hide technical details" : "Technical details",
        null,
        () -> {
          errorDetails = !errorDetails;
        });
      items.push(Keyed("recovery-actions",
        Row([Keyed("reset", reset), Keyed("details", details)], buttonsStyle)));
      if (errorDetails && failure != null) {
        items.push(Keyed("error-details",
          Text(failure, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
    }
    items.push(buttons);
    items.push(speedRow);
    items.push(gcode);
    return Column(items, style);
  }

  /** The state of the real printer and the orders it takes now; a disabled one says why on hover. */
  function printerBlock(printer:Null<String>,
      printerError:Null<String>,
      printerLink:Null<processkit.moonraker.PrinterLink>,
      onPrinterChanged:Null<() -> Void>,
      tokens:ThemeTokens):View {
    final rows = [
      Keyed("title", sectionTitle("REAL PRINTER", tokens)),
      Keyed("summary",
        Text("Printer: " + (printer ?? "Not connected"), null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ];
    if (printerError != null) {
      rows.push(Keyed("error",
        Text(printerError, null, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final note = mirrorNote;
    if (note != null) {
      rows.push(Keyed("mirror",
        Text(note, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final actions:Array<Keyed> = [];
    final changed:() -> Void = onPrinterChanged ?? () -> {};
    final controls = printerControls;
    if (controls != null) {
      final link = controls.link;
      final commands = controls.commands;
      function add(label:String, id:String, help:String):Void {
        actions.push(Keyed(id, explained(Button(label, null, () -> {
          commands.execute(id);
          changed();
        }, commands.get(id)?.isEnabled() ?? false), help)));
      }
      if (link.reconnecting()) add("Reconnect", "printer.reconnect", "Try to reach the printer again now");
      if (link.active()) {
        add("Disconnect", "printer.disconnect", "Close the link; a print goes on without it");
      }
      else {
        add("Connect", "printer.connect", "Connect to the address under Editor Settings > Machine > Printer");
        add("Open printer settings", "printer.settings", "Set the printer's address and its Klipper config file");
      }
      if (headingState.printing) {
        add("Upload & print…", "printer.send",
          link.sendProgress() != null ? "A program is still being sent."
          : link.connecting() ? "The printer has not answered yet."
          : link.printing() ? "The printer is already printing." : "Send this program to the printer and start it");
      }
      add("Pause print", "printer.pause", link.pauseBlocked() ?? "Pause the print on the real printer");
      add("Resume print", "printer.resume", link.resumeBlocked() ?? "Resume the print on the real printer");
      add("Cancel print…", "printer.cancel", link.cancelBlocked() ?? "End the print on the real printer");
    }
    if (printerLink != null && printerLink.dismissable()) {
      actions.push(Keyed("dismiss",
        Button("Dismiss", null, () -> {
          printerLink.clearError();
          changed();
        })));
    }
    if (actions.length > 0) {
      final rowStyle = wide();
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      rowStyle.wrapMode = LayoutWrapMode.Wrap;
      rows.push(Keyed("actions", Row(actions, rowStyle)));
    }
    final blockStyle = wide();
    blockStyle.childGap = 4.0;
    return Column(rows, blockStyle);
  }

  static function sectionTitle(text:String, tokens:ThemeTokens):View return Text(text, null, tokens.textSecondary,
    TextStyleOverride.text(Length.px(11.0), Length.px(0.8)));

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  /** Why the feed cannot be held now, or null when it can. */
  static function holdBlocked(controls:CncControls):Null<String> {
    return controls.failed ? "The program stopped with an error. Reset it to run again."
      : controls.held ? "The feed is already held."
      : controls.finished ? "The program has finished."
      : !controls.started ? "The program has not started. Press Play to run it." : null;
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
    final where = move == line ? 'line $line' : 'line $move, the first move after line $line';
    final next = simulation.isRunning() ? "" : " Press Play to run it.";
    restartNotice = 'Restarting at $where…';
    following = true;
    followedLine = 0;
    simulation.control(() -> {
      restartOutcome = simulation.restartToolpath(line) ? 'Restarted at $where.$next'
        : 'Could not restart at line $line: the machine is not ready.';
    });
  }

  static function statusText(value:CncStatus):String {
    final problem = value.failure == null ? null : ProgramErrorMessage.fromFailure(value.failure);
    return problem != null ? problem.title + (value.line > 0 ? ' · line ${value.line}' : "")
      : (value.finished ? "Completed" : !value.started ? "Ready" : !value.running ? "Paused"
      : value.held ? "Held" : "Running") + (value.line > 0 ? ' · line ${value.line}' : "")
      + value.detail + ' · speed ${Math.round(value.speed * 100)}%';
  }

  function programList():View {
    final style = fill();
    style.clipVertical = true;
    final list = ListView(model, style, scroll, 300.0, selectedLine - 1, index -> {
      selectedLine = index + 1;
      restartNotice = null;
      if (player != null) following = false;
    }, itemMetadata: model, onScroll: _ -> if (player != null && following) following = false);
    return list;
  }

  static function reportData(player:hobber.session.HobbingProgramPlayer, data:HobbingReportData):Void {
    final stock = player.stock;
    final telemetry = data.telemetry;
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
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }

  static function wide():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.grow();
    return style;
  }
}

/**
 * A program's G-code lines, numbered, with the executing line tinted. Observable, so the list, which keeps its rows
 * while nothing they read changed, shows a replaced program and follows the executing line. `CncPanel.update` writes it
 * between builds.
 */
private class GcodeListModel implements ListViewModel implements ListViewItemMetadata implements Observable {
  var lines:Array<String> = [];
  var source:Null<String>;
  var running = 0;

  public function new() {}

  public function show(source:Null<String>, running:Int):Void {
    if (source != this.source) {
      this.source = source;
      lines = source?.split("\n") ?? [];
    }
    if (running != this.running) this.running = running;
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
    final line = lines[index].trim();
    return 'Line ${index + 1}: ' + (line == "" ? "blank" : line);
  }

  public function enabledAt(index:Int):Bool return true;

  public function buildItem(index:Int):View
    return GcodeRow('${index + 1}'.padStart(5, " ") + "  " + lines[index], index + 1 == running);
}

/** One numbered line of the program. */
private struct GcodeRow implements View {

  public function new(final label:String, final executing:Bool) {}

  public function build(context:BuildContext):ViewRoot {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(CncPanel.ROW_HEIGHT),
      padding = Insets(6.0, 2.0, 6.0, 2.0),
      childAlignY = LayoutAlignmentY.Center
    };
    if (executing) style.background = context.theme.tokens.surfaceSunken;
    // One row holds one line: a line longer than the dock ends in an ellipsis.
    return Row([Keyed("text", MiddleEllipsisText(label, false))], style).build(context);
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
  public function new(public var live:Bool, public var printing:Bool, public var title:Null<String>) {}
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
    final result = CncStatus {
      line = value.line,
      failure = value.failure,
      finished = value.finished,
      started = value.started,
      running = value.running,
      held = value.held,
      detail = value.detail,
      speed = value.speed
    };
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
    final result = CncControls {
      held = value.held,
      failed = value.failure != null,
      restart = value.restart,
      started = value.started,
      finished = value.finished
    };
    return result;
  }
}

private struct CncPanelView implements View {
  public function new(final panel:CncPanel,
      final simulation:ApplicationSimulation,
      final tokens:ThemeTokens,
      final printer:Null<String>,
      final printerLink:Null<processkit.moonraker.PrinterLink>,
      final onPrinterChanged:Null<() -> Void>) {}
  public function build(context:BuildContext):ViewRoot {
    return panel.describe(simulation, tokens, printer, printerLink, onPrinterChanged).build(context);
  }
}
