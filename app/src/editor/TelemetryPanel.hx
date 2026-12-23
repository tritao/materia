package app.editor;

import app.ApplicationPresentationSnapshot;
import app.ApplicationSimulation;
import app.WorkforceSessionProvider;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.animation.Animation;
import haxeon.ui.animation.AnimationScheduler;
import haxeon.ui.animation.AnimationScheduler.AnimationHandle;
import haxeon.ui.component.LiveText;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.plotting.PlotModel;
import haxeon.ui.plotting.PlotModel.PlotPoint;
import haxeon.ui.plotting.PlotModel.PlotSeries;
import haxeon.ui.plotting.PlotView;
import haxeon.ui.style.StyleType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import humankit.sim.HumanWorkerSignals;
import std.Equatable;
import std.Observable;

/** Builds the telemetry dock panel around its retained plot model. */
class TelemetryPanel implements Observable {
  /** How many of the latest frames the live plot keeps: four seconds at 60 Hz. */
  static inline final FRAME_WINDOW = 240;
  /** The plot keeps this height, and the panel scrolls what does not fit under it. */
  static inline final PLOT_HEIGHT = 160.0;
  final model:PlotModel;
  final demo:Bool;
  final frameTime = new PlotSeries("frame-time", "Editor frame time", Color.rgba(0.28, 0.75, 0.98, 1.0), 2.0);
  @:unobservable var samples:Array<PlotPoint> = [];
  /** Seconds sampled so far, the live plot's x axis. */
  @:unobservable var sampledSeconds = 0.0;
  /** Whether there are enough samples to draw a line. */
  var plotted = false;
  /** Mean and longest of the plotted frame times, milliseconds. */
  var meanMilliseconds = 0.0;
  var peakMilliseconds = 0.0;

  public function new(demo:Bool = false) {
    this.demo = demo;
    model = new PlotModel();
    model.addSeries(frameTime);
    if (demo) {
      var gpuTime = new PlotSeries("gpu-time", "GPU submission", Color.rgba(0.78, 0.45, 0.98, 1.0), 2.0);
      for (index in 0...64) {
        frameTime.add(new PlotPoint(index, 10.0 + Math.sin(index * 0.24) * 2.2));
        gpuTime.add(new PlotPoint(index, 4.0 + Math.cos(index * 0.19) * 1.2));
      }
      model.addSeries(gpuTime);
      plotted = true;
    } else model.setRange(null, null, 0.0, null);
  }

  /** Adds the time between two drawn frames to the live plot. */
  function recordFrame(seconds:Float):Void {
    if (seconds <= 0.0) return;
    sampledSeconds += seconds;
    samples.push(new PlotPoint(sampledSeconds, seconds * 1000.0));
    if (samples.length > FRAME_WINDOW) samples.shift();
    var total = 0.0, peak = 0.0;
    for (sample in samples) {
      total += sample.y;
      peak = Math.max(peak, sample.y);
    }
    meanMilliseconds = total / samples.length;
    peakMilliseconds = peak;
    frameTime.setPoints(samples);
    plotted = samples.length > 1;
  }

  function frameCaption(running:Bool):String {
    if (!plotted) return running ? "Recording frame times…" : "Press Play to record live frame times.";
    return "Editor frame time · mean " + tenths(meanMilliseconds) + " ms · longest " + tenths(peakMilliseconds) + " ms";
  }

  static function tenths(value:Float):String return '${Math.fround(value * 10) / 10}';

  static function hundredths(value:Float):String return '${Math.fround(value * 100) / 100}';

