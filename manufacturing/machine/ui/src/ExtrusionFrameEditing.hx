package materia.machine.ui;

import app.core.editor.ProjectEditCoordinator;
import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.headless.GeneratedAssemblyScene;
import app.headless.MachineArtifacts;
import app.headless.MateriaProjectRunner;
import app.headless.ProjectArtifactLoader;
import app.headless.SceneArtifactValidators;
import app.headless.pipeline.ProjectMaterializer;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectSceneRecord;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.parametric.InstanceElement;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionFrameBuilder;
import materia.machine.extrusion.ExtrusionFrameSettings;
import materia.machine.extrusion.ExtrusionMember;
import materia.machine.extrusion.ExtrusionMount;
import materia.machine.extrusion.ExtrusionProfile;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.material.MaterialDef;
import materia.project.SceneArtifact;
import materia.project.scene.SceneObjectData;

/** Snapshot of a rectangular frame project prior to resize. */
typedef ExtrusionFrameResizeContext = {
  final saved:ProjectSaveData;
  final before:GeneratedAssemblyScene;
  final recipeBefore:Document;
  final runtime:AssemblyState;
  final materials:Array<MaterialDef>;
}

/** Evaluated frame state applied to the session during resize, undo, or redo. */
typedef ResizedFramePayload = {
  final evaluated:GeneratedAssemblyScene;
  final data:Array<SceneObjectData>;
  final recipe:Document;
  final definition:AssemblyDefinition;
  final state:AssemblyState;
  final dependentJointIds:Null<Array<String>>;
}

/** Narrow session surface used by `ExtrusionFrameEditing` to inspect and edit rectangular frame recipes. */
interface ExtrusionFrameSessionSurface {
  public var edits:ProjectEditCoordinator {
    get;
  }
  public var projectReference:Null<String> {
    get;
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get;
  }
  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get;
  }

  public function extrusionAssemblyRuntime():Null<AssemblyState>;
  public function assemblyUnitMetres():Float;
  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext;
  public function retainFrameRecipe(recipe:Document):Void;
  public function applyResizedFrame(payload:ResizedFramePayload):Void;
  public function refreshRecipeSceneForEdit():Void;

  public function extrusionFrameSettings():Null<ExtrusionFrameBuilder> return ExtrusionFrameEditing.settings(this);

  public function extrusionFrameProblems(proposed:ExtrusionFrameBuilder):Array<String>
    return ExtrusionFrameEditing.problems(this, proposed);

  public function resizeExtrusionFrame(proposed:ExtrusionFrameBuilder):Bool
    return ExtrusionFrameEditing.resize(this, proposed);

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<ExtrusionTarget>
    return ExtrusionFrameEditing.extrusionTarget(this, sceneId);

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool
    return ExtrusionFrameEditing.applyRecipeEdit(this, label, change);
}

/**
 * Recipes kept open for the frame resizes in a document's history. Disposing closes them, except the document's
 * `current` recipe, which its owner closes after the scene.
 */
class ExtrusionFrameRecipes implements std.Disposable {
  final retained:Array<Document> = [];
  final current:() -> Null<Document>;

  public function new(escaping current:() -> Null<Document>) this.current = current;

  public function retain(recipe:Document):Void {
    if (!retained.contains(recipe)) retained.push(recipe);
  }

  public function dispose():Void {
    for (recipe in retained) {
      if (recipe != current()) ExtrusionFrameEditing.forgetAndCloseRecipe(recipe);
    }
    retained.truncate(0);
  }
}

/**
 * Generated extrusion-frame and CadKit recipe document editing within a project's shared history;
 * authored attachments keep stable parent IDs.
 */
class ExtrusionFrameEditing {
  /** Document session extension slot of the session's frame recipe surface. */
  public static final SESSION_KEY = ExtensionKey<ExtrusionFrameSessionSurface>("machine.extrusion-frame-session",
    raw -> raw as? ExtrusionFrameSessionSurface);
  /** Document session extension slot of the recipes retained for frame resizes. */
  public static final DOC_KEY = ExtensionKey<ExtrusionFrameRecipes>("machine.extrusion-frame-recipes",
    raw -> raw as? ExtrusionFrameRecipes);

  /** Returns the `ExtrusionFrameSessionSurface` registered on `session`, or null when absent. */
  public static function of(session:DocumentSessionSurface):Null<ExtrusionFrameSessionSurface>
    return session.extensions.get(SESSION_KEY);

  /** Returns the `ExtrusionFrameSessionSurface` registered on `session`, or throws when missing. */
  public static function require(session:DocumentSessionSurface):ExtrusionFrameSessionSurface
    return session.extensions.get(SESSION_KEY)
      ?? throw Exception("Document session is missing ExtrusionFrameSessionSurface");

