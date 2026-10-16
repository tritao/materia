package app;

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
      if (started >= 0.0) report(simulation, Sys.time(), "stopped");
      started = -1.0;
      return;
    }
    var now = Sys.time();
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
    var mission = simulation.missionPlayer();
    Sys.println("PREVIEW_DESKTOP " + haxe.Json.stringify({
      state: state,
      wallSeconds: elapsed,
      simulationSeconds: advanced,
      playbackRatio: elapsed > 0.0 ? advanced / elapsed : 0.0,
      renderedFrames: frames,
      windowSeconds: window,
      windowRenderedFrames: windowFrames,
      windowFramesPerSecond: window > 0.0 ? windowFrames / window : 0.0,
      maximumFrameGapSeconds: maximumGap,
      mission: mission == null ? null : mission.statusLabel(true)
    }));
    windowStarted = now;
    windowFrames = 0;
    maximumGap = 0.0;
  }
}
