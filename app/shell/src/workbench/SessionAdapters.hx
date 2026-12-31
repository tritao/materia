package app.workbench;

import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.persistence.SceneCodec.SensorRecordSource;
import app.project.ProjectDocumentSession;
import haxeon.ui.editing.EditorDocument;

/**
 * Per-session domain surface bindings for one `ProjectDocumentSession`.
 */
class SessionSurfaces {
  public function new(final session:ProjectDocumentSession) {}

  /** The state the composed extensions keep with `document`, such as its sensors. */
  public function createDocumentState(document:EditorDocument, ?records:Any, empty:Bool = false):DocumentBoundState
    return session.lifecycle.createDocumentState(document, records, empty);

  /** That state as scene files store it, or null. */
  public function documentRecords():Null<SensorRecordSource> {
    final found = session.lifecycle.documentRecords(session);
    return found == null ? null : {records: () -> found};
  }
}
