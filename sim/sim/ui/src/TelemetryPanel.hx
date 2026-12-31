package materia.sim.ui;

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
import materia.sim.ui.SimulationCapabilities.TelemetrySection;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import std.Observable;

/** Builds the telemetry dock panel around its retained plot model. */
class TelemetryPanel implements Observable {
  /** How many of the latest frames the live plot keeps: four seconds at 60 Hz. */
  static inline final FRAME_WINDOW = 240;
  /** The plot keeps this height, and the panel scrolls what does not fit under it. */
  static inline final PLOT_HEIGHT = 160.0;
  final model:PlotModel;
  final frameTime = PlotSeries("frame-time", "Editor frame time", Color.rgba(0.28, 0.75, 0.98, 1.0), 2.0);
  @:unobservable var samples:Array<PlotPoint> = [];
  /** Seconds sampled so far, the live plot's x axis. */
  @:unobservable var sampledSeconds = 0.0;
  /** Whether there are enough samples to draw a line. */
  var plotted = false;
  /** Mean and longest of the plotted frame times, milliseconds. */
  var meanMilliseconds = 0.0;
  var peakMilliseconds = 0.0;

  final sections:Array<TelemetrySection>;

  public function new(final demo:Bool = false, ?sections:Array<TelemetrySection>) {
    this.sections = sections ?? [];
    model = PlotModel();
    model.addSeries(frameTime);
    if (demo) {
      final gpuTime = PlotSeries("gpu-time", "GPU submission", Color.rgba(0.78, 0.45, 0.98, 1.0), 2.0);
      for (index in 0...64) {
        frameTime.add(PlotPoint(index, 10.0 + Math.sin(index * 0.24) * 2.2));
        gpuTime.add(PlotPoint(index, 4.0 + Math.cos(index * 0.19) * 1.2));
      }
      model.addSeries(gpuTime);
      plotted = true;
    } else {
      model.setRange(null, null, 0.0, null);
    }
  }

  /** Adds the time between two drawn frames to the live plot. */
  function recordFrame(seconds:Float):Void {
    if (seconds <= 0.0) return;
    sampledSeconds += seconds;
    samples.push(PlotPoint(sampledSeconds, seconds * 1000.0));
    if (samples.length > FRAME_WINDOW) samples.shift();
    var total = 0.0;
    var peak = 0.0;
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

  static function tenths(value:Float):String return '${value.roundTo(1)}';

  static function hundredths(value:Float):String return '${value.roundTo(2)}';

  /** Colours come from the caller on every build; section and snapshot data is read from observable simulation fields. */
  public function build(frame:() -> Null<SimulationFrameSummary>,
      surface:Color,
      textSecondary:Color,
      ?simulation:SimulationControlSurface):View {
    final style = fillStyle();
    style.padding = Insets(12.0, 12.0, 12.0, 12.0);
    style.background = surface;
    final plotStyle = fillStyle();
    plotStyle.height = LayoutAxis.fixed(PLOT_HEIGHT);
    final plot = TrackedScope("frame-plot", () -> plotted ? PlotView(model, plotStyle, "Frame telemetry")
      : Column([]));
    final header = Keyed("heading",
      Text("TELEMETRY", null, textSecondary, TextStyleOverride.text(Length.px(11.0), Length.px(0.8))));
    final caption = Keyed("caption",
      demo ? Text("Demo frame time · GPU submission") : TrackedScope("frame-caption", () -> {
        final running = simulation?.isRunning() ?? false;
        return FrameTimeProbe(running, recordFrame, () -> frameCaption(running));
      }));
    final physics = Keyed("physics-revision", LiveText("physics", () -> {
      final snapshot = frame();
      return if (snapshot == null) "Physics snapshot unavailable"
        else materia.sim.SimulationCheck.label(snapshot.fidelity)
        + (if (snapshot.fidelity == materia.sim.SimulationFidelity.Kinematic) " geometry sample " else " step ")
        + snapshot.revision + " · time " + hundredths(snapshot.simulationTime) + " s";
    }));
    final added:Array<Keyed> = [];
    if (simulation != null) {
      for (index => section in sections) added.push(Keyed("section-" + index, section.build(simulation, frame)));
    }
    final contentStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit(), childGap = 6.0};
    // The caption says what the plot is, so it stays above it, in view in a short dock too.
    return ScrollView(Column([header, caption, Keyed("plot", plot), physics, Keyed("sections", Column(added))],
      contentStyle), style,
      label: "Telemetry");
  }

  static function fillStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }
}

/** The live caption, which also samples the interface's frame clock while it is mounted and `running`. */
private struct FrameTimeProbe implements Stateful<FrameTimeSampler> {
  public static final Kind = StyleType("frame-time-probe");

  public function new(final running:Bool, final record:(Float) -> Void, final caption:() -> String) {}

  public function kind():StyleType return Kind;

  public function createState(context:BuildContext):FrameTimeSampler
    return FrameTimeSampler(context.animations, record);

  public function body(context:BuildContext, sampler:FrameTimeSampler):ViewRoot {
    sampler.sample(running);
    return LiveText("frame-time", () -> caption()).build(context);
  }
}

/** Receives the time of every drawn frame while sampling. */
private class FrameTimeSampler implements Animation implements Disposable {
  var handle:Null<AnimationHandle> = null;

  public function new(final scheduler:AnimationScheduler, final record:(Float) -> Void) {}

  public function sample(on:Bool):Void {
    final current = handle;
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
