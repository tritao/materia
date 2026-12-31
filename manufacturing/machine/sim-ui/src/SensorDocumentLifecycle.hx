package materia.machine.sim.ui;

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
      || (payload.controllers != null && payload.controllers.length > 0)
      || (payload.robotMotions != null && payload.robotMotions.length > 0)
      || payload.mobileBase != null
      || (payload.robotTools != null && payload.robotTools.length > 0)
      || (payload.signals != null && payload.signals.length > 0)
      || (payload.artifactExtensions != null && payload.artifactExtensions.length > 0);
    if (hasArtifacts) {
      final artifacts = MachineArtifactState.of(session);
      artifacts.missions = payload.missions?.copy();
      artifacts.robotSensors = payload.robotSensors == null ? [] : payload.robotSensors.copy();
      artifacts.machineMotion = payload.machineMotion;
      artifacts.controllers = payload.controllers == null ? [] : payload.controllers.copy();
      artifacts.robotMotions = payload.robotMotions == null ? [] : payload.robotMotions.copy();
      artifacts.mobileBase = payload.mobileBase;
      artifacts.robotTools = payload.robotTools == null ? [] : payload.robotTools.copy();
      artifacts.signals = payload.signals == null ? [] : payload.signals.copy();
      artifacts.artifactExtensions = payload.artifactExtensions == null ? [] : payload.artifactExtensions.copy();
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
