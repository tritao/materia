package materia.sim.blueprint.ui;

import haxeon.ui.editing.EditHistory;

/** The collaborators of one `BlueprintAssemblySession`. None of them reads the session before it is complete. */
class BlueprintSessionParts {
  public final persistence:BlueprintPersistenceCoordinator;
  public final kinematics:BlueprintKinematicController;
  public final integrity:BlueprintIntegrityController;
  public final parameters:BlueprintParameterController;
  public final exports:BlueprintExportController;
  public final display:BlueprintDisplayController;
  public final mateTool:BlueprintMateTool;
  public final jointGizmo:BlueprintJointGizmo;
  public final inContextEdit:BlueprintInContextEdit;
  public final revisions:BlueprintRevisionHistory;

  public function new(session:BlueprintAssemblySession, history:EditHistory) {
    persistence = BlueprintPersistenceCoordinator(session);
    kinematics = BlueprintKinematicController(session);
    integrity = BlueprintIntegrityController(session);
    parameters = BlueprintParameterController(session);
    exports = BlueprintExportController(session);
    display = BlueprintDisplayController(session);
    mateTool = BlueprintMateTool(session);
    jointGizmo = BlueprintJointGizmo(session);
    inContextEdit = BlueprintInContextEdit(session);
    revisions = BlueprintRevisionHistory(session, history);
  }
}
