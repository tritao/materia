package app.headless;

import app.headless.GeneratedAssemblyScene.GeneratedScene;
import app.headless.ProjectMaterializer.SavedRecipeReconciler;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.ProjectSceneRecord.ProjectFieldOverride;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.material.MaterialDef;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.scene.PreparedSceneCaches.PreparedSceneCacheContext;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.json.JsonObject;

/** `MaterializedProject` without the composition's compiled model type. */
typedef MaterializedScene = {
  final generated:GeneratedScene;
  final assemblyState:Null<AssemblyStateRecord>;
  final objects:Array<SceneObjectData>;
  final presentation:Null<AssemblyPresentation>;
  final diagnostics:Array<String>;
}

/** `OpenedProject` without the composition's compiled model type. */
typedef OpenedScene = {
  final reference:String;
  final content:MaterializedScene;
  final authoredPresentation:Null<AuthoredPresentation>;
  final dependentJoints:Null<Array<String>>;
}

/**
 * Generating, loading and materializing projects with one composition of contributors, for callers that do not name the
 * composition or its compiled model.
 */
interface ProjectLibrary {
  /** How scene artifacts are checked: the composition's validators, then `extra`. */
  public function validation(?extra:Array<SceneArtifactExtensionValidator>):SceneArtifactValidation;
  /** Loads a source project or a prebuilt artifact file. */
  public function load(path:String, validation:SceneArtifactValidation, ?control:ProjectLoadControl,
      ?variantId:String):GeneratedScene;
  /** Runs a source project's generator. */
  public function generate(path:String, validation:SceneArtifactValidation, ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot):GeneratedScene;
  public function loadArtifact(bytes:Bytes, validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes, ?control:ProjectLoadControl, ?preparedBytes:Bytes,
      persistPrepared:Bool = false):GeneratedScene;
  /** The artifact's scene when its preparation is cached, else null. */
  public function cachedArtifact(bytes:Bytes, validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes, ?control:ProjectLoadControl):Null<GeneratedScene>;
  public function programReader(artifactPath:String):(String) -> Bytes;

  public function open(absolute:String, root:JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      validation:SceneArtifactValidation, ?snapshot:ProjectManifestSnapshot,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):OpenedScene;
  public function regenerate(reference:String, encodedRecipe:Null<String>, saved:ProjectSaveData,
      authored:Null<AuthoredPresentation>, materials:Array<MaterialDef>, validation:SceneArtifactValidation,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):MaterializedScene;
  public function mergedPresentation(generated:GeneratedScene,
      authored:Null<AuthoredPresentation>):Null<AssemblyPresentation>;
  public function applyDeltas(source:SceneObjectData, id:String, edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>, materials:Array<MaterialDef>,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):SceneObjectData;
}

/** The `ProjectLibrary` of a set of contributors. */
class ContributedProjects<Model> implements ProjectLibrary {
  public function new(final contributors:ProjectContributors<Model>,
      final validators:Array<SceneArtifactExtensionValidator>, final ?recipes:SavedRecipeReconciler<Model>) {}

  public function validation(?extra:Array<SceneArtifactExtensionValidator>):SceneArtifactValidation
    return ValidateExtensions(extra == null ? validators : validators.concat(extra));

  public function load(path:String, validation:SceneArtifactValidation, ?control:ProjectLoadControl,
      ?variantId:String):GeneratedScene
    return ProjectSourceLoader(contributors).load(path, validation, null, control, variantId);

  public function generate(path:String, validation:SceneArtifactValidation, ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot):GeneratedScene
    return MateriaProjectRunner(contributors).loadProject(path, validation, null, control, variantId, snapshot);

  public function loadArtifact(bytes:Bytes, validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes, ?control:ProjectLoadControl, ?preparedBytes:Bytes,
      persistPrepared:Bool = false):GeneratedScene
    return ProjectArtifactLoader(contributors, validation, cache, programReader)
      .load(bytes, control, preparedBytes, persistPrepared);

  public function cachedArtifact(bytes:Bytes, validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes, ?control:ProjectLoadControl):Null<GeneratedScene>
    return ProjectArtifactLoader(contributors, validation, cache, programReader).tryLoadCached(bytes, control);

  public function programReader(artifactPath:String):(String) -> Bytes return contributors.programReader(artifactPath);

  public function open(absolute:String, root:JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      validation:SceneArtifactValidation, ?snapshot:ProjectManifestSnapshot,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):OpenedScene {
    final opened = ProjectMaterializer(contributors).open(absolute, root, project, materials, {
      validation: validation,
      snapshot: snapshot,
      recipes: recipes,
      objectValidators: objectValidators
    });
    final content = opened.content;
    return {
      reference: opened.reference,
      content: {
        generated: content.generated,
        assemblyState: content.assemblyState,
        objects: content.objects,
        presentation: content.presentation,
        diagnostics: content.diagnostics
      },
      authoredPresentation: opened.authoredPresentation,
      dependentJoints: opened.dependentJoints
    };
  }

  public function regenerate(reference:String, encodedRecipe:Null<String>, saved:ProjectSaveData,
      authored:Null<AuthoredPresentation>, materials:Array<MaterialDef>, validation:SceneArtifactValidation,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):MaterializedScene {
    final next = ProjectMaterializer(contributors).regenerate(reference, encodedRecipe, saved, authored, materials,
      validation, objectValidators);
    return {
      generated: next.generated,
      assemblyState: next.assemblyState,
      objects: next.objects,
      presentation: next.presentation,
      diagnostics: next.diagnostics
    };
  }

  public function mergedPresentation(generated:GeneratedScene,
      authored:Null<AuthoredPresentation>):Null<AssemblyPresentation>
    return ProjectMaterializer.presentationOf(generated, authored);

  public function applyDeltas(source:SceneObjectData, id:String, edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>, materials:Array<MaterialDef>,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):SceneObjectData
    return ProjectMaterializer(contributors).applyDeltas(source, id, edits, diagnostics, materials, objectValidators);
}
