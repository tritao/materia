package app.recipe;

import app.project.DesignProject;
import app.project.ProjectDocumentSession;
import app.project.ProjectFamilies;
import app.project.ProjectPersistence;
import app.ui.EditorScene;
import cadkit.parametric.InstanceElement;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.RecipeDocument;
import machinekit.document.MachineKitRecipes;
import machinekit.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import simkit.ui.SensorConfiguration;
import std.document.Document;
import std.document.DocumentVariant;

/**
 * Mechanical recipe authoring controller extracted from `ProjectDocumentSession`: owns recipe
 * opening, interference checking, mate-to-joint conversion, fastener placement, and dependent
 * part refresh.
 */
class ProjectRecipeController {
  public static function checkInterference(session:ProjectDocumentSession):InterferenceReport {
    final project = session.mechanical ?? throw Exception("No assembly to check");
    final current = project.current;
    final view = current.assembly ?? throw Exception("No assembly to check");
    invalidateInterference(session);
    final report = InterferenceCheck.run([for (entry in view.occurrences()) {
      id: entry.occurrenceId,
      borrow: () -> current.occurrenceInstance(entry.path).shape()
    }], view.engagementAllowance);
    session.interference = {revision: current, report: report};
    session.bumpInterferenceRevision();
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
    session.bumpInterferenceRevision();
    return true;
  }

  public static function invalidateInterference(session:ProjectDocumentSession):Void {
    if (session.interference == null) return;
    session.interference = null;
    session.scene.highlightObjects(null);
    session.bumpInterferenceRevision();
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
    validateRecipeDocument(parsed);
    final registry = session.recipeRegistry
      ?? (if (owner != null && parts != null) ProjectFamilies.registry(owner, parsed, parts) else null);
    final recipe = switch RecipeDocument.loadRegistered(parsed, parts, registry, owner?.path) {
      case Ok(value): value;
      case Err(reason): throw Exception(reason);
    };
    var next:Null<EditorScene> = null;
    var revision = session.generation + 1;
    final project = RecipeProject("project", recipe, view -> {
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
        session.setPlacementReport(null);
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
      next = EditorScene(data.records, project.document, null, data.meshes, viewOnly: true);
      next.prepareCadDetails();
      nextSensors = SensorConfiguration(null, project.document);
      handedOff = true;
      session.replace(next, nextSensors, absolute, null, project.document, background);
      session.setMechanical(project);
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      project.close();
      throw error;
    }
  }

  static function validateRecipeDocument(parsed:Document):Void {
    if (parsed.roots.length != 1) throw Exception("Assembly document: expected one root block");
    final root = parsed.roots[0];
    if (root.kind != "assembly" && root.kind != "components") {
      throw Exception('Unsupported mechanical assembly root "${root.kind}"');
    }
    final contract = root.field("contract");
    if (contract != null) {
      switch contract.expression {
        case Text("machinekit.recipe"):
        case Text(other):
          throw Exception('Unsupported assembly contract "$other" (legacy structural assemblies are retired; use ADR-006 blueprint assemblies)');
        default:
          throw Exception("Assembly contract must be a text literal");
      }
    }
    final versionField = root.field("version");
    if (versionField == null) throw Exception("A recipe assembly requires version = 1");
    final versionNum = switch versionField.expression {
      case Decimal(spelling, ""):
        switch Int.parse(spelling) {
          case Ok(value): value;
          default: null;
        }
      default: null;
    };
    if (versionNum == null) throw Exception("Recipe assembly version must be a literal integer");
    if (root.kind == "assembly" && versionNum != 1) {
      throw Exception('Unsupported recipe assembly version $versionNum; expected 1');
    }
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
      if (session.isDirty()) throw Exception("The assembly has unsaved changes. Save or undo them to refresh.");
      if (session.recipeDraft?.live(session) == true && session.recipeDraft?.hasChanges() == true)
        throw Exception("Apply or cancel the component edit before refreshing.");
      if (session.patternDraft?.live(session) == true)
        throw Exception("A pattern edit is open. Apply or cancel it, then save to refresh.");
      final item = project.read(link.id).item;
      if (ProjectPersistence.changedOnDisk(session, session.pendingRefresh) != null)
        throw Exception("The assembly changed on disk. Reopen it to load the changes.");
      openMechanical(session, session.path, item.document, item.parts, background, project);
      session.setVariant(item.variant);
      session.savedSource = item.variant == null ? item.document.source : null;
      final refreshed = session.mechanical;
      if (refreshed != null) refreshed.variantFiles = DesignProject.variantFiles(item);
      session.setDesignProject(project);
      return null;
    } catch (failure:Exception) {
      session.setAssemblyRefreshError('Showing previous geometry for ${link.label}. ${failure.message}');
      return session.assemblyRefreshError;
    }
  }

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public static function extrusionTarget(session:ProjectDocumentSession, sceneId:String):Null<ExtrusionTarget> {
    final recipe = session.recipeDocument;
    final state = session.assemblyRuntime;
    if (recipe == null || state == null || !sceneId.startsWith("project:")) return null;
    final occurrence = sceneId.removePrefix("project:");
    for (element in recipe.allElements()) {
      final identity = element.property("machinekit.occurrence");
      if (!(element is InstanceElement) || identity == null || identity.value != occurrence) continue;
      final part = MachineKitRecipes.component(element);
      if (!(part is machinekit.extrusion.ExtrusionMember)) return null;
      final pose = state.worldPose(occurrence);
      final factor = session.assemblyMetresPerUnit * 1000;
      return {
        member: part,
        pose: AssemblyFrame(pose.x * factor, pose.y * factor, pose.z * factor, pose.qx, pose.qy, pose.qz, pose.qw)
      };
    }
    return null;
  }

