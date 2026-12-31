package tests;

import app.EditorApp;
import app.chrome.ExampleCatalog;
import app.core.testing.UiQuery;
import app.project.ExampleLoadJob;
import haxeon.platform.event.EventPump;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationStopJob;
import std.thread.Mutex;
import std.thread.Semaphore;
import std.time.Clock;

/**
 * Stopping a simulation in two phases: detach on the owner's thread, then native release on a worker. A stub whose
 * phases the test holds and fails stands in for the simulation. The last checks cover the host waking for a load's
 * progress, and what the transport bar shows during a stop.
 */
@:access(app.EditorApp) class SimulationStopJobTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function run():Void {
    TestPaths.fromRepository(() -> {
      detachesBeforeRelease();
      closeWaitsForRelease();
      failuresReachTheOwner();
      TestEventRuntime.withEvents(events -> {
        stopWakesHost(events);
        loadWakesHost(events);
        return true;
      });
      transportFollowsStop();
    });
    println("Simulation stop: detach, release, close, failures, host wakes and transport bar passed");
  }

  static function detachesBeforeRelease():Void {
    final simulation = StoppingSimulation();
    final job = SimulationStopJob(simulation);
    check(simulation.log() == "begin", "presentation freezes on the owner before the worker starts");
    check(!job.poll() && !job.isDetached(), "nothing detaches while playback is still joining");
    simulation.quiesceGate.release();
    pollUntil(job, () -> job.isDetached());
    check(simulation.log() == "begin,quiesce,detach", "the owner detaches once playback has joined");
    check(!job.poll() && job.isDetached(), "a detached simulation is not released yet");
    simulation.releaseGate.release();
    pollUntil(job, () -> job.poll());
    check(simulation.log() == "begin,quiesce,detach,release 1,release 2", "every native resource is released in order");
    check(job.poll() && simulation.log().endsWith("release 2"), "polling a finished stop repeats nothing");
  }

  static function closeWaitsForRelease():Void {
    final simulation = StoppingSimulation();
    simulation.releaseSeconds = 0.05;
    simulation.quiesceGate.release();
    simulation.releaseGate.release();
    final job = SimulationStopJob(simulation);
    job.close();
    check(job.isDetached() && simulation.log().endsWith("release 1,release 2"), "close returns after the last release");
  }

  static function failuresReachTheOwner():Void {
    final joining = StoppingSimulation();
    joining.failure = "quiesce";
    joining.open();
    var job = SimulationStopJob(joining);
    check(closeFailure(job).contains("quiesce failed"), "a failed join reaches the owner");
    check(!job.isDetached() && joining.log() == "begin,quiesce", "a failed join leaves the simulation in the scene");

    final detaching = StoppingSimulation();
    detaching.failure = "detach";
    detaching.open();
    job = SimulationStopJob(detaching);
    check(closeFailure(job).contains("detach failed"), "a failed detach reaches the owner");
    check(!job.isDetached(), "a detach that failed part way does not unlock the document");
    check(detaching.log().endsWith("detach,release 1,release 2"), "what was detached is still released");

    final releasing = StoppingSimulation();
    releasing.failure = "release 1";
    releasing.open();
    job = SimulationStopJob(releasing);
    check(closeFailure(job).contains("release 1 failed"), "a failed release reaches the owner");
    check(job.isDetached() && releasing.log().endsWith("release 1,release 2"),
      "one failed release does not skip the others");
  }

  static function stopWakesHost(events:EventPump):Void {
    final simulation = StoppingSimulation {quiesceSeconds = 0.05, releaseSeconds = 0.05};
    simulation.open();
    drain(events);
    final job = SimulationStopJob(simulation, events);
    check(waitForWake(events), "the end of the join wakes a waiting host");
    check(!job.poll() && job.isDetached(), "the first wake finds the simulation ready to detach");
    check(waitForWake(events), "the end of the release wakes a waiting host");
    check(job.poll(), "the second wake finds every resource released");
  }

  /** A project that cannot load still reports its progress and its end; an abandoned load reports neither. */
  static function loadWakesHost(events:EventPump):Void {
    drain(events);
    final job = ExampleLoadJob(ExampleCatalog.launchEntry("build/no-such-project/materia.project.hxon"));
    job.control.wakeOn(events);
    check(waitForWake(events), "a load wakes its host");
    final deadline = Clock.unixTime() + 10.0;
    while (!job.isFinished()) {
      check(waitForWake(events) && Clock.unixTime() < deadline,
        "a load wakes its host at its end");
    }
    var problem = "";
    try _ = job.take() catch (error:Exception) problem = '$error';
    check(problem != "", "a missing project fails to load");
    drain(events);
    job.control.phase("Reported phase");
    check(events.poll(), "a new phase wakes the host");
    job.control.wakeOn(null);
    job.control.phase("Unheard phase");
    check(!events.poll(), "an abandoned load leaves its host alone");
  }

  static function transportFollowsStop():Void {
    final directory = TestPaths.of("build/simulation-stop-test");
    std.fs.Files.createDirectory(directory).unwrap();
    final editor = EditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1600, 1000);
    check(playEnabled(editor, frame), "Design offers Play");
    final simulation = StoppingSimulation();
    // The editor waits for its stop when it is disposed, also after a failed check.
    defer simulation.open();
    final job = SimulationStopJob(simulation);
    materia.sim.ui.SimulationHostState.of(editor).simulationStop = job;
    check(shows(editor, frame, "Stopping simulation…") && !shows(editor, frame, "Play"),
      "the transport waits while the simulation is in the scene");
    simulation.quiesceGate.release();
    final deadline = Clock.unixTime() + 10.0;
    while (!job.isDetached() && Clock.unixTime() < deadline) {
      editor.tick();
      Clock.sleep(0.001);
    }
    check(materia.sim.ui.SimulationHostState.of(editor).simulationStop == job && job.isDetached(),
      "the release is still running");
    check(playEnabled(editor, frame) && !shows(editor, frame, "Stopping simulation…"),
      "Design controls return before the native release ends");
    var started = false;
    materia.sim.ui.SimulationHostState.of(editor).prepareAfterSimulationStop = () -> started = true;
    check(shows(editor, frame, "Starting simulation…") && !shows(editor, frame, "Play"),
      "a queued Play reads as starting");
    simulation.releaseGate.release();
    while (materia.sim.ui.SimulationHostState.of(editor).simulationStop != null && Clock.unixTime() < deadline) {
      editor.tick();
      Clock.sleep(0.001);
    }
    check(started && playEnabled(editor, frame), "the queued Play runs once the release ends");
  }

  static function shows(editor:EditorApp, frame:LayoutFrame,
      label:String):Bool return UiQuery.find(editor.submit(frame), label) != null;

  static function playEnabled(editor:EditorApp,
      frame:LayoutFrame):Bool return UiQuery.find(editor.submit(frame), "Play", AccessibilityRole.Button) != null
    && editor.canSimulate();

  static function pollUntil(job:SimulationStopJob, done:() -> Bool):Void {
    final deadline = Clock.unixTime() + 10.0;
    while (!done()) {
      check(Clock.unixTime() < deadline, "the stop does not hang");
      _ = job.poll();
      Clock.sleep(0.001);
    }
  }

  /** What closing `job` throws; empty when it does not. */
  static function closeFailure(job:SimulationStopJob):String {
    try job.close() catch (error:Exception) return '$error';
    return "";
  }

  static function drain(events:EventPump):Void while (events.poll()) {}

  /** Waits as an idle host does. False when nothing was posted and only the long timeout ended the wait. */
  static function waitForWake(events:EventPump):Bool {
    final deadline = Clock.unixTime() + 10.0;
    while (!events.poll()) {
      if (Clock.unixTime() >= deadline) return false;
      events.wait(10.0);
    }
    return true;
  }
}

