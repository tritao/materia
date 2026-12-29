package materia.sim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import haxeon.ui.editing.EditorDocument;
import std.json.JsonValue;

/** Gives every document its sensor configuration, saved beside the scene. */
class SensorDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function createDocumentState(document:EditorDocument, records:Null<Any>, empty:Bool):Null<DocumentBoundState>
    return SensorConfiguration(records, document, empty);

  public function documentRecords(session:DocumentSessionSurface):Null<JsonValue>
    return session.extensions.get(SensorConfiguration.DOC_KEY)?.records();
}
