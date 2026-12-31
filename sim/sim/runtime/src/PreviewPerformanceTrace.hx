package materia.sim.runtime;

import materia.process.session.MissionPlayer;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SessionMembers;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.time.Clock;

/** The simulation a trace measures: its mission members and the simulated time of the frame it would draw. */
interface SimulationTraceSource extends SessionMembers {
  function isRunning():Bool;
  function presentedSimulationTime():Float;
}

/** Diagnostic desktop frames and simulation progress share a wall-clock baseline.
 * Render frequency and physics progress are reported independently: neither proves
 * operator input latency or physical acceptance. Enabled only for desktop captures. */
class PreviewPerformanceTrace {
  var started = -1.0;
  var initialSimulation = 0.0;
  var windowStarted = 0.0;
  var previousFrame = 0.0;
  var frames = 0;
  var windowFrames = 0;
  var maximumGap = 0.0;
  var lastSimulation = 0.0;

  public function new() {}

  public function rendered(simulation:SimulationTraceSource):Void {
    if (!simulation.isRunning()) {
      if (started >= 0.0) report(simulation, Clock.unixTime(), "stopped");
      started = -1.0;
      return;
    }
    final now = Clock.unixTime();
    final simulationTime = simulation.presentedSimulationTime();
    // Reset/rewind starts a new measurement rather than producing a negative ratio.
    if (started < 0.0 || simulationTime < lastSimulation) {
      started = now;
      windowStarted = now;
      previousFrame = now;
      initialSimulation = simulationTime;
      frames = 1;
      windowFrames = 0;
      maximumGap = 0.0;
      lastSimulation = simulationTime;
      return;
    }
    lastSimulation = simulationTime;
    frames++;
    windowFrames++;
    maximumGap = Math.max(maximumGap, now - previousFrame);
    previousFrame = now;
    if (now - windowStarted >= 1.0) report(simulation, now, "running");
  }

  function report(simulation:SimulationTraceSource, now:Float, state:String):Void {
    final elapsed = now - started;
    final window = now - windowStarted;
    final advanced = lastSimulation - initialSimulation;
    // A cell may run a program on each controller; each is named only when there are several.
    final missions = [for (member in simulation.membersOf(MissionSessionProvider.ID)) member as? MissionPlayer
      ?? throw Exception("Expected MissionPlayer session member")];
    final labels = [for (mission in missions) {
      final status = mission.presentation.status.detail;
      missions.length == 1 ? status : (mission.mission.controllerId ?? mission.robotId()) + ": " + status;
    }];
    final label = labels.length == 0 ? null : labels.join(" | ");
    println("PREVIEW_DESKTOP " + Json.print(JsonValue.Object(JsonObject.of([
      JsonField("state", JsonValue.Text(state)),
      JsonField("wallSeconds", JsonValue.Number(elapsed)),
      JsonField("simulationSeconds", JsonValue.Number(advanced)),
      JsonField("playbackRatio", JsonValue.Number(elapsed > 0.0 ? advanced / elapsed : 0.0)),
      JsonField("renderedFrames", JsonValue.Integer(Int64.ofInt(frames))),
      JsonField("windowSeconds", JsonValue.Number(window)),
      JsonField("windowRenderedFrames", JsonValue.Integer(Int64.ofInt(windowFrames))),
      JsonField("windowFramesPerSecond", JsonValue.Number(window > 0.0 ? windowFrames / window : 0.0)),
      JsonField("maximumFrameGapSeconds", JsonValue.Number(maximumGap)),
      JsonField("mission", label == null ? JsonValue.Null : JsonValue.Text(label))
    ]))));
    windowStarted = now;
    windowFrames = 0;
    maximumGap = 0.0;
  }
}
