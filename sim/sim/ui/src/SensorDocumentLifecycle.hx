package materia.sim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.core.workbench.DocumentLifecycleContributor.GeneratedArtifactPayload;
import haxeon.ui.editing.EditorDocument;
import std.json.JsonValue;

/** Gives every document its sensor configuration and hydrates generated machine/mission artifact state. */
class SensorDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function createDocumentState(document:EditorDocument, records:Null<Any>, empty:Bool):Null<DocumentBoundState>
    return SensorConfiguration(records, document, empty);

  public function documentRecords(session:DocumentSessionSurface):Null<JsonValue>
    return session.extensions.get(SensorConfiguration.DOC_KEY)?.records();

  public function onArtifactInstalled(session:DocumentSessionSurface, payload:GeneratedArtifactPayload):Void {
    final hasArtifacts = payload.missions != null
      || (payload.robotSensors != null && payload.robotSensors.length > 0)
      || payload.machineMotion != null
      || (payload.controllers != null && payload.controllers.length > 0);
    if (hasArtifacts) {
      final artifacts = MachineArtifactState.of(session);
      artifacts.missions = payload.missions?.copy();
      artifacts.robotSensors = payload.robotSensors == null ? [] : payload.robotSensors.copy();
      artifacts.machineMotion = payload.machineMotion;
      artifacts.controllers = payload.controllers == null ? [] : payload.controllers.copy();
    } else {
      MachineArtifactState.existing(session)?.reset();
    }
  }

  public function onDocumentReset(session:DocumentSessionSurface):Void {
    MachineArtifactState.existing(session)?.reset();
  }

  public function hasMissions(session:DocumentSessionSurface):Bool
    return MachineArtifactState.existing(session)?.missions != null;
}
