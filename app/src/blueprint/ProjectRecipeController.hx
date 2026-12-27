package app.blueprint;

import app.project.DesignProject;
import app.project.ProjectDocumentSession;
import app.project.ProjectFamilies;
import app.project.ProjectPersistence;
import app.simulation.SensorConfiguration;
import app.ui.EditorScene;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.RecipeDocument;
import std.document.Document;
import std.document.DocumentVariant;

/**
 * Mechanical recipe authoring controller extracted from `ProjectDocumentSession`: owns recipe
 * opening, interference checking, mate-to-joint conversion, fastener placement, and dependent
 * part refresh.
 */
class ProjectRecipeController {
  public static function checkInterference(session:ProjectDocumentSession):InterferenceReport {
    final project = session.mechanical ?? throw new Exception("No assembly to check");
    final current = project.current;
    final view = current.assembly ?? throw new Exception("No assembly to check");
    invalidateInterference(session);
    final report = InterferenceCheck.run([for (entry in view.occurrences()) {
      id: entry.occurrenceId,
      borrow: () -> current.occurrenceInstance(entry.path).shape()
    }], view.engagementAllowance);
    session.interference = {revision: current, report: report};
    session.interferenceRevision++;
    return report;
  }

  public static function interferenceReport(session:ProjectDocumentSession):Null<InterferenceReport> {
    final held = session.interference;
    final project = session.mechanical;
    return held == null || project == null || held.revision != project.current ? null : held.report;
  }

  public static function selectInterference(session:ProjectDocumentSession, pair:InterferencePair):Bool {
    final report = interferenceReport(session);
    if (report == null || !report.interfering.contains(pair)) return false;
    final ids = [RecipeScene.objectId(pair.a), RecipeScene.objectId(pair.b)];
    session.scene.select(ids[0]);
    session.scene.highlightObjects(ids);
    session.interferenceRevision++;
    return true;
  }

  public static function invalidateInterference(session:ProjectDocumentSession):Void {
    if (session.interference == null) return;
    session.interference = null;
    session.scene.highlightObjects(null);
    session.interferenceRevision++;
  }

  public static function mechanicalDocumentId(session:ProjectDocumentSession):Null<String> {
    final project = session.designProject;
    if (session.mechanical == null || project == null || session.path == null) return null;
    for (link in project.links) {
      if (project.location(link) == session.path) return link.id;
    }
    return null;
  }

  public static function canSaveAssembly(session:ProjectDocumentSession):Bool {
    final project = session.mechanical;
    return project != null && canSaveRecipeAssembly(session) && project.current.source.hasLinkedParts();
  }

  public static function canSaveRecipeAssembly(session:ProjectDocumentSession):Bool {
    final project = session.mechanical;
    return project != null && project.current.source.document.roots[0].kind == "assembly"
      && session.designProject != null && session.path != null;
  }

  public static function prismaticCandidate(session:ProjectDocumentSession, sceneId:String):Null<CoaxialMate> {
    final project = session.mechanical;
    if (project == null || !canSaveAssembly(session)) return null;
    final source = project.current.source;
    final member = project.current.memberOf(sceneId);
    return source.coaxialMates().find(mate -> mate.child == member && source.prismaticRefusal(mate) == null);
  }

  public static function makePrismatic(session:ProjectDocumentSession, base:RecipeDocument,
      mate:CoaxialMate):Result<Bool, String> {
    final project = session.mechanical;
    if (project == null || !canSaveAssembly(session))
      return Err("Joints can be made only in a project-linked assembly");
    if (project.current.source != base) return Err("Stale joint conversion");
    return project.apply(base, base.makePrismatic(mate));
  }

  public static function revoluteCandidate(session:ProjectDocumentSession, sceneId:String):Null<CoaxialMate> {
    final project = session.mechanical;
    if (project == null || !canSaveAssembly(session)) return null;
    final source = project.current.source;
    final member = project.current.memberOf(sceneId);
    return source.coaxialMates().find(mate -> mate.child == member && source.revoluteRefusal(mate) == null);
  }

  public static function makeRevolute(session:ProjectDocumentSession, base:RecipeDocument,
      mate:CoaxialMate):Result<Bool, String> {
    final project = session.mechanical;
    if (project == null || !canSaveAssembly(session))
      return Err("Joints can be made only in a project-linked assembly");
    if (project.current.source != base) return Err("Stale joint conversion");
    return project.apply(base, base.makeRevolute(mate));
  }

  public static function placeScrew(session:ProjectDocumentSession, base:RecipeDocument, plate:String,
      connector:String, size:String, length:Float):Result<Bool, String> {
    final project = session.mechanical;
    if (project == null || !canSaveRecipeAssembly(session))
      return Err("Screws can be placed only in a project-linked recipe assembly");
    if (project.current.source != base) return Err("Stale screw placement");
    return project.apply(base, project.current.motorMounts().placeScrew(plate, connector, size, length));
  }