  public static function settings(session:ExtrusionFrameSessionSurface):Null<ExtrusionFrameBuilder> {
    final recipe = session.recipeDocument;
    final definition = session.projectAssemblyDefinition;
    if (recipe == null || definition == null || definition.id != "rectangular-extrusion-frame") return null;
    return ExtrusionFrameSettings.read(recipe, true);
  }

  public static function properties(session:ExtrusionFrameSessionSurface):Array<PropertyDescriptor> {
    return [dimensionProperty(session, 0), dimensionProperty(session, 1), dimensionProperty(session, 2)];
  }

  static function dimensionProperty(session:ExtrusionFrameSessionSurface, axis:Int):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Frame", unit = "mm", recordHistory = false};
    return PropertyDescriptor("extrusion-frame-dimension-" + axis,
      ["Frame width", "Frame depth", "Post height"][axis], PropertyType.Float, () -> {
        final frame = settings(session);
        if (frame == null) throw "Frame parameters are unavailable";
        return PropertyValue.Float([frame.width, frame.depth, frame.height][axis]);
      }, (_, value) -> {
      final frame = settings(session);
      if (frame == null) throw "Frame parameters are unavailable";
      final sizes = [frame.width, frame.depth, frame.height];
      switch value {
        case PropertyValue.Float(number): sizes[axis] = number;
        default: throw "Frame dimensions require a number in mm";
      }
      resize(session, ExtrusionFrameBuilder(frame.profile, sizes[0], sizes[1], sizes[2]));
    }, options);
  }

  public static function problems(session:ExtrusionFrameSessionSurface, proposed:ExtrusionFrameBuilder):Array<String> {
    if (settings(session) == null) return ["This project is not a rectangular extrusion frame"];
    final result:Array<String> = [];
    final members:Map<String, ExtrusionMember> = [];
    for (entry in proposed.build().components()) {
      if ((entry.component is ExtrusionMember)) members.set("project:" + entry.id, entry.component);
    }
    final scene = session.extrusionSceneSurface;
    final placement = scene.extrusionPlacementRef();
    for (item in scene.sceneItems()) {
      final mate = placement.mate(item.id);
      if (mate == null || !mate.parent.startsWith("project:")) continue;
      final parent = members.get(mate.parent);
      final child = placement.model(item.id);
      if (parent == null || scene.sceneObject(mate.parent) == null) {
        result.push(item.label + ": mounting profile is missing");
        continue;
      }
      if (child == null) continue;
      final component = child.component();
      if (!(component is ExtrusionAccessory)) {
        result.push(item.label + ": unsupported attachment");
        continue;
      }
      try ExtrusionMount.placement(parent, component, mate) catch (failure:Exception)
        result.push(item.label + ": " + '$failure');
    }
    return result;
  }

  public static function resize(session:ExtrusionFrameSessionSurface, proposed:ExtrusionFrameBuilder):Bool {
    final previous = settings(session);
    if (previous == null) throw "Open a rectangular frame project to resize it";
    if (ExtrusionFrameSettings.encode(previous) == ExtrusionFrameSettings.encode(proposed)) return false;
    final failures = problems(session, proposed);
    if (failures.length > 0) throw failures.join("\n");
    final context = session.extrusionFrameResizeContext();
    final before = context.before;
    final recipeBefore = context.recipeBefore;
    final runtime = context.runtime;
    final afterPrepared = generated(proposed);
    final after = afterPrepared.scene;
    final recipeAfter = RecipeDocuments.decode(after.recipeDocument);
    if (recipeAfter == null) throw "Frame regeneration has no recipe document";
    // Keep the frame's world origin and rotation when a profile change alters the root's grid offset.
    final beforeState = before.assemblyState;
    final afterState = after.assemblyState;
    if (beforeState != null && afterState != null) {
      final root = runtime.worldPose("post-0-0");
      final oldGrid = ExtrusionProfile(previous.profile).series.grid;
      final newGrid = ExtrusionProfile(proposed.profile).series.grid;
      final shift = AssemblyFrames.transformVector(root, (newGrid - oldGrid) / 2, (newGrid - oldGrid) / 2, 0);
      after.assemblyState = {
        schemaVersion: afterState.schemaVersion,
        definition: afterState.definition,
        jointCoordinates: beforeState.jointCoordinates.copy(),
        rootPoses: [for (pose in afterState.rootPoses) pose.occurrence == "post-0-0" ? {
          occurrence: pose.occurrence,
          pose: AssemblyFrame(root.x + shift.x, root.y + shift.y, root.z + shift.z, root.qx, root.qy, root.qz,
            root.qw)
        } : pose]
      };
    }
    final recordBefore = context.saved.record;
    final authored = context.saved.authored;
    final materials = context.materials;
    final recordAfter:ProjectSceneRecord = {version: recordBefore.version,
      reference: recordBefore.reference,
      variantId: recordBefore.variantId,
      overrides: [for (edit in recordBefore.overrides) if ((switch edit.property {
        case "x" | "y" | "z" | "rotation" | "width" | "height" | "depth": false;
        default: true;
      })) edit],
        removed: recordBefore.removed,
        instances: recordBefore.instances,
        presentation: recordBefore.presentation,
        assemblyDependentJoints: recordBefore.assemblyDependentJoints};
    function apply(value:GeneratedAssemblyScene, recipe:Document, record:ProjectSceneRecord):Void {
      final definition = value.assemblyDefinition;
      if (definition == null || value.assemblyState == null) throw "Frame assembly state is missing";
      final stateRecord = value.assemblyState;
      if (stateRecord == null) throw "Frame state is missing";
      final state = AssemblyState(definition, stateRecord);
      final evaluated = MateriaProjectRunner.evaluateAssemblyState(value, state.record());
      final diagnostics:Array<String> = [];
      final data = ProjectMaterializer(MachineArtifacts()).materializeProject(evaluated.objects, record,
        authored, diagnostics,
        materials);
      if (diagnostics.length > 0) throw "Could not preserve frame edits: " + diagnostics.join("; ");
      session.applyResizedFrame({
        evaluated: evaluated,
        data: data,
        recipe: recipe,
        definition: definition,
        state: state,
        dependentJointIds: record.assemblyDependentJoints
      });
    }
    session.retainFrameRecipe(recipeBefore);
    session.retainFrameRecipe(recipeAfter);
    final prevRecipe = recipeBefore;
    final nextRecipe = recipeAfter;
    return session.edits.apply("Resize rectangular frame", () -> {
      // Redo may follow reattachment of an authored accessory, so validate again before mutation.
      final invalid = problems(session, proposed);
      if (invalid.length > 0) throw invalid.join("\n");
      try apply(after, nextRecipe, recordAfter) catch (failure:Exception) {
        try apply(before, prevRecipe, recordBefore) catch (restore:Exception)
          throw "Frame resize failed (" + '$failure' + "); restoring the previous frame also failed ("
          + '$restore' + ")";
        throw failure;
      }
    }, () -> {
      try apply(before, prevRecipe, recordBefore) catch (failure:Exception) {
        try apply(after, nextRecipe, recordAfter) catch (restore:Exception)
          throw "Frame undo failed (" + '$failure' + "); restoring the current frame also failed ("
          + '$restore' + ")";
        throw failure;
      }
    }, 4096 + afterPrepared.bytes * 2);
  }

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public static function extrusionTarget(session:ExtrusionFrameSessionSurface,
      sceneId:String):Null<ExtrusionTarget> {
    final recipe = session.recipeDocument;
    final state = session.extrusionAssemblyRuntime();
    if (recipe == null || state == null || !sceneId.startsWith("project:")) return null;
    final occurrence = sceneId.removePrefix("project:");
    for (element in recipe.allElements()) {
      final identity = element.property("machinekit.occurrence");
      if (!(element is InstanceElement) || identity == null || identity.value != occurrence) continue;
      final part = MachineKitRecipes.component(element);
      if (!(part is ExtrusionMember)) return null;
      final pose = state.worldPose(occurrence);
      final factor = session.assemblyUnitMetres() * 1000;
      return {
        member: part,
        pose: AssemblyFrame(pose.x * factor, pose.y * factor, pose.z * factor, pose.qx, pose.qy, pose.qz, pose.qw)
      };
    }
    return null;
  }

  /** Edit a generated part and rebuild its geometry within the project history. */
  public static function applyRecipeEdit(session:ExtrusionFrameSessionSurface, label:String,
      change:() -> Void):Bool {
    final recipe = session.recipeDocument;
    if (recipe == null || session.projectReference == null) throw "This project has no editable recipe document";
    final activeRecipe = recipe;
    // A failed action leaves the editor history where it was, so the recipe has to go back too.
    function refresh(revert:() -> Void):Void {
      try session.refreshRecipeSceneForEdit() catch (error:Exception) {
        revert();
        try session.refreshRecipeSceneForEdit() catch (_:Exception) {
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

  public static function forgetAndCloseRecipe(recipe:Null<Document>):Void RecipeDocuments.forgetAndClose(recipe);

  static function generated(frame:ExtrusionFrameBuilder):{scene:GeneratedAssemblyScene, bytes:Int} {
    final bytes = SceneArtifact.encode(frame.artifact());
    return {
      scene: ProjectArtifactLoader(SceneArtifactValidators.validation()).load(bytes),
      bytes: bytes.length
    };
  }
}
