package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import std.Observable;

/** Per-document extension slot storing attached overlay document contributor records. */
final class SessionContributorStore {
  public static final DOC_KEY = ExtensionKey<SessionContributorStore>("project.attached-contributors",
    raw -> raw as? SessionContributorStore);

  public var records:Array<AttachedDocumentRecord> = [];

  public function new() {}
}

/** Minimal host contract for reading/updating attached overlay contributor records on a session. */
interface SessionContributorHost {
  /** The document the records are attached to. */
  public var session:DocumentSessionSurface {
    get;
  }
  public function attachedContributorRecords():Array<AttachedDocumentRecord>
    return session.extensions.get(SessionContributorStore.DOC_KEY)?.records ?? [];

  public function setAttachedRecords(records:Array<AttachedDocumentRecord>):Void {
    session.extensions.getOrCreate(SessionContributorStore.DOC_KEY,
      () -> SessionContributorStore()).records = records.copy();
  }

  /**
   * Attach a typed runtime capability contributor (declarative or programmatic) to this session.
   * Replaces any existing record matching the same `kind` (case-insensitive) and `path`.
   */
  public function attachCapability(kind:String, payload:ExtensionCapability,
      path:String = ""):AttachedDocumentRecord
    return ProjectSessionVariants.attachCapability(this, kind, payload, path);

  /** Remove all attached contributor records matching `kind` (case-insensitive). Returns the number removed. */
  public function detachCapabilitiesOfKind(kind:String):Int
    return ProjectSessionVariants.detachCapabilitiesOfKind(this, kind);

  /** All attached overlay document records matching `kind` (case-insensitive). */
  public function attachedDocumentsOfKind(kind:String):Array<AttachedDocumentRecord>
    return ProjectSessionVariants.attachedDocumentsOfKind(attachedContributorRecords(), kind);

  /** All non-null runtime attachment capabilities contributed by attached overlay documents. */
  public function attachedPayloads():Array<ExtensionCapability>
    return ProjectSessionVariants.attachedPayloads(attachedContributorRecords());

  public function attachOverlay(filePath:String, kind:String, ?source:String):AttachedDocumentRecord
    return ProjectSessionVariants.attachOverlayDocument(session, this, filePath, kind, source);
}

/** The overlay documents attached to `session` and the capabilities they contribute. */
class SessionContributors implements SessionContributorHost {
  final target:DocumentSessionSurface;

  public function new(target:DocumentSessionSurface) this.target = target;

  public var session:DocumentSessionSurface {
    get return target;
  }
}

/**
 * The base of session adapters whose interface includes some of the attached contributor members: it gets them from
 * `contributors`, so a shell's adapters do not name the component extension types.
 */
class SessionContributorMembers implements Observable {
  final contributors:SessionContributorHost;

  public function new(contributors:SessionContributorHost) this.contributors = contributors;

  public function attachedContributorRecords():Array<AttachedDocumentRecord>
    return contributors.attachedContributorRecords();

  public function attachedPayloads():Array<ExtensionCapability> return contributors.attachedPayloads();

  public function setAttachedRecords(records:Array<AttachedDocumentRecord>):Void
    contributors.setAttachedRecords(records);

  public function attachOverlay(filePath:String, kind:String, ?source:String):AttachedDocumentRecord
    return contributors.attachOverlay(filePath, kind, source);
}

/** Declarative variant summaries and attached overlay capability helpers owned by `materia.sim.blueprint.ui`. */
class ProjectSessionVariants {
  /** Attached overlay document paths stored on `session`, omitting programmatic records without a path. */
  public static function attachedDocumentPaths(session:DocumentSessionSurface):Array<String> {
    final store = session.extensions.get(SessionContributorStore.DOC_KEY);
    return store == null ? [] : [for (record in store.records) if (record.path != "") record.path];
  }

  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public static function projectFilePath(projectPath:Null<String>, projectReference:Null<String>):Null<String> {
    if (projectPath != null) return projectPath;
    return projectReference != null && projectReference.endsWith(".project.hxon") ? projectReference : null;
  }

  public static function attachCapability(host:SessionContributorHost, kind:String, payload:ExtensionCapability,
      path:String = ""):AttachedDocumentRecord {
    final normKind = kind.trim().toLowerCase();
    final next = [
      for (record in host.attachedContributorRecords())
        if (!(record.kind.toLowerCase() == normKind && record.path == path)) record
    ];
    final created = AttachedDocumentRecord(path, kind, payload);
    next.push(created);
    host.setAttachedRecords(next);
    return created;
  }

  public static function detachCapabilitiesOfKind(host:SessionContributorHost, kind:String):Int {
    final normKind = kind.trim().toLowerCase();
    final before = host.attachedContributorRecords().length;
    final next = [for (record in host.attachedContributorRecords()) if (record.kind.toLowerCase() != normKind) record];
    if (next.length != before) host.setAttachedRecords(next);
    return before - next.length;
  }

  public static function attachedDocumentsOfKind(records:Array<AttachedDocumentRecord>,
      kind:String):Array<AttachedDocumentRecord> {
    final norm = kind.trim().toLowerCase();
    return [for (record in records) if (record.kind.toLowerCase() == norm) record];
  }

  public static function attachedPayloads(records:Array<AttachedDocumentRecord>):Array<ExtensionCapability> {
    final out:Array<ExtensionCapability> = [];
    for (record in records) {
      if (record.payload != null) out.push(record.payload);
    }
    return out;
  }

  public static function findAttachedPayload<T>(records:Array<AttachedDocumentRecord>,
      extract:(ExtensionCapability) -> Null<T>):Null<T> {
    for (record in records) {
      final payload = record.payload;
      if (payload != null) {
        final matched = extract(payload);
        if (matched != null) return matched;
      }
    }
    return null;
  }

  public static function attachedPayloadsOf<T>(records:Array<AttachedDocumentRecord>,
      extract:(ExtensionCapability) -> Null<T>):Array<T> {
    final out:Array<T> = [];
    for (record in records) {
      final payload = record.payload;
      if (payload != null) {
        final matched = extract(payload);
        if (matched != null) out.push(matched);
      }
    }
    return out;
  }

  public static function attachOverlayDocument(session:DocumentSessionSurface, host:SessionContributorHost,
      filePath:String, ?kind:String, ?source:String):AttachedDocumentRecord {
    final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly;
    final record = BlueprintDocumentOpeners.resolveAttachment(filePath, kind, source, assembly);
    host.setAttachedRecords([record]);
    return record;
  }

  public static function attachOverlayDocuments(session:DocumentSessionSurface, host:SessionContributorHost,
      specs:Array<{path:String, kind:String}>):Void {
    final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly;
    final resolved:Array<AttachedDocumentRecord> = [];
    for (spec in specs) {
      resolved.push(BlueprintDocumentOpeners.resolveAttachment(spec.path, spec.kind, null, assembly));
    }
    host.setAttachedRecords(resolved);
  }

  public static function resolveAndAttachOverlays(session:DocumentSessionSurface, host:SessionContributorHost,
      specs:Array<{path:String, kind:String}>):Result<Void, String> {
    final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly;
    final resolved:Array<AttachedDocumentRecord> = [];
    try {
      for (spec in specs) {
        resolved.push(BlueprintDocumentOpeners.resolveAttachment(spec.path, spec.kind, null, assembly));
      }
    } catch (failure:Exception) {
      return Err(failure.message);
    }
    host.setAttachedRecords(resolved);
    return Ok();
  }
}
