package processkit.session;

import materia.project.SceneArtifact.SceneArtifactCellController;

/** One robot controller of the project's assembly, as it is being built. */
class SessionController {
  /** The authored controller, or null for an assembly with none (one implicit controller). */
  public final control:Null<SceneArtifactCellController>;
  /** The id of the robot this controller drives. */
  public final robotId:String;
  /** The robot's index in the simulation. */
  public final robotIndex:Int;
  /** How many controllers the cell authors (0 for the implicit one). */
  public final controllerCount:Int;

  public function new(control:Null<SceneArtifactCellController>, robotId:String, robotIndex:Int, controllerCount:Int) {
    this.control = control;
    this.robotId = robotId;
    this.robotIndex = robotIndex;
    this.controllerCount = controllerCount;
  }

  /** The authored controller's id, or null for the implicit one. */
  public function id():Null<String> return control == null ? null : control.id;

  /** Whether this controller owns something assigned to `controllerId`: the implicit controller owns everything. */
  public function owns(controllerId:Null<String>):Bool return control == null || control.id == controllerId;
}
