package materia.machine.sim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import std.Observable;

/**
 * Per-document robotics and machine artifact state stored in `session.extensions` so
 * `app.core.project.AssemblyDocumentSurface` stays free of domain-specific fields.
 */
class MachineArtifactState implements Observable {
  public static final KEY = ExtensionKey<MachineArtifactState>("materia.sim.machine-artifacts",
    raw -> raw as? MachineArtifactState);

  public var missions:Null<Array<SceneArtifactMission>> = null;
  public var machineMotion:Null<SceneArtifactMachineMotion> = null;
  public var robotSensors:Array<SceneArtifactRobotSensor> = [];
  public var controllers:Array<SceneArtifactCellController> = [];
  public var robotMotions:Array<RobotMotionTrack> = [];
  public var mobileBase:Null<SceneArtifactMobileBase> = null;
  public var robotTools:Array<SceneArtifactRobotTool> = [];
  public var signals:Array<SceneArtifactCellSignal> = [];
  public var artifactExtensions:Array<SceneArtifactExtension> = [];

  public function new() {}

  /** Clears all robotics and machine artifact records for this document. */
  public function reset():Void {
    missions = null;
    machineMotion = null;
    robotSensors = [];
    controllers = [];
    robotMotions = [];
    mobileBase = null;
    robotTools = [];
    signals = [];
    artifactExtensions = [];
  }

  /** Returns this session's artifact state, creating it on first use. */
  @:borrowed public static function of(session:DocumentSessionSurface):MachineArtifactState
    return session.extensions.getOrCreate(KEY, () -> MachineArtifactState());

  /** Returns this session's existing artifact state, or `null` if none has been attached yet. */
  @:borrowed public static function existing(session:DocumentSessionSurface):Null<MachineArtifactState>
    return session.extensions.get(KEY);
}
