package app.editor;

import haxeon.ui.core.RootInputs;
import Observable;

import app.ApplicationSimulation;
import app.ProgramErrorMessage;
import app.ProjectDocumentSession;
import Diffable;
import Equatable;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.component.EqualChild;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.component.BoundText;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.WidgetId;
import haxeon.ui.core.Key;
import haxeon.ui.LayoutNode.LayoutVisualKind;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.KeyedView;
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.Text;

/**
 * The CNC dock panel: the running program's G-code with the executing line marked and followed,
 * feed hold and resume, restart from a chosen line, and a speed override.
 */
class CncPanel implements Observable {
  public static inline final ROW_HEIGHT = 20.0;
  final scroll = new ScrollController();
  final model = new GcodeListModel();
  /** The line the operator picked to restart at; 0 for none. */
  public var selectedLine(default, null):Int = 0;
  var followedLine = 0;
  var source:Null<String>;
  var generation = -1;
  var errorDetails = false;
  var lastFailure:Null<String>;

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
  var player:Null<app.ToolpathPlayer>;
  var hobbing:Null<app.HobbingProgramPlayer>;
  final binding:CncPanelBuildBinding = new CncPanelBuildBinding();

  public function new() {
  }

  function requestPatch():Void {
    var context = binding.context, id = binding.id;
    if (context != null && id != null) context.requestPatch(id);
  }

  /** Sample execution and advance following before checking retained dependencies. */
  public function update(simulation:ApplicationSimulation, ?project:ProjectDocumentSession):Void {
    var nextPlayer = simulation.toolpathPlayer(), nextHobbing = simulation.hobbingPlayer();
    var cnc = project == null ? null : project.cncJob, print = project == null ? null : project.printJob;
    var text = nextPlayer != null ? nextPlayer.sourceText() : cnc != null ? cnc.source : print != null ? print.source : null;
    var nextGeneration = project == null ? -1 : project.generation;
    if (source != text || generation != nextGeneration) {
      source = text;
      generation = nextGeneration;
      selectedLine = 0;
      followedLine = 0;
      scroll.jumpTo(0, 0);
    }
    var failure = nextPlayer == null ? null : nextPlayer.failure;
    if (failure != lastFailure) {
      lastFailure = failure;
      errorDetails = false;
    }
    if (nextPlayer != null && nextPlayer.currentLine > 0 && nextPlayer.currentLine != followedLine) {
      followedLine = nextPlayer.currentLine;
      scroll.jumpTo(scroll.offsetX, Math.max(0.0, (followedLine - 4) * ROW_HEIGHT));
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
    var mask = haxeon.Diff.mask(presentation, nextPresentation);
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
      var reportMask = haxeon.Diff.mask(report.telemetry, nextReport.telemetry);
      if (report.measurement != nextReport.measurement) {
        report.measurement = nextReport.measurement;
        reportChanged = true;
      }
      if (reportMask != 0) {
        report.telemetry = nextReport.telemetry;
        reportChanged = true;
      }
    }
    player = nextPlayer;
    hobbing = nextHobbing;
    if (reportChanged) requestPatch();
  }

  /** Describe the last explicit update; `printer` supplies the connected device's current summary, if any. */
  public function build(
    simulation:ApplicationSimulation,
    tokens:ThemeTokens,
    ?printer:String
  ):View {
    return new CncPanelView(this, simulation, tokens, printer);
  }

  function describe(simulation:ApplicationSimulation, tokens:ThemeTokens, printer:Null<String>):View {
    var style = fill();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = tokens.surface;
    if (hobbing != null) return new HobbingGearReport(report);
    var player = this.player, text = source;
    var heading = new KeyedView("heading", new TrackedScope("heading", () -> {
      var props = headingState;
      return new EqualChild<CncHeading>("label", props, (value, _) -> new Text(
        value.live ? value.title : value.printing ? "PRINT PROGRAM" : "CNC PROGRAM",
        null, tokens.textSecondary, TextStyleOverride.text(11.0, 0.8)));
    }));
    var link = new KeyedView("printer", new Text(printer == null ? "" : "Printer: " + printer));
    var linked = printer != null;
    if (player == null) {
      var items = [heading];
      if (linked) items.push(link);
      if (text == null) items.push(new KeyedView("empty", new Text("This project has no machining or print program.")));
      else {
        items.push(new KeyedView("status", new Text("Ready · Play to start")));
        items.push(new KeyedView("gcode", new TrackedScope("preview-list", () -> {
          model.show(text, 0, tokens.selectionField);
          return programList();
        }, fill())));
      }
      return new Column("cnc-panel", items, style);
    }
    var failure = displayedFailure;
    var problem = failure == null ? null : ProgramErrorMessage.fromFailure(failure);
    var buttonsStyle = new LayoutStyle();
    buttonsStyle.width = LayoutAxis.grow();
    buttonsStyle.childGap = 6.0;
    var buttons = new KeyedView("buttons", new TrackedScope("controls", () -> {
      var controls = controlState, line = selectedLine;
      var hold = new Button("Hold", null, () -> simulation.control(() -> player.hold()), "cnc-hold", !controls.held && !controls.failed);
      var resume = new Button("Resume", null, () -> simulation.control(() -> player.resume()), "cnc-resume", controls.held && !controls.failed);
      var restart = new Button(line > 0 ? 'Restart at line $line' : "Restart at line", null, () -> {
        var selected = selectedLine;
        if (selected > 0) simulation.control(() -> player.restartFromLine(selected));
      }, "cnc-restart", line > 0 && controls.restart);
      return new Row("cnc-buttons",
        [new KeyedView("hold", hold), new KeyedView("resume", resume), new KeyedView("restart", restart)], buttonsStyle);
    }, wide()));
    var state = new KeyedView("status", new BoundText("status", () -> statusText(statusState)));
    var speedRow = new KeyedView("speed", new TrackedScope("speed", () -> new Slider("cnc-speed", "Speed override",
      liveSpeed, 0.05, 2.0, 0.05, value -> simulation.control(() -> player.setSpeedOverride(value))), wide()));
    var gcode = new KeyedView("gcode", new TrackedScope("live-list", () -> {
      model.show(text ?? "", liveLine, tokens.selectionField);
      return programList();
    }, fill()));
    var items:Array<KeyedView> = [heading, state];
    if (problem != null) {
      items.push(new KeyedView("recovery", new Text(problem.recovery)));
      var reset = new Button("Reset program", null, () -> {simulation.reset();
      }, "cnc-reset");
      var details = new Button(
        errorDetails ? "Hide technical details" : "Technical details",
        null,
        () -> {errorDetails = !errorDetails;},
        "cnc-error-details"
      );
      items.push(new KeyedView(
        "recovery-actions",
        new Row("cnc-recovery", [new KeyedView("reset", reset), new KeyedView("details", details)], buttonsStyle)
      ));
      if (errorDetails) items.push(new KeyedView("error-details", new Text(failure)));
    }
    if (linked) items.push(link);
    items.push(buttons);
    items.push(speedRow);
    items.push(gcode);
    return new Column("cnc-panel", items, style);
  }

