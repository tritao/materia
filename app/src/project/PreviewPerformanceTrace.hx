package app.project;

import app.simulation.ApplicationSimulation;
import processkit.session.MissionPlayer;
import processkit.session.MissionSessionProvider;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.time.Clock;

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

  public function rendered(simulation:ApplicationSimulation):Void {
    if (!simulation.isRunning()) {
      if (started >= 0.0) report(simulation, Clock.unixTime(), "stopped");
      started = -1.0;
      return;
    }
    var now = Clock.unixTime();
    var frame = simulation.capturePresentationSnapshot();
    // Reset/rewind starts a new measurement rather than producing a negative ratio.
    if (started < 0.0 || frame.simulationTime < lastSimulation) {
      started = now;
      windowStarted = now;
      previousFrame = now;
      initialSimulation = frame.simulationTime;
      frames = 1;
      windowFrames = 0;
      maximumGap = 0.0;
      lastSimulation = frame.simulationTime;
      return;
    }
    lastSimulation = frame.simulationTime;
    frames++;
    windowFrames++;
    maximumGap = Math.max(maximumGap, now - previousFrame);
    previousFrame = now;
    if (now - windowStarted >= 1.0) report(simulation, now, "running");
  }

  function report(simulation:ApplicationSimulation, now:Float, state:String):Void {
    var elapsed = now - started, window = now - windowStarted;
    var advanced = lastSimulation - initialSimulation;
    // A cell may run a program on each controller; each is named only when there are several.
    var missions = [for (member in simulation.membersOf(MissionSessionProvider.ID)) member as? MissionPlayer
      ?? throw new Exception("Expected MissionPlayer session member")];
    var labels = [for (mission in missions) {
      var status = mission.presentation.status.detail;
      missions.length == 1 ? status : (mission.mission.controllerId ?? mission.robotId()) + ": " + status;
    }];
    var label = labels.length == 0 ? null : labels.join(" | ");
    println("PREVIEW_DESKTOP " + Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("state", JsonValue.Text(state)),
      new JsonField("wallSeconds", JsonValue.Number(elapsed)),
      new JsonField("simulationSeconds", JsonValue.Number(advanced)),
      new JsonField("playbackRatio", JsonValue.Number(elapsed > 0.0 ? advanced / elapsed : 0.0)),
      new JsonField("renderedFrames", JsonValue.Integer(Int64.ofInt(frames))),
      new JsonField("windowSeconds", JsonValue.Number(window)),
      new JsonField("windowRenderedFrames", JsonValue.Integer(Int64.ofInt(windowFrames))),
      new JsonField("windowFramesPerSecond", JsonValue.Number(window > 0.0 ? windowFrames / window : 0.0)),
      new JsonField("maximumFrameGapSeconds", JsonValue.Number(maximumGap)),
      new JsonField("mission", label == null ? JsonValue.Null : JsonValue.Text(label))
    ]))));
    windowStarted = now;
    windowFrames = 0;
    maximumGap = 0.0;
  }
}
