package materia.sim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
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

  public function new() {}

  /** Clears all robotics and machine artifact records for this document. */
  public function reset():Void {
    missions = null;
    machineMotion = null;
    robotSensors = [];
    controllers = [];
  }

  /** Returns this session's artifact state, creating it on first use. */
  @:borrowed public static function of(session:DocumentSessionSurface):MachineArtifactState
    return session.extensions.getOrCreate(KEY, () -> MachineArtifactState());

  /** Returns this session's existing artifact state, or `null` if none has been attached yet. */
  @:borrowed public static function existing(session:DocumentSessionSurface):Null<MachineArtifactState>
    return session.extensions.get(KEY);
}