/** A simulation with nothing native in it: its stop phases wait for the test, take a set time, and fail on request. */
private class StoppingSimulation extends ApplicationSimulation {
  public final quiesceGate = Semaphore();
  public final releaseGate = Semaphore();
  public var quiesceSeconds = 0.0;
  public var releaseSeconds = 0.0;
  /** The step that throws, by its name in the log. */
  public var failure = "";
  final guard = Mutex();
  final steps:Array<String> = [];

  public function new() super(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());

  /** Lets both workers through. */
  public function open():Void {
    quiesceGate.release();
    releaseGate.release();
  }

  public function log():String {
    guard.acquire();
    defer guard.release();
    return steps.join(",");
  }

  function reach(step:String):Void {
    guard.acquire();
    steps.push(step);
    guard.release();
    if (failure == step) throw step + " failed";
  }

  override public function beginStop():Void reach("begin");

  override public function quiesceForStop():Void {
    _ = quiesceGate.tryAcquire(10.0);
    Clock.sleep(quiesceSeconds);
    reach("quiesce");
  }

  override public function clearWithReleases(releases:Null<Array<() -> Void>>):Void {
    if (releases == null) return;
    releases.push(() -> {
      _ = releaseGate.tryAcquire(10.0);
      Clock.sleep(releaseSeconds);
      reach("release 1");
    });
    releases.push(() -> reach("release 2"));
    reach("detach");
  }
}
