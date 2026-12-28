package machinekit.recipe.ui;

import app.core.project.DocumentSessionSurface;
import app.core.ui.PerspectiveCamera.PerspectiveRay;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.authoring.AssemblyView;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.ProjectPartFamily;
import machinekit.authoring.RecipeDocument;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.Connector;
import machinekit.component.MachineKitComponents;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import machinekit.recipe.ui.RecipeScene.RecipeSceneData;
import materia.assembly.AssemblyFrames;
import nativekit.scene.Material;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.SceneView;
import projectkit.authoring.ProjectFiles.LinkedDocument;
import projectkit.authoring.ProjectModel.ProjectFamily;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectReader;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import simkit.ui.JointHandles.JointHandlesHost;
import std.document.Document;

/** The design project whose documents a recipe assembly links to. */
interface RecipeDesignSurface {
  public final path:String;
  public private(set) var links:Array<ProjectLink>;

  /** The absolute path of a linked document. */
  public function location(link:ProjectLink):String;

  /** Reads document `id` and what it links to as saved now, or as `revision` has it. Throws when it cannot be read. */
  public function readLinked(id:String, ?revision:Document):LinkedDocument;

  /** Whether the part `link` can be inserted as a component family. */
  public function publishesFamily(link:ProjectLink):Bool;

  /** The family interface published by part `id`'s text `source` (or its legacy manifest entry), or null. */
  public function resolveFamily(id:String, source:String):Result<Null<ProjectFamily>, String>;
}

/** The scene that shows a recipe assembly, with what a pending insertion draws into it. */
interface RecipeSceneSurface extends SceneSurface {
  public private(set) var contentRevision:Int;
  public final insertionPreview:InsertionPresentation;

  /** The SceneKit scene, for runtime-only content that is not part of the document. */
  @:borrowed public function runtimeContentScene():Scene;

  /** The node that shows object `id`, or null when there is none. */
  public function objectNode(id:String):Null<NodeId>;
  public function runtimePartNodes(id:String):Array<NodeId>;
  public function runtimeNodesForSource(source:String):Array<NodeId>;
  public function collidingMaterial():Material;

  /** Publishes display-only nodes. The document's content and the simulation environment stay unchanged. */
  public function publishDisplayNodes():Void;

  /** The visible surface or edge that `ray` hits in `view`, with the world point in metres. */
  public function pickHitRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0):{
    edge:Bool,
    face:Int,
    id:String,
    x:Float,
    y:Float,
    z:Float
  };
}

/** The 3D viewport in which recipe placements and mates are edited. */
interface RecipeViewportSurface {
  /** Whether a viewport drag or modal pick is currently active. */
  public function dragging():Bool;

  /** Shows objects at other poses until the next call. Null shows them where the document has them. */
  public function previewPlacement(poses:Null<Array<SimulationPoseVisual>>):Void;

  /** Sends the next clicks on faces to `tool`, until it finishes or is cancelled. */
  public function beginMatePick(tool:MatePickTool):Void;

  /** The mate being picked, or null. */
  public function activeMatePick():Null<MatePickTool>;

  /** Ends the current drag or pick and drops what it changed. */
  public function cancelGesture():Void;
}

/** Interference between the parts of one assembly revision. */
typedef RecipeInterference = {
  final revision:RecipeProjection;
  final report:InterferenceReport;
}

/**
 * The document session that a recipe assembly is open in. It holds the transient editing state of the inspector and the
 * viewport handles, and replaces the open document. The recipe operations have default implementations.
 */
interface RecipeSessionSurface extends DocumentSessionSurface, JointHandlesHost {
  /** The open recipe project, or null when the document is another kind. */
  @:borrowed public var mechanical:Null<RecipeProject> {
    get;
  }
  public var recipeScene:RecipeSceneSurface {
    get;
  }
  /** The design project the open document belongs to, or null. */
  public var recipeDesign:Null<RecipeDesignSurface> {
    get;
  }
  /** The most memory, estimated, that the undo history of a recipe may retain. */
  public var recipeHistoryBytes:Int {
    get;
  }

  public var insertion:Null<PartInsertion>;
  /** The unapplied pattern edit of this document, previewed in the viewport. */
  public var patternDraft:Null<PatternDraft>;
  public var recipeDraft:Null<RecipeInspector>;
  public var placementError:Null<String>;
  /** Resets optimistic inspector controls, even when the same error repeats. */
  public var mateRejectionRevision:Int;
  /** Advisory result of the last interference check. It is never saved and is not part of history. */
  public var interference:Null<RecipeInterference>;
  /** Changes whenever the result or its highlighted pair does. */
  public var interferenceRevision:Int;
  /** Choices held by the screw inspector between rebuilds. */
  public var screwSeatChoice:Null<String>;
  public var screwLengthChoice:Null<Float>;
  /** Saved files this assembly uses that its geometry does not show yet. */
  public var pendingRefresh:Array<String>;
  public var assemblyRefreshError:Null<String>;

