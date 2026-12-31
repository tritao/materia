package app.headless;

import app.headless.GeneratedAssemblyScene.GeneratedScene;
import app.persistence.AssemblyDependencies;
import app.persistence.HiddenByMasks;
import app.persistence.ProjectDeltas;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.ProjectSceneRecord.ProjectFieldOverride;
import app.persistence.SceneCodec;
import app.persistence.ScenePaths;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import materia.presentation.AssemblyPresentation;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.presentation.PresentationEdits;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonObject;
import std.wire.JsonWire;

/** Domain recipe hook passed to `ProjectMaterializer.open` to reconcile saved recipe documents. */
typedef SavedRecipeReconciler<Model> = {
  /** Regenerates `generated` from `savedRecipe` when a domain recipe overrides it, or returns `generated`. */
  function applyFrameOverride(generated:GeneratedAssemblyScene<Model>,
      savedRecipe:String):GeneratedAssemblyScene<Model>;
  /** Reconciles `savedRecipe` onto `freshRecipe`, appending stale-edit diagnostics. */
  function reconcile(freshRecipe:String, savedRecipe:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  };
}

/** Extension validation, and optional manifest snapshot and recipe reconciler, for `ProjectMaterializer.open`. */
typedef ProjectOpenOptions<Model> = {
  /** How the artifact's extension records are checked. */
  validation:SceneArtifactValidation,
  ?snapshot:ProjectManifestSnapshot,
  ?recipes:SavedRecipeReconciler<Model>,
  /** Scene object validators used to decode authored objects and validate generated overrides. */
  ?objectValidators:ReadonlyArray<SceneObjectValidator>
}

/** A saved project with its source generated and its edits applied, ready to show, export or inspect. */
typedef MaterializedProject<Model> = {
  /** The generated project at the saved assembly state; its `objects` are the baseline the edits apply to. */
  final generated:GeneratedAssemblyScene<Model>;
  /** The assembly state `generated` was evaluated at, or null for its default. */
  final assemblyState:Null<AssemblyStateRecord>;
  /** Every scene object: the generated ones with their edits, copied instances and authored objects. */
  final objects:Array<SceneObjectData>;
  /** Generated presentation entries merged with the authored ones, or null without an assembly. */
  final presentation:Null<AssemblyPresentation>;
  /** Saved edits that no longer apply, as `kind:id`. */
  final diagnostics:Array<String>;
}

/** A scene document's project opened from disk. */
typedef OpenedProject<Model> = {
  /** Canonical path of the project's manifest or artifact. */
  final reference:String;
  final content:MaterializedProject<Model>;
  final authoredPresentation:Null<AuthoredPresentation>;
  /** Null means no saved choice (derive from the definition); an empty list is an explicit choice of none. */
  final dependentJoints:Null<Array<String>>;
}

/** Generates a saved project from its source, reconciles its recipe, and applies its authored edits. */
class ProjectMaterializer<Model> {
  public function new(private final contributors:ProjectContributors<Model>) {}
  static final VISUAL_FIELDS:ReadonlyArray<String> = [
    "visual.baseColor",
    "visual.finish",
    "visual.metallic",
    "visual.roughness"
  ];

