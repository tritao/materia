package simkit.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import componentkit.extensions.DocumentKindContribution.AttachedDocumentRecord;
import componentkit.extensions.ExtensionCapability;

/** Minimal host contract for reading/updating attached overlay contributor records on a session. */
interface SessionContributorHost {
  public private(set) var attachedContributors:Array<AttachedDocumentRecord>;
  public function setAttachedRecords(records:Array<AttachedDocumentRecord>):Void;
}

/** Declarative variant summaries and attached overlay capability helpers owned by `simkit.blueprint.ui`. */
class ProjectSessionVariants {
  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public static function projectFilePath(projectPath:Null<String>, projectReference:Null<String>):Null<String> {
    if (projectPath != null) return projectPath;
    return projectReference != null && projectReference.endsWith(".project.hxon") ? projectReference : null;
  }

  public static function attachCapability(host:SessionContributorHost, kind:String, payload:ExtensionCapability,
      path:String = ""):AttachedDocumentRecord {
    final normKind = kind.trim().toLowerCase();
    final next = [
      for (record in host.attachedContributors)
        if (!(record.kind.toLowerCase() == normKind && record.path == path)) record
    ];
    final created = AttachedDocumentRecord(path, kind, payload);
    next.push(created);
    host.setAttachedRecords(next);
    return created;
  }

  public static function detachCapabilitiesOfKind(host:SessionContributorHost, kind:String):Int {
    final normKind = kind.trim().toLowerCase();
    final before = host.attachedContributors.length;
    final next = [for (record in host.attachedContributors) if (record.kind.toLowerCase() != normKind) record];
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
