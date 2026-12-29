package app.project;

import app.core.project.DocumentSessionSurface;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.project.HxonDocumentOpener.HxonDocumentOpenerRegistry;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.project.HxonDocumentOpener.HxonProjectOwner;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectSourceLoader;
import app.persistence.DesignFiles;
import app.persistence.DesignProject;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.SceneCodec;
import app.persistence.ScenePaths;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import materia.cad.ui.HxonPartProject;
import materia.machine.ui.SceneArtifactValidators;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.ProjectSessionVariants;
import materia.sim.ui.SensorConfiguration;
import std.document.DocumentVariant;

/**
 * Document opening, variant resolution, prebuilt artifact loading, and script/scene content decoding
 * extracted from `ProjectDocumentSession`.
 */
class ProjectDocumentLoader {
  /** Reads a design with the files it builds on. Null for a complete document. */
  public static function loadVariant(absolute:String):Null<DocumentVariant> {
    return switch DesignFiles.loadVariant(absolute) {
      case Ok(found): found;
      case Err(reason): throw Exception(reason);
    };
  }

  /** Opens a design file or, for a variant, the document that its files make together. */
  public static function openLayers(session:ProjectDocumentSession, absolute:String, source:String,
      layers:Null<DocumentVariant>, ?parts:Map<String, String>, ?isPart:Bool, ?owner:DesignProject):Void {
    final importBase = layers != null && layers.layers.length > 0 ? layers.layers[0].path : absolute;
    try {
      if (isPart ?? absolute.endsWith(".part.hxon")) openPart(session, absolute, source);
      else openDesign(session, absolute, source, parts, owner, importBase);
    } catch (failure:Exception) {
      if (layers == null) throw failure;
      throw Exception(layers.explain(failure.message));
    }
    session.setVariant(layers);
    session.savedSource = layers == null ? source : null;
    _ = session.syncFileWatch();
  }

  public static function openDesign(session:ProjectDocumentSession, absolute:Null<String>, source:String,
      ?parts:Map<String, String>, ?owner:DesignProject, ?importBase:String):Void {
    final parsed = switch HxonDocumentOpenerRegistry.parseRoot(source) {
      case Ok(res): res;
      case Err(problem): throw Exception(problem);
    };
    final ownerView = owner == null ? null : DesignProjectHxonOwner(owner);
    session.plugins.openHxon(HxonOpenContext(session, absolute, source, parsed.document, parsed.rootKind, parts,
      ownerView, importBase));
  }

  public static function openPart(session:ProjectDocumentSession, absolute:Null<String>, source:String):Void {
    final owner = ProjectDocumentSession.createDocument();
    final opened = HxonPartProject.openWith(source, owner,
      (item, doc, meshes) -> EditorScene([item], doc, null, GeneratedMeshes(meshes), plugins: session.plugins,
      objectKinds: session.objectKinds).cad);
    try ProjectSessionLifecycle.replace(session, {
      scene: opened.scene.scene,
      sensors: SensorConfiguration(null, owner, true),
      file: absolute,
      ownership: null,
      document: owner,
      preserveRuntime: false
    })
    catch (failure:Exception) {
      opened.part.close();
      throw failure;
    }
  }

  /** Open the exact text checked by ProjectKit without a second, unbounded file read. */
  public static function openLinked(session:ProjectDocumentSession, selection:DesignProject.DesignSelection):Void {
    final item = selection.item;
    final absolute = selection.project.location(item.link);
    openLayers(session, absolute, item.document.source, item.variant, item.parts, item.link.kind == Part,
      selection.project);
    session.setDesignProject(selection.project);
  }

  /** Open a linked `.project.hxon` design project using an optional declarative `variant` ID. */
  public static function openDesignVariant(session:ProjectDocumentSession, file:String, ?variantId:String):Bool {
    if (!file.endsWith(".project.hxon")) return tryOpenDesign(session, file);
    final absolute = FileAccess.canonical(file);
    final opened = switch materia.project.authoring.ProjectFiles.open(absolute) {
      case Ok(files): files;
      case Err(reason): throw Exception('Could not open $absolute: $reason');
    };
    if (opened.model.content.match(Generator(_))) return false;
    final resolved = switch opened.model.resolveVariant(variantId) {
      case Ok(v): v;
      case Err(reason): throw Exception(reason);
    };
    final selection = DesignProject.inspect(file);
    if (selection == null) return false;
    final rootSelection = resolved.root.id == selection.item.link.id
      ? selection : selection.project.read(resolved.root.id);
    openLinked(session, rootSelection);
    session.setProjectVariant(resolved.variant?.id);
    ProjectSessionVariants.attachOverlayDocuments(session, session.surfaces.contributors, [
      for (att in resolved.attachments) {path: selection.project.location(att), kind: att.kindName}
    ]);
    return true;
  }

