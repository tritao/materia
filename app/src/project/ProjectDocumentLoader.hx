package app.project;

import app.project.HxonDocumentOpener.HxonDocumentOpenerRegistry;
import app.project.HxonDocumentOpener.HxonOpenContext;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.recipe.GeneratedAssemblyScene;
import app.ui.EditorScene;
import cadkit.ui.HxonPartProject;
import componentkit.extensions.DocumentKindContribution.AttachedDocumentRecord;
import machinekit.ui.SensorConfiguration;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import processkit.session.RobotMotionTrack;
import std.document.DocumentVariant;

/**
 * Document opening, variant resolution, prebuilt artifact loading, and script/scene content decoding
 * extracted from `ProjectDocumentSession`.
 */
class ProjectDocumentLoader {
  /** Reads a design with the files it builds on. Null for a complete document. */
  public static function loadVariantSafe(absolute:String):Result<Null<DocumentVariant>, String> {
    return DocumentVariant.load(absolute, path -> std.fs.Files.readText(path).mapErr(error -> {
      final reason = 'Could not read $path: ${error.describe()}';
      if (path == absolute) return reason;
      #if wasm
      // The page has no access to the files beside a picked one.
      return reason + ". Drop " + std.fs.Path.of(path).name() + " together with this variant, or open their folder";
      #else
      return reason;
      #end
    }));
  }

  /** Reads a design with the files it builds on. Null for a complete document. */
  public static function loadVariant(absolute:String):Null<DocumentVariant> {
    return switch loadVariantSafe(absolute) {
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
    final parsed = switch std.document.Document.parse(source) {
      case Ok(document): document;
      case Err(problem): throw Exception('Could not read the design: ${problem.describe(source)}');
    };
    if (parsed.roots.length != 1) throw Exception("Expected one HXON document root");
    final root = parsed.roots[0];
    HxonDocumentOpenerRegistry.open(HxonOpenContext(session, absolute, source, parsed, root.kind, parts, owner,
      importBase));
  }

  public static function openPart(session:ProjectDocumentSession, absolute:Null<String>, source:String):Void {
    final owner = ProjectDocumentSession.createDocument();
    final opened = HxonPartProject.openWith(source, owner,
      (item, doc, meshes) -> EditorScene([item], doc, null, meshes));
    try session.replace(opened.scene, SensorConfiguration(null, owner, true), absolute, null, owner)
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
    final openedMechanical = session.mechanical;
    if (openedMechanical != null) openedMechanical.variantFiles = DesignProject.variantFiles(item);
    session.setDesignProject(selection.project);
  }

  /** Open a linked `.project.hxon` design project using an optional declarative `variant` ID. */
  public static function openDesignVariant(session:ProjectDocumentSession, file:String, ?variantId:String):Bool {
    if (!file.endsWith(".project.hxon")) return tryOpenDesign(session, file);
    final absolute = FileAccess.canonical(file);
    final opened = switch projectkit.authoring.ProjectFiles.open(absolute) {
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
    session.attachOverlayDocuments([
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
    var selectedVariant:Null<projectkit.authoring.ProjectModel.ProjectVariant> = null;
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
      final assembly = session.blueprintAssembly?.assembly;
      final resolved:Array<AttachedDocumentRecord> = [];
      try {
        for (spec in attachmentSpecs) {
          resolved.push(HxonDocumentOpenerRegistry.resolveAttachment(spec.path, spec.kind, null, assembly));
        }
      } catch (failure:Exception) {
        return Err(failure.message);
      }
      try {
        final cleanup = session.beforeReplace;
        if (cleanup != null) cleanup();
      } catch (failure:Exception) {
        return Err(failure.message);
      }
      session.setProjectVariant(targetVariantId);
      session.setAttachedContributors(resolved);
      session.bumpGeneration();
      final listener = session.onVariantChanged;
      if (listener != null) listener(targetVariantId);
      return Ok();
    }
    try {
      final rootSelection = project.read(targetRootLink.id);
      openLinked(session, rootSelection);
      session.setProjectVariant(targetVariantId);
      session.attachOverlayDocuments(attachmentSpecs);
      final listener = session.onVariantChanged;
      if (listener != null) listener(targetVariantId);
      return Ok();
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  public static function tryOpenDesign(session:ProjectDocumentSession, file:String):Bool {
    if (!file.endsWith(".hxon")) return false;
    if (file.endsWith(".project.hxon")) return openDesignVariant(session, file);
    open(session, file);
    return true;
  }

  public static function open(session:ProjectDocumentSession, file:String):Void {
    final absolute = checkedPath(file);
    if (absolute.endsWith(".project.hxon")) {
      if (!openDesignVariant(session, absolute)) throw Exception('Could not open project "$absolute"');
      return;
    }
    if (absolute.endsWith(".hxon")) {
      final layers = loadVariant(absolute);
      openLayers(session, absolute, layers == null ? FileAccess.readText(absolute) : layers.source, layers);
      return;
    }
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
      session.blueprintAssembly?.attachPath(null);
      // The copy is a complete document, so that it can be saved anywhere.
      session.setVariant(null);
      session.savedSource = null;
      return;
    }
    final absolute = checkedPath(file);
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
      ProjectSourceLoader.load(absolute) catch (error:Exception)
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
        ownership = ScriptOwnership(script.reference, script, nextDocument);
        materialized = ownership.materialize();
      } catch (error:Exception) {
        ownership?.dispose();
        throw error;
      }
      session.replace(materialized.scene, materialized.sensors, absolute, ownership, nextDocument);
      session.setLoadedMaterialsAndMotions(loadedMaterials, loadedMotions);
      return;
    }
    final data = SceneCodec.decodeRoot(root);
    final nextDocument = ProjectDocumentSession.createDocument();
    final next = EditorScene(data, nextDocument);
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
    session.replace(next, nextSensors, absolute, null, nextDocument);
    session.setLoadedMaterialsAndMotions(loadedMaterials, loadedMotions);
  }

  public static function openScript(session:ProjectDocumentSession, reference:String):ScriptMaterialization {
    final nextDocument = ProjectDocumentSession.createDocument();
    final ownership = ScriptOwnership(reference, null, nextDocument);
    var materialized:ScriptMaterialization;
    try materialized = ownership.materialize() catch (error:Exception) {
      ownership.dispose();
      throw error;
    }
    session.replace(materialized.scene, materialized.sensors, null, ownership, nextDocument);
    return materialized;
  }

  public static function projectFile(absolute:String, reference:String):String {
    if (std.fs.Path.of(reference).isAbsolute()) return reference;
    final parent = std.fs.Path.of(absolute).parent();
    return parent == null ? reference : parent.join(reference).toString();
  }

  public static function checkedPath(value:String):String {
    if (value.trim() == "" || SceneCodec.containsNul(value)) throw "Choose a valid scene filename";
    // fullPath/realpath requires an existing destination; Save As does not.
    return std.fs.Path.of(value).isAbsolute() ? value : std.fs.Files.workingDirectory().toString() + "/" + value;
  }
}
