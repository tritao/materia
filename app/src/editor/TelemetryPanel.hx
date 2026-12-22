package app.editor;

import app.ApplicationPresentationSnapshot;
import app.ApplicationSimulation;
import app.WorkforceSessionProvider;
import haxeon.ui.Length;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.component.LiveText;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.plotting.PlotModel.PlotPoint;
import haxeon.ui.plotting.PlotModel.PlotSeries;
import haxeon.ui.plotting.PlotModel;
import haxeon.ui.plotting.PlotView;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;
import humankit.sim.HumanWorkerSignals;
import std.Equatable;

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
  public function build(frame:Void->Null<ApplicationPresentationSnapshot>,
      surface:Color,
      textSecondary:Color,
      ?simulation:ApplicationSimulation):View {
    var style = fillStyle();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.background = surface;
    var plotStyle = fillStyle();
    plotStyle.height = LayoutAxis.grow();
    var plot = new PlotView(model, plotStyle, "Frame telemetry");
    var header = new Keyed("heading",
      new Text("TELEMETRY", null, textSecondary, TextStyleOverride.text(Length.px(11.0), Length.px(0.8))));
    var caption = new Keyed("caption",
      new Text(demo ? "Demo frame time · GPU submission" : "Telemetry is available when a runtime is active"));
    var physics = new Keyed("physics-revision", new LiveText("physics", () -> {
      var snapshot = frame();
      return snapshot == null ? "Physics snapshot unavailable"
        : nativekit.sim.SimulationCheck.label(snapshot.fidelity)
        + (snapshot.fidelity == nativekit.sim.SimulationFidelity.Kinematic ? " geometry sample " : " step ")
        + snapshot.revision + " · time " + '${snapshot.simulationTime}' + " s";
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
              })),
                new Keyed("zones", new LiveText("zones", () -> {
                var value = workerSignals();
                return "Zones: " + (value == null ? "—" : value.zones.join(", "));
              }))];
              for (robotId in robots) {
                var robot = robotId;
                rows.push(new Keyed("robot-" + robot, new LiveText("separation", () -> {
                  var current = workerSignals();
                  var distance = current == null ? null : current.separation.get(robot);
                  return robot + " separation: " + '$distance' + " m";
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
    return new Column([header, new Keyed("plot", plot), caption, physics, workers], style);
  }

  static function workerLine(simulation:ApplicationSimulation, id:String):String {
    var worker = WorkforceSessionProvider.worker(simulation, id);
    var step = worker == null ? null : worker.currentStep();
    var failure = worker == null ? null : worker.currentJobFailure();
    var warnings = WorkforceSessionProvider.warnings(simulation, id);
    return id + " · step " + (step == null ? "done" : '${step + 1}') + (failure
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
