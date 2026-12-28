package app.project;

import cadkit.parametric.InstanceElement;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import machinekit.document.MachineKitRecipes;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionFrameBuilder;
import machinekit.extrusion.ExtrusionFrameSettings;
import machinekit.extrusion.ExtrusionMember;
import machinekit.extrusion.ExtrusionMount;
import machinekit.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;

/**
 * Generated extrusion-frame and CadKit recipe document editing within a project's shared history;
 * authored attachments keep stable parent IDs.
 */
class ExtrusionFrameEditing {
  public static function settings(session:ProjectDocumentSession):Null<ExtrusionFrameBuilder> {
    final recipe = session.recipeDocument;
    final definition = session.projectAssemblyDefinition;
    if (recipe == null || definition == null || definition.id != "rectangular-extrusion-frame") return null;
    return ExtrusionFrameSettings.read(recipe, true);
  }

  public static function properties(session:ProjectDocumentSession):Array<PropertyDescriptor> {
    return [dimensionProperty(session, 0), dimensionProperty(session, 1), dimensionProperty(session, 2)];
  }

  static function dimensionProperty(session:ProjectDocumentSession, axis:Int):PropertyDescriptor {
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

  public static function problems(session:ProjectDocumentSession, proposed:ExtrusionFrameBuilder):Array<String> {
    if (settings(session) == null) return ["This project is not a rectangular extrusion frame"];
    final result:Array<String> = [];
    final members:Map<String, ExtrusionMember> = [];
    for (entry in proposed.build().components()) {
      if ((entry.component is ExtrusionMember))
        members.set("project:" + entry.id, entry.component);
    }
    for (item in session.scene.items()) {
      final mate = session.scene.extrusionPlacement.mate(item.id);
      if (mate == null || !mate.parent.startsWith("project:")) continue;
      final parent = members.get(mate.parent);
      final child = session.scene.extrusionPlacement.model(item.id);
      if (parent == null || session.scene.object(mate.parent) == null) {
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

  public static function resize(session:ProjectDocumentSession, proposed:ExtrusionFrameBuilder):Bool {
    final previous = settings(session);
    if (previous == null) throw "Open a rectangular frame project to resize it";
    if (ExtrusionFrameSettings.encode(previous) == ExtrusionFrameSettings.encode(proposed)) return false;
    final failures = problems(session, proposed);
    if (failures.length > 0) throw failures.join("\n");
    final reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    final saved = session.projectSaveData(session.path ?? reference + ".materia");
    final baseline = session.projectBaseline;
    final definitionBefore = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    final recipeBefore = session.recipeDocument;
    final runtime = session.assemblyRuntime;
    final physical = session.projectPhysical;
    if (baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    final before = GeneratedAssemblyScene {
      objects = baseline,
      geometryBySnapshot = session.scene.generatedGeometry.copy(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = session.assemblyMetresPerUnit,
      physical,
      recipeDocument = encodeRecipe(recipeBefore),
      faceDescriptorsByDefinition = session.assemblyFaceDescriptors
    };
    final afterPrepared = generated(proposed);
    final after = afterPrepared.scene;
    final recipeAfter = decodeRecipe(after.recipeDocument);
    if (recipeAfter == null) throw "Frame regeneration has no recipe document";
    // Keep the frame's world origin and rotation when a profile change alters the root's grid offset.
    final beforeState = before.assemblyState;
    final afterState = after.assemblyState;
    if (beforeState != null && afterState != null) {
      final root = runtime.worldPose("post-0-0");
      final oldGrid = machinekit.extrusion.ExtrusionProfile(previous.profile).series.grid;
      final newGrid = machinekit.extrusion.ExtrusionProfile(proposed.profile).series.grid;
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
    final recordBefore = saved.record;
    final authored = saved.authored;
    final materials = session.customMaterials;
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
    function apply(value:GeneratedAssemblyScene, recipe:cadkit.parametric.Document,
        record:ProjectSceneRecord):Void {
      final definition = value.assemblyDefinition;
      if (definition == null || value.assemblyState == null) throw "Frame assembly state is missing";
      final stateRecord = value.assemblyState;
      if (stateRecord == null) throw "Frame state is missing";
      final state = cadkit.modeling.AssemblyState(definition, stateRecord);
      final evaluated = MateriaProjectRunner.evaluateAssemblyState(value, state.record());
      final diagnostics:Array<String> = [];
      final data = ProjectDocumentSession.materializeProject(evaluated.objects, record, authored, diagnostics,
        materials);
      if (diagnostics.length > 0) throw "Could not preserve frame edits: " + diagnostics.join("; ");
      final oldRecipe = session.recipeDocument;
      try {
        session.scene.refreshGenerated(data, evaluated.geometryBySnapshot);
        session.setRecipeDocument(recipe);
        session.projectBaseline = evaluated.objects;
        session.configureAssembly(session.scene, definition);
        session.installAssemblyRuntime(definition, state, evaluated.localCentersByDefinition,
          evaluated.metresPerUnit, {
            dependentJointIds: record.assemblyDependentJoints,
            faceDescriptors: evaluated.faceDescriptorsByDefinition
          });
        session.setProjectPhysical(evaluated.physical);
        session.scene.refreshAssemblyProperties();
      } catch (failure:Exception) {
        session.setRecipeDocument(oldRecipe);
        throw failure;
      }
    }
    if (!session.retainedFrameRecipes.contains(recipeBefore)) session.retainedFrameRecipes.push(recipeBefore);
    session.retainedFrameRecipes.push(recipeAfter);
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
  public static function extrusionTarget(session:ProjectDocumentSession, sceneId:String):Null<ExtrusionTarget> {
    final recipe = session.recipeDocument;
    final state = session.assemblyRuntime;
    if (recipe == null || state == null || !sceneId.startsWith("project:")) return null;
    final occurrence = sceneId.removePrefix("project:");
    for (element in recipe.allElements()) {
      final identity = element.property("machinekit.occurrence");
      if (!(element is InstanceElement) || identity == null || identity.value != occurrence) continue;
      final part = MachineKitRecipes.component(element);
      if (!(part is ExtrusionMember)) return null;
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

  static function generated(frame:ExtrusionFrameBuilder):{scene:GeneratedAssemblyScene, bytes:Int} {
    final bytes = SceneArtifact.encode(frame.artifact());
    return {scene: ProjectArtifactLoader().load(bytes), bytes: bytes.length};
  }
}
