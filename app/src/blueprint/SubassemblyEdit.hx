package app.blueprint;

import app.project.DesignProject;
import app.project.ProjectDocumentSession;
import app.project.ProjectFamilies;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedAssemblyEdit.LinkedAssemblyProposal;
import machinekit.authoring.RecipeDocument;
import projectkit.authoring.ProjectModel.ProjectLink;

/**
 * Linked assembly edits, and insertion, replacement and removal of linked parts, on the revision `base` they were
 * chosen from. Each success is one undo step on the session's recipe project; each failure leaves the assembly
 * unchanged.
 */
class SubassemblyEdit {
  /** Assembly documents of the open project that the open assembly can name. Cycles are refused on use. */
  public static function candidates(session:ProjectDocumentSession):Array<ProjectLink> {
    final design = session.designProject;
    final own = session.mechanicalDocumentId();
    return design == null || own == null ? []
      : design.links.filter(link -> link.kind == Assembly && link.id != own);
  }

  /** Part documents of the open project, any of which can be inserted or named by a linked part. */
  public static function parts(session:ProjectDocumentSession):Array<ProjectLink> {
    final design = session.designProject;
    return design?.links?.filter(link -> link.kind == Part) ?? [];
  }

  /** Published part documents of the open project (self-describing `.part.hxon` or legacy manifest family). */
  public static function families(session:ProjectDocumentSession):Array<ProjectLink> {
    final design = session.designProject;
    return design == null ? [] : design.links.filter(link -> link.kind == Part
      && ProjectFamilies.isLinkPublished(design, link));
  }

  internal static function editable(session:ProjectDocumentSession, project:RecipeProject,
      base:RecipeDocument):Result<Void, String> {
    if (session.mechanical != project || project.current.isClosed() || project.current.source != base)
      return Err("Stale link edit");
    if (!session.canSaveRecipeAssembly()) return Err("Open the assembly from its project to edit links");
    return Ok();
  }

  /** Publish a new recipe occurrence and its dependency set in one history step. */
  public static function insertFamily(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      id:String):Result<String, String> {
    _ = try editable(session, project, base);
    final design = session.designProject;
    final own = session.mechanicalDocumentId();
    if (!session.allowsProjectFamilies() || design == null || own == null) return Err("Project families unavailable");
    final link = design.links.find(candidate -> candidate.id == id);
    if (link == null || link.kind != Part) return Err('Unpublished part #$id');
    try {
      final source = design.read(id).item.document.source;
      final family = switch ProjectFamilies.resolveFamily(source, link.family) {
        case Ok(found):
          if (found == null) return Err('Unpublished part #$id');
          found;
        case Err(reason): return Err(reason);
      };
      final type = try ProjectFamilies.bind(design, id, source, family);
      final next = try base.insertFamily(type, link.label);
      final item = design.read(own, next.source.document).item;
      if (item.parts.get(id) != source) return Err("Family changed during insertion. Try again.");
      _ = try project.apply(base, Ok(next.source), DesignProject.variantFiles(item));
      return Ok(next.id);
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  /** Insert the project assembly `link`. Returns the new block ID. */
  public static function insert(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      link:ProjectLink):Result<String, String> {
    _ = try editable(session, project, base);
    final proposal = try LinkedAssemblyEdit.insert(base, link.label, link.id);
    _ = try apply(session, project, base, proposal);
    return Ok(proposal.id);
  }

  /** Insert the project part `link` as a top-level linked part. Returns the new block ID. */
  public static function insertPart(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      link:ProjectLink):Result<String, String> {
    _ = try editable(session, project, base);
    final proposal = try LinkedAssemblyEdit.insertPart(base, link.label, link.id);
    _ = try apply(session, project, base, proposal);
    return Ok(proposal.id);
  }

  /** Remove the top-level linked part `id`, suppressed or not. Parts inside linked assemblies have no ID here. */
  public static function removePart(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      id:String):Result<Bool, String> {
    _ = try editable(session, project, base);
    final proposal = try LinkedAssemblyEdit.removePart(base, id);
    return apply(session, project, base, proposal);
  }

  /**
   * Point the linked part or assembly `id` at another project document of the same kind. Its ID, name, placement and
   * relations stay as authored. A part that one of its relations cannot be solved with is refused.
   */
  public static function retarget(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      id:String, document:String):Result<Bool, String> {
    _ = try editable(session, project, base);
    if (LinkedAssemblyEdit.target(base, id) == document) return Ok(false);
    final proposal = try LinkedAssemblyEdit.retarget(base, id, document);
    return apply(session, project, base, proposal);
  }

  public static function place(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      id:String, axis:String, value:Float):Result<Bool, String> {
    _ = try editable(session, project, base);
    return project.apply(base, LinkedAssemblyEdit.setPlacement(base, id, axis, value));
  }

  /** Read the documents the proposal needs as they are saved now, including ones not loaded before. */
  internal static function apply(session:ProjectDocumentSession, project:RecipeProject, base:RecipeDocument,
      proposal:LinkedAssemblyProposal, ?expectedParts:Map<String, String>):Result<Bool, String> {
    final item = try read(session, proposal);
    if (expectedParts != null) {
      for (key => value in expectedParts) {
        if (item.parts.get(key) != value)
          return Err("Linked geometry changed. Cancel and insert again.");
      }
    }
    return project.apply(base, LinkedAssemblyEdit.publish(base, proposal, item.parts),
      DesignProject.variantFiles(item));
  }

  internal static function read(session:ProjectDocumentSession,
      proposal:LinkedAssemblyProposal):Result<projectkit.authoring.ProjectFiles.LinkedDocument, String> {
    final design = session.designProject;
    final own = session.mechanicalDocumentId();
    if (design == null || own == null) return Err("The assembly is not linked by the open project");
    try {
      return Ok(design.read(own, proposal.document).item);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }
}