  public function isDirty():Bool;

  /** The first file behind the open document whose text on disk is not the one read here, or null. */
  public function changedOnDisk(skipped:Array<String>):Null<String>;

  /**
   * Replaces the open document by `project`, shown as `shown`, and returns its scene. A failure throws, and leaves
   * `project` for the caller to close.
   */
  public function installRecipe(project:RecipeProject, shown:RecipeSceneData, file:Null<String>,
      background:Bool):RecipeSceneSurface;

  /** Runs `open`, which replaces the document by the saved `item`, and stays in the same design project. */
  public function reopenRecipe(item:LinkedDocument, open:() -> Void):Void;

  public function activeInsertion():Null<PartInsertion> return insertion?.live(this) == true ? insertion : null;

  public function rejectMateEdit(id:String, reason:String):Void rejectEdit('Mate #$id · $reason');

  public function rejectEdit(message:String):Void {
    placementError = message;
    mateRejectionRevision++;
  }

  public function allowsProjectFamilies():Bool return RecipeSessionState.registry(this) == null;

  public function canCheckInterference():Bool return mechanical?.current?.assembly != null;

  /** Check the accepted revision. Runs synchronously, so only call it for an explicit user action. */
  public function checkInterference():InterferenceReport return ProjectRecipeController.checkInterference(this);

  /** Null when there is no result for the revision now shown. */
  public function interferenceReport():Null<InterferenceReport> return ProjectRecipeController.interferenceReport(this);

  /** Highlight both occurrences of a reported pair and select the first. */
  public function selectInterference(pair:InterferencePair):Bool
    return ProjectRecipeController.selectInterference(this, pair);

  /** Discard the result and its highlight after anything moves or changes. */
  public function invalidateInterference():Void ProjectRecipeController.invalidateInterference(this);

  /** Manifest ID of the open assembly. With an occurrence path it identifies an occurrence in the project. */
  public function mechanicalDocumentId():Null<String> return ProjectRecipeController.mechanicalDocumentId(this);

  /** Whether linked parts can be placed: a saveable assembly that has some. */
  public function canSaveAssembly():Bool return ProjectRecipeController.canSaveAssembly(this);

  /** Whether the open recipe assembly is project-linked, so its source edits can be saved. */
  public function canSaveRecipeAssembly():Bool return ProjectRecipeController.canSaveRecipeAssembly(this);

  /** The concentric mate of part `sceneId` that can be made a prismatic joint, or null. */
  public function prismaticCandidate(sceneId:String):Null<CoaxialMate>
    return ProjectRecipeController.prismaticCandidate(this, sceneId);

  /** Make the mate chosen on revision `base` a prismatic joint, as one undoable source edit. */
  public function makePrismatic(base:RecipeDocument, mate:CoaxialMate):Result<Bool, String>
    return ProjectRecipeController.makePrismatic(this, base, mate);

  /** The concentric mate of part `sceneId` that can be made a revolute joint, or null. */
  public function revoluteCandidate(sceneId:String):Null<CoaxialMate>
    return ProjectRecipeController.revoluteCandidate(this, sceneId);

  /** Make the mate chosen on revision `base` a revolute joint, as one undoable source edit. */
  public function makeRevolute(base:RecipeDocument, mate:CoaxialMate):Result<Bool, String>
    return ProjectRecipeController.makeRevolute(this, base, mate);

  /** Seat one screw on the revision `base` the choice was made from, as one undoable source edit. */
  public function placeScrew(base:RecipeDocument, plate:String, connector:String, size:String,
      length:Float):Result<Bool, String>
    return ProjectRecipeController.placeScrew(this, base, plate, connector, size, length);

  /** Put one through bolt with washers and nut on the revision `base` the seat was chosen from. */
  public function placeBoltStack(base:RecipeDocument, plate:String, connector:String):Result<Bool, String>
    return ProjectRecipeController.placeBoltStack(this, base, plate, connector);

  public function selectedJointMemberId():Null<String> {
    final project = mechanical;
    final scene = recipeScene;
    if (!canSaveAssembly() || project == null || !scene.isVisible(scene.selectedId)) return null;
    return project.current.memberOf(scene.selectedId);
  }

