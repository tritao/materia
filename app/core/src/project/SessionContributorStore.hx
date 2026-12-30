package app.core.project;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;

/** Per-document extension slot storing attached overlay document contributor records. */
final class SessionContributorStore {
  public static final DOC_KEY = ExtensionKey<SessionContributorStore>("project.attached-contributors",
    raw -> raw as? SessionContributorStore);

  public final records:Array<AttachedDocumentRecord>;

  public function new(records:Array<AttachedDocumentRecord>) this.records = records;

  /** The records attached to `session`, empty when there are none. */
  public static function recordsOf(session:DocumentSessionSurface):Array<AttachedDocumentRecord>
    return session.extensions.get(DOC_KEY)?.records ?? [];
}
