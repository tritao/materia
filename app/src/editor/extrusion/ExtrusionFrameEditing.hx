package app.editor.extrusion;

import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import cadkit.parametric.DocumentCodec;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionFrameBuilder;
import machinekit.extrusion.ExtrusionFrameSettings;
import machinekit.extrusion.ExtrusionMember;
import machinekit.extrusion.ExtrusionMount;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;

/** Regenerates the existing project inside its shared history; authored attachments keep stable parent IDs. */
class ExtrusionFrameEditing {
  public static function settings(session:ProjectDocumentSession):Null<ExtrusionFrameBuilder> {
    var recipe = session.recipeDocument, definition = session.projectAssemblyDefinition;
    if (recipe == null || definition == null || definition.id != "rectangular-extrusion-frame") return null;
    return ExtrusionFrameSettings.read(recipe, true);
  }

  public static function properties(session:ProjectDocumentSession):Array<PropertyDescriptor> {
    return [dimensionProperty(session, 0), dimensionProperty(session, 1), dimensionProperty(session, 2)];
  }

  static function dimensionProperty(session:ProjectDocumentSession, axis:Int):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Frame", unit = "mm", recordHistory = false};
    return new PropertyDescriptor("extrusion-frame-dimension-" + axis,
      ["Frame width", "Frame depth", "Post height"][axis], PropertyType.Float, () -> {
        var frame = settings(session);
        if (frame == null) throw "Frame parameters are unavailable";
        return PropertyValue.Float([frame.width, frame.depth, frame.height][axis]);
      }, (_, value) -> {
      var frame = settings(session);
      if (frame == null) throw "Frame parameters are unavailable";
      var sizes = [frame.width, frame.depth, frame.height];
      switch value {
        case PropertyValue.Float(number): sizes[axis] = number;
        default: throw "Frame dimensions require a number in mm";
      }
      resize(session, new ExtrusionFrameBuilder(frame.profile, sizes[0], sizes[1], sizes[2]));
    }, options);
  }

  public static function problems(session:ProjectDocumentSession, proposed:ExtrusionFrameBuilder):Array<String> {
    if (settings(session) == null) return ["This project is not a rectangular extrusion frame"];
    var result:Array<String> = [], members:Map<String, ExtrusionMember> = [];
    for (entry in proposed.build().components()) {
      if ((entry.component is ExtrusionMember))
        members.set("project:" + entry.id, entry.component);
    }
    for (item in session.scene.items()) {
      var mate = session.scene.extrusionPlacement.mate(item.id);
      if (mate == null || !mate.parent.startsWith("project:")) continue;
      var parent = members.get(mate.parent), child = session.scene.extrusionPlacement.model(item.id);
      if (parent == null || session.scene.object(mate.parent) == null) {
        result.push(item.label + ": mounting profile is missing");
        continue;
      }
      if (child == null) continue;
      var component = child.component();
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
    var previous = settings(session);
    if (previous == null) throw "Open a rectangular frame project to resize it";
    if (ExtrusionFrameSettings.encode(previous) == ExtrusionFrameSettings.encode(proposed)) return false;
    var failures = problems(session, proposed);
    if (failures.length > 0) throw failures.join("\n");
    var reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    var saved = session.projectSaveData(session.path ?? reference + ".materia");
    var baseline = session.projectBaseline, definitionBefore = session.generatedAssemblyDefinition;
    var centers = session.assemblyLocalCentersByDefinition, recipeBefore = session.recipeDocument;
    var runtime = session.assemblyRuntime, physical = session.projectPhysical;
    if (baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    var before = new GeneratedAssemblyScene {
      objects = baseline,
      geometryBySnapshot = session.scene.generatedGeometry.copy(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = session.assemblyMetresPerUnit,
      physical,
      recipeDocument = DocumentCodec.encode(recipeBefore),
      faceDescriptorsByDefinition = session.assemblyFaceDescriptors
    };
    var afterPrepared = generated(proposed), after = afterPrepared.scene;
    var recipeAfter = ProjectDocumentSession.decodeRecipe(after.recipeDocument);
    if (recipeAfter == null) throw "Frame regeneration has no recipe document";
    // Keep the frame's world origin and rotation when a profile change alters the root's grid offset.
    var beforeState = before.assemblyState, afterState = after.assemblyState;
    if (beforeState != null && afterState != null) {
      var root = runtime.worldPose("post-0-0");
      var oldGrid = new machinekit.extrusion.ExtrusionProfile(previous.profile).series.grid;
      var newGrid = new machinekit.extrusion.ExtrusionProfile(proposed.profile).series.grid;
      var shift = AssemblyFrames.transformVector(root, (newGrid - oldGrid) / 2, (newGrid - oldGrid) / 2, 0);
      after.assemblyState = {
        schemaVersion: afterState.schemaVersion,
        definition: afterState.definition,
        jointCoordinates: beforeState.jointCoordinates.copy(),
        rootPoses: [for (pose in afterState.rootPoses) pose.occurrence == "post-0-0" ? {
          occurrence: pose.occurrence,
          pose: new AssemblyFrame(root.x + shift.x, root.y + shift.y, root.z + shift.z, root.qx, root.qy, root.qz,
            root.qw)
        } : pose]
      };
    }
    var recordBefore = saved.record, authored = saved.authored, materials = session.customMaterials;
    var recordAfter:app.project.ProjectSceneRecord = {version: recordBefore.version,
      reference: recordBefore.reference,
      variantId: recordBefore.variantId,
      overrides: [for (edit in recordBefore.overrides) if ((switch edit.property {
        case "x" | "y" | "z" | "rotation" | "width" | "height" | "depth": false;
        default: true;
      })) edit],
        removed: recordBefore.removed,
        instances: recordBefore.instances,
        presentation: recordBefore.presentation,
        assemblyDependentJoints: recordBefore.assemblyDependentJoints,
        assemblyMates: recordBefore.assemblyMates};
    function apply(value:GeneratedAssemblyScene, recipe:cadkit.parametric.Document,
        record:app.project.ProjectSceneRecord):Void {
      var definition = value.assemblyDefinition;
      if (definition == null || value.assemblyState == null) throw "Frame assembly state is missing";
      var overlaid = ProjectDocumentSession.overlayDefinition(definition, session.assemblyMates,
        value.faceDescriptorsByDefinition);
      if (overlaid.problem != null) throw "Frame changes invalidate assembly mates: " + overlaid.problem;
      var effective = overlaid.definition;
      if (effective == null) throw "Frame assembly is missing";
      var stateRecord = value.assemblyState;
      if (stateRecord == null) throw "Frame state is missing";
      var state = new cadkit.modeling.AssemblyState(effective, stateRecord);
      value.assemblyDefinition = overlaid.definition;
      var evaluated:GeneratedAssemblyScene;
      try evaluated = app.project.MateriaProjectRunner.evaluateAssemblyState(value,
        state.record()) catch (failure:Exception) {
          value.assemblyDefinition = definition;
          throw failure;
        }
      value.assemblyDefinition = definition;
      var diagnostics:Array<String> = [];
      var data = ProjectDocumentSession.materializeProject(evaluated.objects, record, authored, diagnostics, materials);
      if (diagnostics.length > 0) throw "Could not preserve frame edits: " + diagnostics.join("; ");
      var oldRecipe = session.recipeDocument;
      try {
        session.scene.refreshGenerated(data, evaluated.geometryBySnapshot);
        session.setRecipeDocument(recipe);
        session.projectBaseline = evaluated.objects;
        session.configureAssembly(session.scene, overlaid.definition);
        session.installAssemblyRuntime(overlaid.definition, state, evaluated.localCentersByDefinition,
          evaluated.metresPerUnit, record.assemblyDependentJoints, evaluated.faceDescriptorsByDefinition,
          overlaid.overlay, definition, overlaid.problem);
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
      var invalid = problems(session, proposed);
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

  static function generated(frame:ExtrusionFrameBuilder):{scene:GeneratedAssemblyScene, bytes:Int} {
    var bytes = SceneArtifact.encode(frame.artifact());
    return {scene: new ProjectArtifactLoader().load(bytes), bytes: bytes.length};
  }
}
