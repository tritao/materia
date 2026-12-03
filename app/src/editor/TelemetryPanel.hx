package app.editor;

import Equatable;
import app.ApplicationPresentationSnapshot;
import app.ApplicationSimulation;
import humankit.sim.HumanWorkerSignals;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.component.EqualChild;
import haxeon.ui.component.BoundText;
import haxeon.ui.plotting.PlotModel;
import haxeon.ui.plotting.PlotModel.PlotPoint;
import haxeon.ui.plotting.PlotModel.PlotSeries;
import haxeon.ui.widgets.KeyedView;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.plotting.PlotView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.core.TextStyleOverride;

/** Builds the telemetry dock panel around its retained plot model. */
class TelemetryPanel {
  final model:PlotModel;
  final demo:Bool;

  public function new(demo:Bool = false) {
    this.demo = demo;
    model = new PlotModel();
    var frameTime = new PlotSeries("frame-time", "Frame time", Color.rgba(0.28, 0.75, 0.98, 1.0), 2.0);
    var gpuTime = new PlotSeries("gpu-time", "GPU submission", Color.rgba(0.78, 0.45, 0.98, 1.0), 2.0);
    if (demo) for (index in 0...64) {
      frameTime.add(new PlotPoint(index, 10.0 + Math.sin(index * 0.24) * 2.2));
      gpuTime.add(new PlotPoint(index, 4.0 + Math.cos(index * 0.19) * 1.2));
    }
    model.addSeries(frameTime);
    model.addSeries(gpuTime);
  }

  /** Colours come from the caller on every build; worker and snapshot data is read from observable simulation fields. */
  public function build(
    frame:Void->Null<ApplicationPresentationSnapshot>,
    surface:Color,
    textSecondary:Color,
    ?simulation:ApplicationSimulation
  ):View {
    var style = fillStyle();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.background = surface;
    var plotStyle = fillStyle();
    plotStyle.height = LayoutAxis.grow();
    var plot = new PlotView("frame-telemetry", model, plotStyle, "Frame telemetry");
    var header = new KeyedView("heading", new Text("TELEMETRY", null, textSecondary, TextStyleOverride.text(11.0, 0.8)));
    var caption = new KeyedView("caption", new Text(demo ? "Demo frame time · GPU submission" : "Telemetry is available when a runtime is active"));
    var physics = new KeyedView("physics-revision", new BoundText("physics", () -> {
      var snapshot = frame();
      return snapshot == null ? "Physics snapshot unavailable"
        : "Physics step " + snapshot.revision + " · time " + Std.string(snapshot.simulationTime) + " s";
    }));
    var workers = new KeyedView("workers", new TrackedScope("worker-structure", () -> {
      var groups:Array<KeyedView> = [];
      if (simulation != null) for (workerId in simulation.humanWorkerIds()) {
        var id = workerId;
        var cachedFrame:Null<ApplicationPresentationSnapshot> = null;
        var cachedSignals:Null<HumanWorkerSignals> = null;
        var signalsReady = false;
        function workerSignals():Null<HumanWorkerSignals> {
          var next = frame();
          if (!signalsReady || cachedFrame != next) {
            cachedFrame = next;
            cachedSignals = simulation.humanSignals(id);
            signalsReady = true;
          }
          return cachedSignals;
        }
        groups.push(new KeyedView("worker-" + id, new TrackedScope("worker-lines", () -> {
          var signals = workerSignals();
          var robots:Array<String> = [];
          if (signals != null) for (robotId in simulation.simulatedRobotIds())
            if (signals.separation.get(robotId) != null) robots.push(robotId);
          var key = [for (robot in robots) robot.length + ":" + robot].join("");
          return new EqualChild<TelemetryStructure>("rows", new TelemetryStructure(key), (_, _) -> {
            var rows:Array<KeyedView> = [
              new KeyedView("step", new BoundText("step", () -> { frame(); return workerLine(simulation, id); })),
              new KeyedView("zones", new BoundText("zones", () -> {
                var value = workerSignals();
                return "Zones: " + (value == null ? "—" : value.zones.join(", "));
              }))
            ];
            for (robotId in robots) {
              var robot = robotId;
              rows.push(new KeyedView("robot-" + robot, new BoundText("separation", () -> {
                var current = workerSignals();
                var distance = current == null ? null : current.separation.get(robot);
                return robot + " separation: " + Std.string(distance) + " m";
              })));
            }
            var groupStyle = new LayoutStyle();
            groupStyle.childGap = 8.0;
            return new Column("worker-lines", rows, groupStyle);
          });
        })));

      }
      return new Column("workers", groups);
    }));
    return new Column("telemetry-panel", [header, new KeyedView("plot", plot), caption, physics, workers], style);
  }

  static function workerLine(simulation:ApplicationSimulation, id:String):String {
    var worker = simulation.humanWorker(id);
    var step = worker == null ? null : worker.currentStep();
    var failure = worker == null ? null : worker.currentJobFailure();
    var warnings = simulation.humanWarnings(id);
    return id + " · step " + (step == null ? "done" : Std.string(step + 1)) + (failure
    == null ? "" : " · " + failure) + (warnings.length == 0 ? "" : " · " + warnings.join("; "));
  }

  static function fillStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.grow();
    return style;
  }
}

private struct TelemetryStructure implements Equatable {
  public var key:String;
  public function new(key:String) this.key = key;
}
