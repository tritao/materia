package materia.sim.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.project.DocumentSessionSurface;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.project.HxonDocumentOpener;
import app.core.ui.SceneSurface;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.commands.ExtensionCatalog;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.DocumentKindContribution;
import haxeon.ui.editing.EditorDocument;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.extensions.MateriaExtensions;
import nativekit.scene.GeometryData;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.scene.SceneObjectData;
import std.document.Document;
import std.fs.Files;

/** Live scene target returned when installing a compiled blueprint assembly onto a `BlueprintOpenHost`. */
interface BlueprintSceneTarget {
  public var sceneSurface:SceneSurface {
    get;
  }
  public function hasObject(id:String):Bool;
  public function copyVisibilityOnto(records:Array<SceneObjectData>):Void;
  public function replaceGeneratedGeometry(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>):Void;
  public function setOccurrenceTransforms(transforms:Array<{
    id:String,
    x:Float,
    y:Float,
    z:Float,
    rotation:Array<Float>
  }>):Void;
}

/** Parameters passed when installing a prepared blueprint assembly scene onto a `BlueprintOpenHost`. */
typedef BlueprintSceneInstall = {
  /** From `BlueprintOpenHost.createBlueprintDocument`. Its history holds the edits of the assembly. */
  final document:EditorDocument;
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
  final absolute:Null<String>;
}

/**
 * Narrow session surface implemented by `ProjectDocumentSession` for opening blueprint assemblies
 * and extension document kinds without coupling `materia.sim.blueprint.ui` to `app`.
 */
interface BlueprintOpenHost {
  /** The document this opens into. */
  public var session:DocumentSessionSurface {
    get;
  }
  @:borrowed public function blueprintCache():CompiledBlueprintCache;
  public function openProjectPath():Null<String>;
  public function installEmptyOverlay(absolute:Null<String>):Void;
  public function setAttachedRecords(records:Array<AttachedDocumentRecord>):Void;
  public function attachOverlay(filePath:String, kind:String, ?source:String):AttachedDocumentRecord;
  /** An empty document for `installBlueprintScene`. */
  public function createBlueprintDocument():EditorDocument;
  public function installBlueprintScene(install:BlueprintSceneInstall):BlueprintSceneTarget;
  public function applyBlueprintAssembly(definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void;
  public function assemblyLocalCenters():Null<Map<String, Array<Float>>>;
}

/**
 * Blueprint assembly and `ExtensionCatalog` `DocumentKindContribution` openers owned by
 * `materia.sim.blueprint.ui`.
 */
class BlueprintDocumentOpeners {
  public static function assemblyOpener():HxonDocumentOpener return BlueprintAssemblyDocumentOpener();

  /** Build HXON opener adapters for all `DocumentKindContribution`s registered in `catalog`. */
  public static function documentKindOpeners(?catalog:ExtensionCatalog):Array<HxonDocumentOpener> {
    final active = catalog ?? MateriaExtensions.createBuiltin();
    return [for (contribution in active.documentKinds()) DocumentKindOpenerAdapter(contribution)];
  }

  /** Find a registered `DocumentKindContribution` matching `rootKind` or `path` via `ExtensionCatalog`. */
  public static function findDocumentKind(rootKind:String, ?path:String,
      ?catalog:ExtensionCatalog):Null<DocumentKindContribution> {
    final active = catalog ?? MateriaExtensions.createBuiltin();
    return active.resolveDocumentKind(null, path, rootKind);
  }