  public static function placeBoltStack(session:ProjectDocumentSession, base:RecipeDocument, plate:String,
      connector:String):Result<Bool, String> {
    final project = session.mechanical;
    if (project == null || !canSaveRecipeAssembly(session))
      return Err("Bolts can be placed only in a project-linked recipe assembly");
    if (project.current.source != base) return Err("Stale bolt placement");
    return project.apply(base, project.current.motorMounts().placeBoltStack(plate, connector));
  }

  public static function openMechanical(session:ProjectDocumentSession, absolute:Null<String>, parsed:Document,
      parts:Null<Map<String, String>>, background:Bool = false, ?owner:DesignProject):Void {
    switch materia.hxon.AssemblyContract.resolve(parsed) {
      case Ok(Recipe):
      case Ok(Structural): throw new Exception(structuralCapability(parsed));
      case Err(reason): throw new Exception(reason);
    }
    final registry = session.recipeRegistry
      ?? (owner != null && parts != null ? ProjectFamilies.registry(owner, parsed, parts) : null);
    final recipe = switch RecipeDocument.loadRegistered(parsed, parts, registry, owner?.path) {
      case Ok(value): value;
      case Err(reason): throw new Exception(reason);
    };
    var next:Null<EditorScene> = null;
    var revision = session.generation + 1;
    final project = new RecipeProject("project", recipe, view -> {
      final target = next;
      if (target != null) {
        final problem = session.variantProblem(view.source.document.source);
        if (problem != null) return Err(problem);
        final update = RecipeScene.prepare(view, ++revision);
        for (record in update.records) {
          final previous = target.object(record.id);
          if (previous != null) {
            record.visible = previous.visible;
            record.hiddenBy = previous.hiddenBy.copy();
          }
        }
        target.replaceGeneratedGeometry(update.records, update.meshes);
        session.placementReport = null;
        session.insertion = null;
        invalidateInterference(session);
        session.placementError = null;
      }
      return Ok();
    }, ProjectDocumentSession.MAX_HISTORY_ESTIMATED_BYTES);
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      final data = RecipeScene.prepare(project.current, session.generation + 1);
      next = new EditorScene(data.records, project.document, null, data.meshes, viewOnly: true);
      next.prepareCadDetails();
      nextSensors = new SensorConfiguration(null, project.document);
      handedOff = true;
      session.replace(next, nextSensors, absolute, null, project.document, background);
      session.mechanical = project;
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      project.close();
      throw error;
    }
  }

  static function structuralCapability(parsed:Document):String {
    final compiled = switch materia.hxon.AssemblyHxon.parse(parsed.source) {
      case Ok(value): value;
      case Err(reason): return "Structural assembly: " + reason;
    };
    return 'Structural assembly "${compiled.definition.id}" (${materia.hxon.AssemblyContract.STRUCTURAL}) has no '
      + "geometry the project viewport can build: it describes components, connectors and joints, and part_source "
      + "links are not loaded. The file was not changed. Edit it as HXON source.";
  }

  static function usesFile(layers:Null<DocumentVariant>, saved:String):Bool
    return layers != null && layers.layers.exists(layer -> layer.path == saved);

  public static function refreshSavedPart(session:ProjectDocumentSession, saved:String):Null<String> {
    final project = session.designProject;
    final assembly = session.mechanical;
    if (project == null || assembly == null) return null;
    final source = assembly.current.source;
    if (saved == session.path) return null;
    final uses = usesFile(session.variant, saved) || assembly.variantFiles.contains(saved)
      || project.links.exists(link -> source.referencesPart(link.id) && project.location(link) == saved);
    if (!uses) return null;
    if (!session.pendingRefresh.contains(saved)) session.pendingRefresh.push(saved);
    return retryRefresh(session, true);
  }

  public static function retryRefresh(session:ProjectDocumentSession, background:Bool = false):Null<String> {
    final project = session.designProject;
    if (session.pendingRefresh.length == 0 || project == null || session.mechanical == null) return null;
    final link = project.links.find(candidate -> project.location(candidate) == session.path);
    if (link == null) return null;
    try {
      if (session.isDirty()) throw new Exception("The assembly has unsaved changes. Save or undo them to refresh.");
      if (session.recipeDraft?.live(session) == true && session.recipeDraft?.hasChanges() == true)
        throw new Exception("Apply or cancel the component edit before refreshing.");
      if (session.patternDraft?.live(session) == true)
        throw new Exception("A pattern edit is open. Apply or cancel it, then save to refresh.");
      final item = project.read(link.id).item;
      if (ProjectPersistence.changedOnDisk(session, session.pendingRefresh) != null)
        throw new Exception("The assembly changed on disk. Reopen it to load the changes.");
      openMechanical(session, session.path, item.document, item.parts, background, project);
      session.variant = item.variant;
      session.savedSource = item.variant == null ? item.document.source : null;
      if (session.mechanical != null) session.mechanical.variantFiles = DesignProject.variantFiles(item);
      session.designProject = project;
      return null;
    } catch (failure:Exception) {
      session.assemblyRefreshError = 'Showing previous geometry for ${link.label}. ${failure.message}';
      return session.assemblyRefreshError;
    }
  }
}
