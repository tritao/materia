package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.persistence.DesignProject;
import app.persistence.ProjectFamilies;
import materia.cad.ui.HxonPartProject;
import materia.project.authoring.ProjectReader;
import materia.project.authoring.PurePartComponent;
import materia.sim.blueprint.ui.FamilyDraft.FamilyDraftSlot;
import materia.sim.blueprint.ui.FamilyDraft.FamilyPublishHost;
import materia.sim.blueprint.ui.FamilyDraft.PublishedFamilyInfo;

/** What family publishing needs of the open design project; the application's session provides it. */
interface FamilyProjectSession {
  public var session:DocumentSessionSurface {
    get;
  }
  public function designProject():Null<DesignProject>;
  public function isDirty():Bool;
}

/** The family publishing draft of the open part, when the design project links it. */
class ProjectFamilyDrafts {
  public static function of(host:FamilyProjectSession):Null<FamilyDraft> {
    final session = host.session;
    final project = host.designProject();
    final part = session.sceneSurface.extensions.get(HxonPartProject.SCENE_KEY)?.current?.partDocument;
    if (project == null || part == null) return null;
    final link = project.links.find(item -> item.kind == Part && project.location(item) == session.path);
    if (link == null) return null;
    final slot = session.extensions.getOrCreate(FamilyDraft.DOC_KEY, () -> FamilyDraftSlot());
    var draft = slot.draft;
    if (draft == null || !draft.matches(project.path, link.id, part.source)) {
      draft = FamilyDraft(ProjectFamilyPublishHost(host, project, link.id, link.family), link.id, part);
      slot.draft = draft;
    }
    return draft;
  }
}

private class ProjectFamilyPublishHost implements FamilyPublishHost {
  public function new(final owner:FamilyProjectSession, final project:DesignProject, final linkId:String,
      final legacy:Null<materia.project.authoring.ProjectModel.ProjectFamily>) {}

  function openPart():Null<HxonPartProject>
    return owner.session.sceneSurface.extensions.get(HxonPartProject.SCENE_KEY);

  public function matches(projectKey:String, otherLinkId:String, _source:String):Bool
    return project.path == projectKey && linkId == otherLinkId
      && openPart()?.current?.partDocument?.source == _source;

  public function isCurrent(draft:FamilyDraft):Bool return ProjectFamilyDrafts.of(owner) == draft;
  public function isDirty():Bool return owner.isDirty();
  public function diskSource():String return project.read(linkId).item.document.source;

  public function resolveFamily(source:String, ?useLegacy:Bool):Result<Null<PublishedFamilyInfo>, String> {
    final resolved = try ProjectFamilies.resolveFamily(source, useLegacy == true ? legacy : null);
    if (resolved == null) return Ok(null);
    return Ok({base: resolved.base, inputs: resolved.inputs});
  }

  public function bindFamily(nextSource:String, info:PublishedFamilyInfo):Result<String, String> {
    _ = info;
    final published = try ProjectFamilies.resolveFamily(nextSource);
    if (published == null) return Err("No published family interface found in part");
    return PurePartComponent.describe(ProjectReader.PROJECT_PART + linkId, nextSource).map(part -> part.id);
  }

  public function applyAndSave(nextSource:String):Void {
    final part = openPart() ?? throw Exception("No open part");
    final changed = switch part.applySource("Update part interface", nextSource) {
      case Ok(didChange): didChange;
      case Err(reason): throw Exception(reason);
    };
    if (changed) {
      try {
        owner.session.save();
      } catch (saveFailure:Exception) {
        if (owner.session.document.canUndo) _ = owner.session.document.undo();
        throw saveFailure;
      }
    }
  }
}