  /**
   * Validate an overlay document and build its optional typed runtime attachment capability
   * through `ExtensionCatalog.resolveDocumentKind` in one shared path used by both project
   * variants and direct overlay opens.
   */
  public static function resolveAttachment(path:String, ?kind:String, ?source:String,
      ?assembly:EvaluatedAssembly, ?catalog:ExtensionCatalog):AttachedDocumentRecord {
    final active = catalog ?? MateriaExtensions.createBuiltin();
    var text = source;
    var rootKind:Null<String> = null;
    if (kind == null) {
      if (text == null && path != "") {
        if (Files.readText(path) is Ok(content)) text = content;
      }
      if (text != null) {
        if (Document.parse(text) is Ok(doc)) {
          if (doc.roots.length == 1) rootKind = doc.roots[0].kind;
        }
      }
    }
    final contribution = active.resolveDocumentKind(kind, path, rootKind);
    if (contribution == null) {
      return AttachedDocumentRecord(path, kind ?? "", null);
    }
    final resolvedText = text ?? switch Files.readText(path) {
      case Ok(content): content;
      case Err(err): throw Exception('Could not read ${contribution.kind()} attachment "$path": ${err.describe()}');
    };
    final checkResult = assembly != null
      ? contribution.validateAttachment(path, resolvedText, assembly)
      : contribution.check(path, resolvedText);
    switch checkResult {
      case Ok(res) if (!res.valid):
        throw Exception('Invalid ${contribution.kind()} document: ${res.errors.join("; ")}');
      case Err(reason):
        throw Exception('Could not open ${contribution.kind()} document: $reason');
      case Ok(_):
    }
    final payload = switch contribution.buildAttachmentPayload(path, resolvedText, assembly) {
      case Ok(built): built;
      case Err(reason):
        throw Exception('Could not build ${contribution.kind()} attachment payload: $reason');
    };
    return AttachedDocumentRecord(path, contribution.kind(), payload);
  }
}

private class DocumentKindOpenerAdapter implements HxonDocumentOpener {
  public function new(final contribution:DocumentKindContribution) {}

  public function id():String return "document-kind:" + contribution.kind();

  public function matches(context:HxonOpenContext):Bool
    return contribution.matchesRoot(context.rootKind);

  public function open(context:HxonOpenContext):Void {
    switch contribution.check(context.absolute, context.source) {
      case Ok(res) if (!res.valid):
        throw Exception('Invalid ${contribution.kind()} document: ${res.errors.join("; ")}');
      case Err(reason):
        throw Exception('Could not open ${contribution.kind()} document: $reason');
      case Ok(_):
    }
    final host = BlueprintOpenHosts.of(context.session);
    if (host == null) {
      throw Exception("Session does not support extension overlay documents");
    }
    // When opened inside a design project, open the project's root design and attach this overlay.
    if (context.owner != null && context.absolute != null) {
      final rootLocation = context.owner.rootLocation();
      if (rootLocation != null && rootLocation != context.absolute) {
        context.owner.openRoot(host.session);
        _ = host.attachOverlay(context.absolute, contribution.kind(), context.source);
        return;
      }
    }
    final record = BlueprintDocumentOpeners.resolveAttachment(context.absolute ?? "", contribution.kind(),
      context.source, null);
    host.installEmptyOverlay(context.absolute);
    host.setAttachedRecords(context.absolute == null && record.payload == null ? [] : [record]);
  }
}

private class BlueprintAssemblyDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "blueprint-assembly";
  /** Takes the retired assembly formats too, so that opening one says why it cannot be opened. */
  public function matches(context:HxonOpenContext):Bool
    return context.rootKind == "assembly" || context.rootKind == "components";
  public function open(context:HxonOpenContext):Void {
    if (!BlueprintAssemblySession.isBlueprintAssemblyDocument(context.document)) {
      throw Exception("This is not an ADR-006 blueprint assembly. The older recipe and structural assembly formats "
        + "are retired.");
    }
    final host = BlueprintOpenHosts.of(context.session);
    if (host == null) {
      throw Exception("Session does not support blueprint assembly documents");
    }
    BlueprintAssemblyController.openBlueprintAssembly(host, context.absolute, context.source,
      context.owner?.projectPath());
  }
}

/** The blueprint opening surface of a session. */
class BlueprintOpenHosts {
  public static final KEY = ExtensionKey<BlueprintOpenHost>("blueprint.open-host", raw -> raw as? BlueprintOpenHost);

  /** The capability attached to `owner`, or `owner` itself when it implements the interface; null otherwise. */
  @:borrowed public static function of(owner:Null<DocumentSessionSurface>):Null<BlueprintOpenHost> {
    return owner == null ? null : owner.extensions.get(KEY) ?? (owner as? BlueprintOpenHost);
  }
}
