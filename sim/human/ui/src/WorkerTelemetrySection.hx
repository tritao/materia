package materia.human.ui;

import app.core.ui.EqualInputs;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.component.LiveText;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;
import materia.human.sim.HumanWorkerSignals;
import materia.human.sim.WorkforceSessionProvider;
import materia.sim.ui.SimulationCapabilities.TelemetrySection;
import materia.sim.ui.SimulationControlSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import std.Equatable;

/** Each worker's step, problems, zones and separation from the robots, in the Telemetry panel. */
class WorkerTelemetrySection implements TelemetrySection {
  public function new() {}

  public function build(simulation:SimulationControlSurface, frame:() -> Null<SimulationFrameSummary>):View {
    return TrackedScope("worker-structure", () -> {
      final groups:Array<Keyed> = [];
      for (workerId in WorkforceSessionProvider.workerIds(simulation)) {
        final id = workerId;
        var cachedFrame:Null<SimulationFrameSummary> = null;
        var cachedSignals:Null<HumanWorkerSignals> = null;
        var signalsReady = false;
        function workerSignals():Null<HumanWorkerSignals> {
          final next = frame();
          if (!signalsReady || cachedFrame != next) {
            cachedFrame = next;
            cachedSignals = WorkforceSessionProvider.signals(simulation, id);
            signalsReady = true;
          }
          return cachedSignals;
        }
        groups.push(Keyed("worker-" + id, TrackedScope("worker-lines", () -> {
          final signals = workerSignals();
          final robots:Array<String> = [];
          if (signals != null) {
            for (robotId in signals.separation.keys()) robots.push(robotId);
          }
          final key = [for (robot in robots) robot.byteLength() + ":" + robot].join("");
          return EqualInputs<TelemetryStructure>("rows", TelemetryStructure(key), _ -> {
            final rows:Array<Keyed> = [Keyed("step", LiveText("step", () -> {
              frame();
              return workerLine(simulation, id);
            })), Keyed("problems", TrackedScope("problems", () -> {
              frame();
              return WorkerProblems(workerProblems(simulation, id));
            })),
              Keyed("zones", LiveText("zones", () -> {
              final value = workerSignals();
              return "Zones: " + (value == null || value.zones.length == 0 ? "—" : value.zones.join(", "));
            }))];
            for (robotId in robots) {
              final robot = robotId;
              rows.push(Keyed("robot-" + robot, LiveText("separation", () -> {
                final current = workerSignals();
                final distance = current?.separation?.get(robot);
                return robot + " separation: " + (distance == null ? "—" : '${distance.roundTo(2)}' + " m");
              })));
            }
            final groupStyle = LayoutStyle();
            groupStyle.childGap = 8.0;
            return Column(rows, groupStyle);
          });
        })));
      }
      return Column(groups);
    });
  }

  static function workerLine(simulation:SimulationControlSurface, id:String):String {
    final worker = WorkforceSessionProvider.worker(simulation, id);
    final step = worker?.currentStep();
    return id + " · step " + (step == null ? "done" : '${step + 1}');
  }

  /** Why the worker's job failed, and what its session warned about, a line each. */
  static function workerProblems(simulation:SimulationControlSurface, id:String):String {
    final worker = WorkforceSessionProvider.worker(simulation, id);
    final failure = worker?.currentJobFailure();
    final warnings = WorkforceSessionProvider.warnings(simulation, id);
    return (failure == null ? [] : [failure]).concat(warnings).join("\n");
  }
}

/** A worker's failure and warnings in the theme's danger colour; nothing when there are none. */
private struct WorkerProblems implements Component implements Equatable {
  public static final Kind = StyleType("telemetry-worker-problems");

  final text:String;

  public function new(text:String) this.text = text;

  public function kind():StyleType return Kind;

  public function body(context:BuildContext):ViewRoot {
    if (text == "") return Column([]).build(context);
    return Text(text, null, context.theme.tokens.danger,
      TextStyleOverride.paragraph(TextWrap.WordCharacter)).build(context);
  }
}

private struct TelemetryStructure implements Equatable {
  public var key:String;
  public function new(key:String) this.key = key;
}