  public function selectedObjectCenter():Null<Array<Float>> {
    final item = recipeScene.sceneObject(recipeScene.selectedId);
    return item == null ? null : [item.x, item.y, item.z];
  }

  public function currentRecipeSource():Null<RecipeDocument> return mechanical?.current?.source;

  public function currentRecipeAssembly():Null<AssemblyView> return mechanical?.current?.assembly;

  public function applyJointEdit(base:RecipeDocument, proposal:Result<RecipeDocument, String>):Void {
    final project = mechanical;
    if (project == null) return;
    switch project.apply(base, proposal) {
      case Err(reason): placementError = reason;
      case Ok(_): placementError = null;
    }
  }
}

/** What the host offers the recipe commands and inspector beyond `WorkbenchHost`. */
interface RecipeHostService {
  /** The document in front, whatever its kind; another one after a tab switch. */
  public var recipeSession:RecipeSessionSurface {
    get;
  }
  /** Null without a window. */
  @:borrowed public var recipeViewport:Null<RecipeViewportSurface> {
    get;
  }

  /** The label of the group selected in the scene tree, or null when an object is selected. */
  public function selectedGroupLabel():Null<String>;
  public function selectTreeKey(key:String):Void;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `RecipeHostService`. */
class RecipeHostServices {
  public static final HOST = ExtensionKey<RecipeHostService>("recipe.host-service", raw -> raw as? RecipeHostService);
}

/**
 * Typed `DocumentSessionSurface.extensions` slots owned by `machinekit.recipe.ui` so host apps do
 * not need a direct dependency on `machinekit` core types (`ComponentRegistry`, `InterferenceReport`).
 */
class RecipeSessionState {
  public static final REGISTRY = ExtensionKey<ComponentRegistry>("machinekit.recipe.registry",
    raw -> raw as? ComponentRegistry);
  public static final PLACEMENT_REPORT = ExtensionKey<InterferenceReport>("machinekit.recipe.placement-report",
    raw -> raw as? InterferenceReport);

  public static function setRegistry(session:DocumentSessionSurface, registry:Null<ComponentRegistry>):Void
    session.extensions.set(REGISTRY, registry);

  @:borrowed public static function registry(session:DocumentSessionSurface):Null<ComponentRegistry>
    return session.extensions.get(REGISTRY);

  @:borrowed public static function placementReport(session:DocumentSessionSurface):Null<InterferenceReport>
    return session.extensions.get(PLACEMENT_REPORT);

  public static function setPlacementReport(session:DocumentSessionSurface, report:Null<InterferenceReport>):Void
    session.extensions.set(PLACEMENT_REPORT, report);

  public static function clearPlacementReport(session:DocumentSessionSurface):Void
    _ = session.extensions.remove(PLACEMENT_REPORT);
}

/** Binds `ProjectFamily` metadata from a `RecipeDesignSurface` into `ComponentType` / `ComponentRegistry`. */
class RecipeProjectFamilies {
  public static function bind(projectPath:String, id:String, source:String,
      family:ProjectFamily):Result<ComponentType, String> {
    final frames:Array<Connector> = family.base
      ? [{name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}] : [];
    return ProjectPartFamily.bind(id, source, family.inputs, frames, projectPath);
  }

  public static function type(design:RecipeDesignSurface, link:ProjectLink,
      source:String):Result<Null<ComponentType>, String> {
    final family = try design.resolveFamily(link.id, source);
    if (family == null) return Ok(null);
    return bind(design.path, link.id, source, family).map<Null<ComponentType>>(t -> t);
  }

  public static function registry(design:RecipeDesignSurface, document:Document,
      parts:Map<String, String>):Null<ComponentRegistry> {
    var result:Null<ComponentRegistry> = null;
    for (block in document.roots[0].children) {
      final id = ProjectReader.projectPartId(block);
      if (id == null) continue;
      if (result == null) {
        result = ComponentRegistry();
        for (builtin in MachineKitComponents.defaultRegistry().all()) result.register(builtin);
      }
      if (result.has(ProjectReader.PROJECT_PART + id)) continue;
      final source = parts.get(id) ?? throw Exception('Missing project part #$id');
      final family = switch design.resolveFamily(id, source) {
        case Ok(found):
          if (found == null) throw Exception('Publish part #$id as a family before opening this assembly.');
          found;
        case Err(reason): throw Exception(reason);
      };
      final frames:Array<Connector> = family.base
        ? [{name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}] : [];
      switch ProjectPartFamily.bind(id, source, family.inputs, frames, design.path) {
        case Ok(bound): result.register(bound);
        case Err(reason): throw Exception(reason);
      }
    }
    return result;
  }
}