  /**
   * Switch the active declarative variant of `session`'s open `materia.project.hxon` project.
   * When the resolved root document matches the currently open document path, updates attachments
   * in place without recompiling OCCT geometry; otherwise cleanly loads the new root document.
   */
  public static function switchDesignVariant(session:ProjectDocumentSession,
      variantId:Null<String>):Result<Void, String> {
    final project = session.designProject;
    if (project == null) return Err("No declarative design project is open");
    final trimmed = variantId?.trim();
    final requested = trimmed == null || trimmed == "" ? null : trimmed;
    var selectedVariant:Null<materia.project.authoring.ProjectModel.ProjectVariant> = null;
    if (requested != null) {
      selectedVariant = project.variants.find(v -> v.id == requested);
      if (selectedVariant == null && requested != "default") {
        return Err('Unknown variant "$requested" in project "${project.name}"');
      }
    }
    final targetRootId = selectedVariant?.root ?? project.rootId;
    final targetRootLink = project.links.find(link -> link.id == targetRootId);
    if (targetRootLink == null) {
      return Err('Variant "${selectedVariant?.id ?? "default"}" references unknown root document #$targetRootId');
    }
    final attachmentSpecs:Array<{path:String, kind:String}> = [];
    if (selectedVariant != null) {
      for (docId in selectedVariant.documents) {
        final attLink = project.links.find(link -> link.id == docId);
        if (attLink == null) {
          return Err('Variant "${selectedVariant.id}" references unknown document #$docId');
        }
        attachmentSpecs.push({path: project.location(attLink), kind: attLink.kindName});
      }
    }
    final targetVariantId = selectedVariant?.id;
    final targetRootPath = project.location(targetRootLink);
    if (session.path == targetRootPath) {
      final beforeError = try {
        final cleanup = session.beforeReplace;
        if (cleanup != null) cleanup();
        null;
      } catch (failure:Exception) {
        failure.message;
      };
      if (beforeError != null) return Err(beforeError);
      if (ProjectSessionVariants.resolveAndAttachOverlays(session, session.surfaces.contributors,
        attachmentSpecs) is Err(err)) {
        return Err(err);
      }
      session.setProjectVariant(targetVariantId);
      session.bumpGeneration();
      final listener = session.onVariantChanged;
      if (listener != null) listener(targetVariantId);
      return Ok();
    }
    try {
      final rootSelection = project.read(targetRootLink.id);
      openLinked(session, rootSelection);
      session.setProjectVariant(targetVariantId);
      ProjectSessionVariants.attachOverlayDocuments(session, session.surfaces.contributors, attachmentSpecs);
      final listener = session.onVariantChanged;
      if (listener != null) listener(targetVariantId);
      return Ok();
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  public static function tryOpenDesign(session:ProjectDocumentSession, file:String):Bool {
    if (!file.endsWith(".hxon")) return tryOpenFile(session, ScenePaths.checked(file));
    if (file.endsWith(".project.hxon")) return openDesignVariant(session, file);
    open(session, file);
    return true;
  }

  /** Opens a file in a format that a workbench registered a `FileDocumentOpener` for. */
  static function tryOpenFile(session:ProjectDocumentSession, absolute:String):Bool {
    if (!session.plugins.matchesFile(absolute)) return false;
    final bytes = switch std.fs.Files.read(absolute) {
      case Ok(content): content;
      case Err(error): throw Exception('Could not read "$absolute": ${error.describe()}');
    };
    session.plugins.openFile(FileOpenContext(session, absolute, bytes));
    return true;
  }

  public static function open(session:ProjectDocumentSession, file:String):Void {
    final absolute = ScenePaths.checked(file);
    if (absolute.endsWith(".project.hxon")) {
      if (!openDesignVariant(session, absolute)) throw Exception('Could not open project "$absolute"');
      return;
    }
    if (absolute.endsWith(".hxon")) {
      final layers = loadVariant(absolute);
      openLayers(session, absolute, layers == null ? FileAccess.readText(absolute) : layers.source, layers);
      return;
    }
    if (tryOpenFile(session, absolute)) return;
    if (openArtifact(session, absolute)) return;
    openContent(session, absolute, switch std.fs.Files.readText(absolute) {
      case Ok(content): content;
      case Err(error): throw 'Could not read scene "$absolute": ${error.describe()}';
    });
  }

  /** Open a bundled example as an untitled document so Save requests a new path. */
  public static function openExample(session:ProjectDocumentSession, file:String):Void {
    if (file.endsWith(".hxon")) {
      open(session, file);
      session.setPath(null);
      session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.attachPath(null);
      // The copy is a complete document, so that it can be saved anywhere.
      session.setVariant(null);
      session.savedSource = null;
      return;
    }
    final absolute = ScenePaths.checked(file);
    if (openArtifact(session, absolute)) return;
    final text = switch std.fs.Files.readText(absolute) {
      case Ok(content): content;
      case Err(error): throw 'Could not read scene example "$absolute": ${error.describe()}';
    };
    openContent(session, absolute, text);
    session.setPath(null);
  }

  public static function openArtifact(session:ProjectDocumentSession, absolute:String):Bool {
    // A prebuilt artifact is binary, so it is read as bytes by the artifact loader, never as scene text.
    if (!ProjectSourceLoader.isPrebuilt(absolute)) return false;
    var generated:GeneratedAssemblyScene;
    try generated =
      ProjectSourceLoader.load(absolute, ValidateExtensions(SceneArtifactValidators.all())) catch (error:Exception)
      throw 'Could not read scene artifact "$absolute": ${error}';
    session.openGeneratedProject(generated, absolute);
    return true;
  }

  public static function openContent(session:ProjectDocumentSession, absolute:String, text:String,
      ?snapshot:ProjectManifestSnapshot):Void {
    final root = SceneCodec.parse(text);
    final motionsField = root.field("robotMotions");
    final loadedMotions = RobotMotionTrack.decode(motionsField == null || motionsField.match(std.json.JsonValue.Null)
      ? null : CanonicalJson.fromJson(motionsField));
    final loadedMaterials = SceneCodec.decodeCustomMaterialsRoot(root);
    final project = SceneCodec.decodeProjectRoot(root);
    if (project != null) {
      ProjectPersistence.openProjectDocument(session, absolute, root, project, loadedMaterials, snapshot);
      session.setLoadedMaterialsAndMotions(loadedMaterials, loadedMotions);
      return;
    }
    final script = SceneCodec.decodeScriptRoot(root);
    if (script != null) {
      final nextDocument = ProjectDocumentSession.createDocument();
      var ownership:Null<ScriptOwnership> = null;
      var materialized:ScriptMaterialization;
      try {
        ownership = ScriptOwnership(script.reference, script, nextDocument, session.plugins, session.objectKinds);
        materialized = ownership.materialize();
      } catch (error:Exception) {
        ownership?.dispose();
        throw error;
      }
      ProjectSessionLifecycle.replace(session, {
        scene: materialized.scene,
        sensors: materialized.sensors,
        file: absolute,
        ownership: ownership,
        document: nextDocument,
        preserveRuntime: false
      });
      session.setLoadedMaterialsAndMotions(loadedMaterials, loadedMotions);
      return;
    }
    final data = SceneCodec.decodeRoot(root);
    final nextDocument = ProjectDocumentSession.createDocument();
    final next = EditorScene(data, nextDocument, plugins: session.plugins, objectKinds: session.objectKinds);
    var nextSensors:SensorConfiguration;
    var createdSensors:Null<SensorConfiguration> = null;
    try {
      nextSensors = SensorConfiguration(SceneCodec.decodeSensorsRoot(root), nextDocument);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      next.dispose();
      createdSensors?.dispose();
      throw error;
    }
    ProjectSessionLifecycle.replace(session, {
      scene: next,
      sensors: nextSensors,
      file: absolute,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
    session.setLoadedMaterialsAndMotions(loadedMaterials, loadedMotions);
  }

  public static function openScript(session:ProjectDocumentSession, reference:String):ScriptMaterialization {
    final nextDocument = ProjectDocumentSession.createDocument();
    final ownership = ScriptOwnership(reference, null, nextDocument, session.plugins, session.objectKinds);
    var materialized:ScriptMaterialization;
    try materialized = ownership.materialize() catch (error:Exception) {
      ownership.dispose();
      throw error;
    }
    ProjectSessionLifecycle.replace(session, {
      scene: materialized.scene,
      sensors: materialized.sensors,
      file: null,
      ownership: ownership,
      document: nextDocument,
      preserveRuntime: false
    });
    return materialized;
  }

  /** Declarative variants declared by the open `materia.project.hxon` design project. */
  public static function availableVariants(project:Null<DesignProject>):Array<materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSummary> {
    if (project == null) return [];
    final out:Array<materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSummary> = [];
    for (variant in project.variants) {
      final rootId = variant.root ?? project.rootId;
      final docIds:Array<String> = [];
      final docKinds:Array<String> = [];
      final attachments:Array<materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantAttachmentSummary> = [];
      for (docId in variant.documents) {
        final link = project.links.find(candidate -> candidate.id == docId);
        docIds.push(docId);
        if (link != null) {
          docKinds.push(link.kindName);
          attachments.push({id: link.id, label: link.label, kind: link.kindName, source: link.source});
        } else {
          docKinds.push("");
        }
      }
      out.push({
        id: variant.id,
        label: variant.label,
        summary: variant.summary,
        kind: variant.kind,
        rootId: rootId,
        attachedDocumentIds: docIds,
        attachedDocumentKinds: docKinds,
        attachments: attachments
      });
    }
    return out;
  }
}

/** Opaque `HxonProjectOwner` adapter carrying a `DesignProject` across `app-core` opener dispatch. */
internal class DesignProjectHxonOwner implements HxonProjectOwner {
  public function new(public final project:DesignProject) {}

  public function projectPath():String return project.path;

  public function rootLocation():Null<String> {
    final rootLink = project.links.find(link -> link.id == project.rootId);
    return rootLink == null ? null : project.location(rootLink);
  }

  public function openRoot(session:DocumentSessionSurface):Void {
    final rootLink = project.links.find(link -> link.id == project.rootId);
    if (rootLink != null && session is ProjectDocumentSession) {
      session.openLinked(project.read(rootLink.id));
    }
  }
}