  /** Colours come from the caller on every build; worker and snapshot data is read from observable simulation fields. */
  public function build(frame:Void->Null<ApplicationPresentationSnapshot>,
      surface:Color,
      textSecondary:Color,
      ?simulation:ApplicationSimulation):View {
    var style = fillStyle();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.background = surface;
    var plotStyle = fillStyle();
    plotStyle.height = LayoutAxis.fixed(PLOT_HEIGHT);
    var plot = new TrackedScope("frame-plot", () -> plotted ? new PlotView(model, plotStyle, "Frame telemetry")
      : new Column([]));
    var header = new Keyed("heading",
      new Text("TELEMETRY", null, textSecondary, TextStyleOverride.text(Length.px(11.0), Length.px(0.8))));
    var caption = new Keyed("caption",
      demo ? new Text("Demo frame time · GPU submission") : new TrackedScope("frame-caption", () -> {
        var running = simulation?.isRunning() ?? false;
        return new FrameTimeProbe(running, recordFrame, () -> frameCaption(running));
      }));
    var physics = new Keyed("physics-revision", new LiveText("physics", () -> {
      var snapshot = frame();
      return snapshot == null ? "Physics snapshot unavailable"
        : nativekit.sim.SimulationCheck.label(snapshot.fidelity)
        + (snapshot.fidelity == nativekit.sim.SimulationFidelity.Kinematic ? " geometry sample " : " step ")
        + snapshot.revision + " · time " + hundredths(snapshot.simulationTime) + " s";
    }));
    var workers = new Keyed("workers", new TrackedScope("worker-structure", () -> {
      var groups:Array<Keyed> = [];
      if (simulation != null) {
        final activeSimulation = simulation;
        for (workerId in WorkforceSessionProvider.workerIds(activeSimulation)) {
          var id = workerId;
          var cachedFrame:Null<ApplicationPresentationSnapshot> = null;
          var cachedSignals:Null<HumanWorkerSignals> = null;
          var signalsReady = false;
          function workerSignals():Null<HumanWorkerSignals> {
            var next = frame();
            if (!signalsReady || cachedFrame != next) {
              cachedFrame = next;
              cachedSignals = WorkforceSessionProvider.signals(activeSimulation, id);
              signalsReady = true;
            }
            return cachedSignals;
          }
          groups.push(new Keyed("worker-" + id, new TrackedScope("worker-lines", () -> {
            var signals = workerSignals();
            var robots:Array<String> = [];
            if (signals != null) for (robotId in activeSimulation.simulatedRobotIds())
              if (signals.separation.get(robotId) != null) robots.push(robotId);
            var key = [for (robot in robots) robot.length + ":" + robot].join("");
            return new EqualInputs<TelemetryStructure>("rows", new TelemetryStructure(key), _ -> {
              var rows:Array<Keyed> = [new Keyed("step", new LiveText("step", () -> {
                frame();
                return workerLine(activeSimulation, id);
              })), new Keyed("problems", new TrackedScope("problems", () -> {
                frame();
                return new WorkerProblems(workerProblems(activeSimulation, id));
              })),
                new Keyed("zones", new LiveText("zones", () -> {
                var value = workerSignals();
                return "Zones: " + (value == null || value.zones.length == 0 ? "—" : value.zones.join(", "));
              }))];
              for (robotId in robots) {
                var robot = robotId;
                rows.push(new Keyed("robot-" + robot, new LiveText("separation", () -> {
                  var current = workerSignals();
                  var distance = current == null ? null : current.separation.get(robot);
                  return robot + " separation: " + (distance == null ? "—" : hundredths(distance) + " m");
                })));
              }
              var groupStyle = new LayoutStyle();
              groupStyle.childGap = 8.0;
              return new Column(rows, groupStyle);
            });
          })));
        }
      }
      return new Column(groups);
    }));
    var contentStyle = new LayoutStyle();
    contentStyle.width = LayoutAxis.stretch();
    contentStyle.height = LayoutAxis.fit();
    contentStyle.childGap = 6.0;
    // The caption says what the plot is, so it stays above it, in view in a short dock too.
    return new ScrollView(new Column([header, caption, new Keyed("plot", plot), physics, workers], contentStyle), style,
      label: "Telemetry");
  }

  static function workerLine(simulation:ApplicationSimulation, id:String):String {
    var worker = WorkforceSessionProvider.worker(simulation, id);
    var step = worker == null ? null : worker.currentStep();
    return id + " · step " + (step == null ? "done" : '${step + 1}');
  }

  /** Why the worker's job failed, and what its session warned about, a line each. */
  static function workerProblems(simulation:ApplicationSimulation, id:String):String {
    var worker = WorkforceSessionProvider.worker(simulation, id);
    var failure = worker == null ? null : worker.currentJobFailure();
    var warnings = WorkforceSessionProvider.warnings(simulation, id);
    return (failure == null ? [] : [failure]).concat(warnings).join("\n");
  }

  static function fillStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.grow();
    return style;
  }
}

/** The live caption, which also samples the interface's frame clock while it is mounted and `running`. */
private class FrameTimeProbe implements Stateful<FrameTimeSampler> {
  public static final Kind = new StyleType("frame-time-probe");

  final running:Bool;
  final record:Float->Void;
  final caption:Void->String;

  public function new(running:Bool, record:Float->Void, caption:Void->String) {
    this.running = running;
    this.record = record;
    this.caption = caption;
  }

  public function kind():StyleType return Kind;

  public function createState(context:BuildContext):FrameTimeSampler
    return new FrameTimeSampler(context.animations, record);

  public function body(context:BuildContext, sampler:FrameTimeSampler):ViewRoot {
    sampler.sample(running);
    return new LiveText("frame-time", () -> caption()).build(context);
  }
}

/** Receives the time of every drawn frame while sampling. */
private class FrameTimeSampler implements Animation implements Disposable {
  final scheduler:AnimationScheduler;
  final record:Float->Void;
  var handle:Null<AnimationHandle> = null;

  public function new(scheduler:AnimationScheduler, record:Float->Void) {
    this.scheduler = scheduler;
    this.record = record;
  }

  public function sample(on:Bool):Void {
    var current = handle;
    if (on && current == null) handle = scheduler.track(this);
    else if (!on && current != null) {
      current.cancel();
      handle = null;
    }
  }

  public function advance(deltaSeconds:Float):Bool {
    record(deltaSeconds);
    return true;
  }

  public function dispose():Void sample(false);
}

/** A worker's failure and warnings in the theme's danger colour; nothing when there are none. */
private struct WorkerProblems implements Component implements Equatable {
  public static final Kind = new StyleType("telemetry-worker-problems");

  final text:String;

  public function new(text:String) this.text = text;

  public function kind():StyleType return Kind;

  public function body(context:BuildContext):ViewRoot {
    if (text.length == 0) return new Column([]).build(context);
    return new Text(text, null, context.theme.tokens.danger,
      TextStyleOverride.paragraph(TextWrap.WordCharacter)).build(context);
  }
}

private struct TelemetryStructure implements Equatable {
  public var key:String;
  public function new(key:String) this.key = key;
}