  /** Edit a generated part and rebuild its geometry within the project history. */
  public static function applyRecipeEdit(session:ProjectDocumentSession, label:String, change:() -> Void):Bool {
    final recipe = session.recipeDocument;
    if (recipe == null || session.projectReference == null) throw "This project has no editable recipe document";
    final activeRecipe = recipe;
    // A failed action leaves the editor history where it was, so the recipe has to go back too.
    function refresh(revert:() -> Void):Void {
      try ProjectPersistence.refreshRecipeScene(session) catch (error:Exception) {
        revert();
        try ProjectPersistence.refreshRecipeScene(session) catch (_:Exception) {
          // `error` is what is reported; the recipe is already back to its last good state.
        }
        throw error;
      }
    }
    var first = true;
    return session.edits.apply(label, () -> {
      if (first) {
        // Cancelling, unlike undoing, keeps the recipe's redo entries, which the editor history also keeps.
        final transaction = activeRecipe.beginTransaction();
        try change() catch (error:Exception) {
          transaction.cancel();
          throw error;
        }
        refresh(() -> transaction.cancel());
        transaction.commit();
        first = false;
      } else {
        if (!activeRecipe.redo()) throw "Recipe redo history is out of sync";
        refresh(() -> {
          activeRecipe.undo();
        });
      }
    }, () -> {
      if (!activeRecipe.undo()) throw "Recipe undo history is out of sync";
      refresh(() -> {
        activeRecipe.redo();
      });
    });
  }

  public static function releaseFrameRecipes(session:ProjectDocumentSession,
      except:Null<cadkit.parametric.Document>):Void {
    for (recipe in session.retainedFrameRecipes) {
      if (recipe != except) {
        MachineKitRecipes.forget(recipe);
        recipe.close();
      }
    }
    session.retainedFrameRecipes.truncate(0);
  }

  public static function forgetAndCloseRecipe(recipe:Null<cadkit.parametric.Document>):Void {
    if (recipe != null) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
    }
  }

  public static function encodeRecipe(recipe:Null<cadkit.parametric.Document>):Null<String>
    return recipe == null ? null : MachineKitRecipes.encode(recipe);

  public static function decodeRecipe(text:Null<String>):Null<cadkit.parametric.Document> {
    if (text == null) return null;
    machinekit.extrusion.ExtrusionComponents.registerDefault();
    return MachineKitRecipes.decode(text);
  }

  public static function reconcileRecipe(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } {
    machinekit.extrusion.ExtrusionComponents.registerDefault();
    return MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
  }
}
