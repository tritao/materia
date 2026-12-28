package app.project;

import app.headless.DesignProject;
import app.project.HxonDocumentOpener.HxonDocumentOpenerRegistry;
import componentkit.extensions.DocumentKindContribution.AttachedDocumentRecord;
import componentkit.extensions.ExtensionCapability;
import simkit.blueprint.ui.ProjectVariantModel.ProjectVariantAttachmentSummary;
import simkit.blueprint.ui.ProjectVariantModel.ProjectVariantSummary;

/** Declarative variant summaries and attached overlay capability helpers for `ProjectDocumentSession`. */
internal class ProjectSessionVariants {
  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public static function projectFilePath(session:ProjectDocumentSession):Null<String> {
    final project = session.designProject;
    if (project != null) return project.path;
    final reference = session.projectReference;
    return reference != null && reference.endsWith(".project.hxon") ? reference : null;
  }

  /** Declarative variants declared by the open `materia.project.hxon` design project. */
  public static function availableVariants(project:Null<DesignProject>):Array<ProjectVariantSummary> {
    if (project == null) return [];
    final out:Array<ProjectVariantSummary> = [];
    for (variant in project.variants) {
      final rootId = variant.root ?? project.rootId;
      final docIds:Array<String> = [];
      final docKinds:Array<String> = [];
      final attachments:Array<ProjectVariantAttachmentSummary> = [];
      for (docId in variant.documents) {
        final link = project.links.find(candidate -> candidate.id == docId);
        docIds.push(docId);
        if (link != null) {
          docKinds.push(link.kindName);
          attachments.push({id: link.id, label: link.label, kind: link.kindName, source: link.source});
        } else {
          docKinds.push("");
        }
      }
      out.push({
        id: variant.id,
        label: variant.label,
        summary: variant.summary,
        kind: variant.kind,
        rootId: rootId,
        attachedDocumentIds: docIds,
        attachedDocumentKinds: docKinds,
        attachments: attachments
      });
    }
    return out;
  }

  public static function attachCapability(session:ProjectDocumentSession, kind:String, payload:ExtensionCapability,
      path:String = ""):AttachedDocumentRecord {
    final normKind = kind.trim().toLowerCase();
    final next = [
      for (record in session.attachedContributors)
        if (!(record.kind.toLowerCase() == normKind && record.path == path)) record
    ];
    final created = AttachedDocumentRecord(path, kind, payload);
    next.push(created);
    session.setAttachedContributors(next);
    return created;
  }

  public static function detachCapabilitiesOfKind(session:ProjectDocumentSession, kind:String):Int {
    final normKind = kind.trim().toLowerCase();
    final before = session.attachedContributors.length;
    final next = [for (record in session.attachedContributors) if (record.kind.toLowerCase() != normKind) record];
    if (next.length != before) session.setAttachedContributors(next);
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

  public static function attachOverlayDocument(session:ProjectDocumentSession, filePath:String, ?kind:String,
      ?source:String):AttachedDocumentRecord {
    final record = HxonDocumentOpenerRegistry.resolveAttachment(filePath, kind, source,
      session.blueprintAssembly?.assembly);
    session.setAttachedContributors([record]);
    return record;
  }

  public static function attachOverlayDocuments(session:ProjectDocumentSession,
      specs:Array<{path:String, kind:String}>):Void {
    final assembly = session.blueprintAssembly?.assembly;
    final resolved:Array<AttachedDocumentRecord> = [];
    for (spec in specs) {
      resolved.push(HxonDocumentOpenerRegistry.resolveAttachment(spec.path, spec.kind, null, assembly));
    }
    session.setAttachedContributors(resolved);
  }
}
