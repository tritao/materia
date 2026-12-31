package materia.machine.sim.ui;

import materia.machine.sim.ui.MachineSimulationSurface;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.core.View;
import haxeon.ui.Canvas;
import app.core.ui.ShellMission.ShellMissionReport;
import app.core.ui.ShellMission;
import app.core.ui.PerspectiveCamera;
import materia.process.session.MissionStepPresentation;

import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningMission;
import materia.toolpath.motion.CncJob;
import materia.toolpath.motion.CncSessionProvider;

import materia.project.scene.ProgramErrorMessage;
import std.Observable;

import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionPlayer.MissionProgress;
import materia.process.session.MissionStatus;
import materia.project.SceneArtifact.SceneArtifactMission;

typedef MissionViewState = {
  var generation:Int;
  var mission:Null<SceneArtifactMission>;
  var machining:Null<SceneArtifactMachiningMission>;
  var machiningStatus:String;
  var machiningPreview:Bool;
  var hasWork:Bool;
  /** Every program's robot controller, in authored order; empty for the one implicit controller. */
  var programs:Array<String>;
  var selectedProgram:String;
  var progress:Null<MissionProgress>;
  var status:String;
}

/**
 * Runtime mission execution and progress. Project variants are managed separately.
 *
 * `cncJob` finds the machining job attached to a document; `materia-machine-ui` supplies it, as it builds on `materia-sim-ui`.
 */
class MissionController implements ShellMission implements Observable {
  /** What the viewport draws of this tab's mission. */
  final overlayView = MissionOverlayView();
  /** The robot controller whose program the views follow; null follows the first. */
  var program:Null<String> = null;

  public function new(internal final session:MachineDocumentSurface,
      internal final simulation:MachineSimulationSurface,
      final changed:() -> Void,
      final inspect:(String) -> Void,
      final cncJob:(MachineDocumentSurface) -> Null<CncJob>) {}

  public function generation():Int return session.generation;

  public function selectedProgram():String {
    final authored = session.missions;
    if (authored == null || authored.length == 0) return "";
    final followed = program;
    if (followed != null) {
      for (work in authored) {
        if ((work.controllerId ?? "") == followed) return followed;
      }
    }
    return authored[0].controllerId ?? "";
  }

  public function currentPlayer():Null<MissionPlayer> {
    final authored = session.missions;
    if (authored == null || authored.length == 0) return null;
    final chosen = selectedProgram();
    return chosen == "" ? materia.process.session.MissionSessionProvider.player(simulation)
      : materia.process.session.MissionSessionProvider.player(simulation, chosen);
  }

  public function currentMission():Null<SceneArtifactMission> {
    final player = currentPlayer();
    if (player != null) return player.mission;
    final authored = session.missions;
    final chosen = selectedProgram();
    if (authored != null) {
      for (work in authored) {
        if ((work.controllerId ?? "") == chosen) return work;
      }
    }
    return null;
  }

  /**
   * How far the followed program is, as last presented; null while nothing is simulated. Views read this and never the
   * player's own fields, which its playback thread changes.
   */
  public function status():Null<MissionStatus> {
    final player = currentPlayer();
    return player?.presentation?.status;
  }

  public function activeStep():Int {
    final current = status();
    if (current == null) return -1;
    final progress = current.progress;
    return progress.phase == "startup" || progress.phase == "complete" ? -1 : progress.stepIndex;
  }

  public function hasWork():Bool {
    final job = cncJob(session);
    return currentMission() != null || (job != null && job.mission != null);
  }

  public function report():Null<ShellMissionReport> {
    final current = status();
    return current == null ? null
      : {label: current.label, detail: current.detail, failure: current.progress.failure};
  }

  public function diagnosticProgress():Null<Any> return status()?.progress;

  public function statusView(tokens:ThemeTokens, showSteps:Null<() -> Void>):View
    return MissionStatusView.build(this, tokens, showSteps);

  public function syncOverlay(active:Bool):Void overlayView.syncFrom(this, active);

  public function paintOverlay(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float):Void
    overlayView.paint(canvas, camera, width, height);

  /** Request a frame for view-local choices without changing execution. */
  public function requestRefresh():Void changed();

  public function snapshot():MissionViewState {
    // The one implicit controller of a scene without modelled controllers is "".
    final authored = session.missions;
    final programs:Array<String> = authored == null ? [] : [for (work in authored) work.controllerId ?? ""];
    final chosen = selectedProgram();
    final current = status();
    final progress:Null<MissionProgress> = current?.progress;
    var status = current?.detail ?? "Ready · Play to start";
    if (progress != null && !simulation.isRunning()
      && progress.phase != "complete" && progress.phase != "failed") {
      status = "Paused · " + status;
    }
    final mission = currentMission();
    if (mission != null && mission.loop == true) status += " · Loop " + (progress?.loop ?? 1);
    final job = cncJob(session);
    final machining = job?.mission;
    var machiningStatus = "";
    if (machining != null) {
      final cnc = CncSessionProvider.player(simulation);
      machiningStatus = if (cnc == null) "Ready · Play to start" else if (cnc.failure != null) "Stopped · "
        + ProgramErrorMessage.fromFailure(cnc.failure).title else if (cnc.finished()) "Completed"
        else if (!cnc.hasStarted()) "Ready · Play to start" else if (!simulation.isRunning()) "Paused"
        else if (cnc.held()) "Held" else "Running" + (if (cnc.currentLine > 0) " · line " + cnc.currentLine else "")
        + cnc.statusDetail();
    }
    if (mission == null) status = machining == null ? "No mission" : machining.label + " · " + machiningStatus;
    return {
      generation: session.generation,
      mission: mission,
      machining: machining,
      machiningStatus: machiningStatus,
      machiningPreview: job != null && job.kinematicPreview == true,
      hasWork: mission != null || machining != null,
      programs: programs,
      selectedProgram: chosen,
      progress: progress,
      status: status
    };
  }

  /** Follow the program of robot controller `id`. */
  public function selectProgram(id:String):Void {
    final authored = session.missions;
    if (authored == null || [for (work in authored) if (work.controllerId == id) work].length != 1) {
      throw 'No program runs on controller "$id"';
    }
    program = id;
    changed();
  }

  public function inspectStep(index:Int):Void {
    final mission = currentMission();
    if (mission == null || index < 0 || index >= mission.steps.length) return;
    final target = MissionStepPresentation.targetOf(mission.steps[index]);
    if (target != null) inspect(target);
    changed();
  }
}