  /** Generates and materializes the `project` that the scene document `root`, saved at `absolute`, refers to. */
  public function open(absolute:String, root:JsonObject, project:ProjectSceneRecord,
      materials:Array<MaterialDef>, options:ProjectOpenOptions<Model>):OpenedProject<Model> {
    final snapshot = options.snapshot;
    final recipes = options.recipes;
    final validation = options.validation;
    final reference = FileAccess.canonical(ScenePaths.referenced(absolute, project.reference)).toString();
    if (ProjectSourceLoader.isPrebuilt(project.reference) != ProjectSourceLoader.isPrebuilt(reference))
      throw Exception("Resolved project type differs from the scene reference");
    snapshot?.verify(reference);
    final savedRecipe = root.string("recipeDocument");
    final diagnostics:Array<String> = [];
    final projectRequirement = ProjectSourceLoader.executionRequirement(reference, project.variantId, snapshot);
    var generated = ProjectSourceLoader(contributors).load(reference, validation,
      projectRequirement.reconcilesSavedRecipe ? savedRecipe : null,
      null,
      project.variantId, snapshot);
    if (recipes != null && savedRecipe != null) {
      generated = recipes.applyFrameOverride(generated, savedRecipe);
    }
    if (projectRequirement.reconcilesSavedRecipe) {
      if (generated.recipeDiagnostics
        != null) {
        for (diagnostic in generated.recipeDiagnostics) diagnostics.push(diagnostic);
      }
    } else if (recipes != null && !ProjectSourceLoader.isPrebuilt(reference) && savedRecipe != null
      && generated.recipeDocument != null) {
      final reconciled = recipes.reconcile(generated.recipeDocument, savedRecipe, diagnostics);
      if (reconciled.changed) {
        generated = ProjectSourceLoader(contributors).load(reference, validation,
          reconciled.text,
          null,
          project.variantId, snapshot);
      } else {
        generated.recipeDocument = reconciled.text;
      }
    }
    final dependentJoints = project.assemblyDependentJoints?.copy();
    if (dependentJoints != null)
      AssemblyDependencies.validate(generated.assemblyDefinition, dependentJoints);
    final savedPresentation = project.presentation == null ? null : PresentationEdits.decode(project.presentation);
    if (savedPresentation != null
      && generated.assemblyDefinition == null) {
      throw "Authored presentation has no assembly";
    }
    final presentation = mergedPresentation(generated, savedPresentation);
    var stateRecord = generated.assemblyState;
    if (project.assemblyState != null) {
      if (generated.assemblyDefinition == null) throw "Generated project state has no kinematic assembly definition";
      stateRecord = AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition, project.assemblyState);
    }
    if (stateRecord != null
      && generated.assemblyDefinition != null) {
      generated = MateriaProjectRunner(contributors).evaluateAssemblyState(generated,
        stateRecord);
    }
    final validators = options.objectValidators ?? contributors.objectValidators();
    final objects = materializeProject(generated.objects, project, SceneCodec.decodeRoot(root, validators),
      diagnostics, materials, validators);
    return {
      reference: reference,
      content: {
        generated: generated,
        assemblyState: stateRecord,
        objects: objects,
        presentation: presentation,
        diagnostics: diagnostics
      },
      authoredPresentation: savedPresentation,
      dependentJoints: dependentJoints
    };
  }

  /** Regenerates the project at `reference` with an edited recipe and applies the edits already made in the scene. */
  public function regenerate(reference:String, encodedRecipe:Null<String>, saved:ProjectSaveData,
      authoredPresentation:Null<AuthoredPresentation>, materials:Array<MaterialDef>,
      validation:SceneArtifactValidation,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):MaterializedProject<Model> {
    var generated = MateriaProjectRunner(contributors).loadProject(reference, validation, encodedRecipe);
    var stateRecord = generated.assemblyState;
    final savedState = saved.record.assemblyState;
    if (savedState != null && generated.assemblyDefinition != null)
      stateRecord = AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition, savedState);
    if (stateRecord != null && generated.assemblyDefinition != null)
      generated = MateriaProjectRunner(contributors).evaluateAssemblyState(generated, stateRecord);
    final presentation = mergedPresentation(generated, authoredPresentation);
    final diagnostics:Array<String> = [];
    final objects = materializeProject(generated.objects, saved.record, saved.authored, diagnostics, materials,
      objectValidators);
    final dependentJoints = saved.record.assemblyDependentJoints;
    if (generated.assemblyDefinition != null && dependentJoints != null)
      AssemblyDependencies.validate(generated.assemblyDefinition, dependentJoints);
    return {
      generated: generated,
      assemblyState: stateRecord,
      objects: objects,
      presentation: presentation,
      diagnostics: diagnostics
    };
  }

  public function mergedPresentation(generated:GeneratedAssemblyScene<Model>,
      authored:Null<AuthoredPresentation>):Null<AssemblyPresentation> return presentationOf(generated, authored);

  /** The generated presentation with the authored edits merged in, or null without an assembly. */
  public static function presentationOf(generated:GeneratedScene,
      authored:Null<AuthoredPresentation>):Null<AssemblyPresentation> {
    final definition = generated.assemblyDefinition;
    return definition == null ? null : PresentationEdits.merge(definition, generated.presentation, authored);
  }

  public function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):Array<SceneObjectData> {
    final sources = Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    final removed = Map<String, Bool>();
    for (id in project.removed) {
      if (!sources.exists(id)) diagnostics.push("removed:" + id);
      else removed.set(id, true);
    }
    final overrides = Map<String, Array<ProjectFieldOverride>>();
    for (edit in project.overrides) {
      final id = edit.targetId;
      if (!sources.exists(id)) {
        diagnostics.push("override:" + id);
        continue;
      }
      var list = overrides.get(id);
      if (list == null) {
        list = [];
        overrides.set(id, list);
      }
      list.push(edit);
    }
    final data:Array<SceneObjectData> = [];
    final ids = Map<String, Bool>();
    for (item in baseline) {
      if (!removed.exists(item.id)) {
        if (ids.exists(item.id)) throw 'Duplicate project part ID: ${item.id}';
        ids.set(item.id, true);
        data.push(applyDeltas(item, item.id, overrides.get(item.id), diagnostics, materials, objectValidators));
      }
    }
    for (instance in project.instances) {
      final source = sources.get(instance.sourceId);
      if (source == null) {
        diagnostics.push("instance:" + instance.id);
        continue;
      }
      if (ids.exists(instance.id)) throw 'Duplicate project object ID: ${instance.id}';
      ids.set(instance.id, true);
      data.push(applyDeltas(source, instance.id, instance.overrides, diagnostics, materials, objectValidators));
    }
    for (item in authored) {
      if (item.type == contributors.previewKind()) throw "Project-owned previews must reference a generated part";
      if (ids.exists(item.id)) throw 'Duplicate project object ID: ${item.id}';
      ids.set(item.id, true);
      data.push(item);
    }
    if (data.length > 10000) throw "Scene documents support at most 10000 objects";
    return data;
  }

  static function expectFloat(value:Null<Any>):Float {
    if (value == null || !(value is Float) || !Math.isFinite(value)) throw "Expected finite number";
    return value;
  }

  static function expectBool(value:Null<Any>):Bool {
    if (!(value is Bool)) throw "Expected boolean";
    return value;
  }

  static function expectString(value:Null<Any>):String {
    if (!(value is String)) throw "Expected text";
    return value;
  }

  static function applyEditableOverride(candidate:SceneObjectData, property:String, raw:Null<Any>):Void {
    final appearance = candidate.appearance ?? Appearances.neutral();
    candidate.appearance = appearance;
    switch (property) {
      case "visual.baseColor":
        final color = raw as? Array;
        if (color == null || color.length != 3) throw "Expected RGB array";
        candidate.red = expectFloat(color[0]);
        candidate.green = expectFloat(color[1]);
        candidate.blue = expectFloat(color[2]);
      case "visual.finish":
        candidate.appearance = {
          finish: expectString(raw),
          metallic: appearance.metallic,
          roughness: appearance.roughness
        };
      case "visual.metallic":
        candidate.appearance = {
          finish: appearance.finish,
          metallic: expectFloat(raw),
          roughness: appearance.roughness
        };
      case "visual.roughness":
        candidate.appearance = {
          finish: appearance.finish,
          metallic: appearance.metallic,
          roughness: expectFloat(raw)
        };
      case "label":
        candidate.label = expectString(raw);
      case "x":
        candidate.x = expectFloat(raw);
      case "y":
        candidate.y = expectFloat(raw);
      case "z":
        candidate.z = expectFloat(raw);
      case "mass":
        candidate.mass = expectFloat(raw);
      case "collisionEnabled":
        candidate.collisionEnabled = expectBool(raw);
      case "dynamicBody":
        candidate.dynamicBody = expectBool(raw);
      case "visible":
        candidate.visible = expectBool(raw);
      case "materialId":
        candidate.materialId = raw == null ? null : expectString(raw);
      case "rotation":
        if (raw == null) {
          candidate.rotation = null;
        } else {
          final components = raw as? Array;
          if (components == null) throw "Expected quaternion array";
          candidate.rotation = [for (component in components) expectFloat(component)];
        }
      case "hiddenBy":
        if (raw == null) {
          candidate.hiddenBy = null;
        } else {
          final masks = raw as? Array;
          if (masks == null) throw "Expected string array";
          candidate.hiddenBy = [for (mask in masks) expectString(mask)];
        }
      default:
        throw 'Unsupported override property: $property';
    }
  }

  public function applyDeltas(source:SceneObjectData,
      id:String,
      edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):SceneObjectData {
    final validators = objectValidators ?? contributors.objectValidators();
    var value = withoutMesh(source);
    value.id = id;
    if (edits != null) {
      for (edit in edits) {
        if ((!ProjectDeltas.EDITABLE_FIELDS.contains(edit.property)
          && !VISUAL_FIELDS.contains(edit.property)) || edit.targetId != id) {
          diagnostics.push("override:" + id + ":" + edit.property);
          continue;
        }
        final previous = withoutMesh(value);
        try {
          applyEditableOverride(value, edit.property, edit.value);
          decodeProjectObject(value, materials, validators);
        } catch (_:Exception) {
          value = previous;
          diagnostics.push("override:" + id + ":" + edit.property);
        }
      }
    }
    return decodeProjectObject(value, materials, validators, source.meshSnapshot);
  }

  static function decodeProjectObject(value:SceneObjectData, materials:Array<MaterialDef>,
      validators:ReadonlyArray<SceneObjectValidator>, ?snapshot:String):SceneObjectData {
    final candidate = withoutMesh(value);
    candidate.meshSnapshot = "_";
    final result = SceneCodec.decode(Json.print(CanonicalJson.toJsonValue({
      format: SceneCodec.FORMAT,
      version: SceneCodec.VERSION,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(materials)), "the material library"),
      objects: [SceneCodec.encodeObject(candidate, materials, validators)]
    })), validators)[0];
    result.meshSnapshot = snapshot;
    return result;
  }

  static function withoutMesh(item:SceneObjectData):SceneObjectData return SceneObjectData {
    id = item.id,
    type = item.type,
    label = item.label,
    x = item.x,
    y = item.y,
    z = item.z,
    width = item.width,
    height = item.height,
    depth = item.depth,
    collisionEnabled = item.collisionEnabled,
    dynamicBody = item.dynamicBody,
    mass = item.mass,
    red = item.red,
    green = item.green,
    blue = item.blue,
    appearance = item.appearance == null ? Appearances.neutral() : {
      finish: item.appearance.finish,
      metallic: item.appearance.metallic,
      roughness: item.appearance.roughness
    },
    materialId = item.materialId,
    visible = item.visible,
    hiddenBy = HiddenByMasks.copy(item.hiddenBy),
    rotation = item.rotation?.copy(),
    cadGraph = null,
    meshSnapshot = null,
    sketchDraft = null
  };
}