  static function statusText(value:CncStatus):String {
    var problem = value.failure == null ? null : ProgramErrorMessage.fromFailure(value.failure);
    return problem != null ? problem.title + (value.line > 0 ? ' · line ${value.line}' : "")
      : (value.finished ? "Completed" : !value.started ? "Ready" : !value.running ? "Paused"
        : value.held ? "Held" : "Running") + (value.line > 0 ? ' · line ${value.line}' : "")
        + value.detail + ' · speed ${Math.round(value.speed * 100)}%';
  }

  function programList():View {
    var style = fill();
    style.clipVertical = true;
    var list = new ListView("cnc-gcode", model, style, scroll, 300.0, selectedLine - 1, index -> {
      selectedLine = index + 1;
    });
    list.selectionProvider = () -> selectedLine - 1;
    return list;
  }

  static function reportData(player:app.HobbingProgramPlayer, data:HobbingReportData):Void {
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
private class GcodeListModel implements ListViewModel {
  var lines:Array<String> = [];
  var source:Null<String>;
  var running = 0;
  var tint:Null<Color> = null;

  public function new() {
  }

  public function show(source:String, running:Int, tint:Color):Void {
    if (source != this.source) this.lines = source.split("\n");
    this.source = source;
    this.running = running;
    this.tint = tint;
  }

  public function count():Int return lines.length;
  public function keyAt(index:Int):String return 'line-$index';
  public function estimatedExtent():Float return CncPanel.ROW_HEIGHT;
  public function extentIsUniform():Bool return true;
  public function extentAt(index:Int):Float return CncPanel.ROW_HEIGHT;
  public function extentRevisionAt(index:Int):Int return 0;
  public function totalExtent():Null<Float> return lines.length * CncPanel.ROW_HEIGHT;

  public function buildItem(index:Int):View {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.fixed(CncPanel.ROW_HEIGHT);
    style.padding = new Insets(6.0, 2.0, 6.0, 2.0);
    if (index + 1 == running && tint != null) style.background = tint;
    return new Text(StringTools.lpad(Std.string(index + 1), " ", 5) + "  " + lines[index], style);
  }
}

private class CncPanelBuildBinding {
  public var context:Null<BuildContext>;
  public var id:Null<WidgetId>;
  public function new() {}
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
    this.live = live; this.printing = printing; this.title = title;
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
    line = 0; failure = null; finished = false; started = false; running = false; held = false;
    detail = null; speed = 1.0;
  }
  public static function fromPresentation(value:CncPresentation):CncStatus {
    var result = new CncStatus();
    result.line = value.line; result.failure = value.failure; result.finished = value.finished;
    result.started = value.started; result.running = value.running; result.held = value.held;
    result.detail = value.detail; result.speed = value.speed;
    return result;
  }
}

private struct CncControls implements Equatable {
  public var held:Bool;
  public var failed:Bool;
  public var restart:Bool;
  public function new() { held = false; failed = false; restart = false; }
  public static function fromPresentation(value:CncPresentation):CncControls {
    var result = new CncControls();
    result.held = value.held; result.failed = value.failure != null; result.restart = value.restart;
    return result;
  }
}

@:access(app.editor.CncPanel) private class CncPanelView implements View {
  final panel:CncPanel;
  final simulation:ApplicationSimulation;
  final tokens:ThemeTokens;
  final printer:Null<String>;
  public function new(panel:CncPanel, simulation:ApplicationSimulation, tokens:ThemeTokens, printer:Null<String>) {
    this.panel = panel;
    this.simulation = simulation;
    this.tokens = tokens;
    this.printer = printer;
  }
  public function build(context:BuildContext, ?inputs:RootInputs):RenderNode {
    return context.withScope(new Key("cnc-panel"), () -> {
      var id = context.id("content");
      panel.binding.context = context;
      panel.binding.id = id;
      return context.selfUpdating(id, () -> {
        var root = new RenderNode(id, LayoutVisualKind.Box, CncPanel.fill());
        root.add(panel.describe(simulation, tokens, printer).build(context));
        return root;
      });
    });
  }
}
