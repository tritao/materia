package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.persistence.DesignProject;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorMembers;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantAttachmentSummary;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSummary;

/** The declarative design variants of the project open in one document. */
class EditorVariantSurface extends SessionContributorMembers implements ProjectVariantSessionSurface {
  public function new(final document:AssemblyDocumentSurface, final openProject:() -> Null<DesignProject>,
      contributors:SessionContributors) {
    super(contributors);
  }

  public var generation:Int {
    get return document.generation;
  }
  public var projectFilePath:Null<String> {
    get return document.projectFilePath;
  }
  public var activeVariantId:Null<String> {
    get return document.activeVariantId;
  }
  public var availableVariants:Array<ProjectVariantSummary> {
    get {
      final project = openProject();
      return project == null ? [] : summaries(project);
    }
  }

  public function designProjectName():Null<String> return openProject()?.name;
  public function switchDesignVariant(variantId:Null<String>):Result<Void, String>
    return document.switchDesignVariant(variantId);

  /** Declarative variants declared by the open `materia.project.hxon` design project. */
  static function summaries(project:DesignProject):Array<ProjectVariantSummary> {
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
}
