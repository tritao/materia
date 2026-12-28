package app.project;

import app.headless.DesignProject;
import machinekit.recipe.ui.ProjectRecipeController;
import app.ui.EditorScene;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.SiteSession;
import componentkit.commands.ExtensionCatalog;
import componentkit.extensions.DocumentKindContribution;
import componentkit.extensions.DocumentKindContribution.AttachedDocumentRecord;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.ui.SensorConfiguration;
import std.document.Document;
import std.fs.Files;

/** Parsed HXON design document context passed to pluggable `HxonDocumentOpener`s. */
struct HxonOpenContext {
  public final session:ProjectDocumentSession;
  public final absolute:Null<String>;
  public final source:String;
  public final document:Document;
  public final rootKind:String;
  public final parts:Null<Map<String, String>>;
  public final owner:Null<DesignProject>;
  public final importBase:Null<String>;
}

/**
 * Pluggable opener for `.hxon` design documents in `ProjectDocumentSession` (`Building`, `Site`,
 * ADR-006 blueprint assemblies, mechanical recipe assemblies, and future external document plugins).
 */
interface HxonDocumentOpener {
  public function id():String;
  public function matches(context:HxonOpenContext):Bool;
  public function open(context:HxonOpenContext):Void;
}

/** Registry dispatching `.hxon` design files to registered `HxonDocumentOpener`s in priority order. */
class HxonDocumentOpenerRegistry {
  static final defaultOpeners:Array<HxonDocumentOpener> = [
    BuildingDocumentOpener(),
    SiteDocumentOpener(),
    BlueprintAssemblyDocumentOpener(),
    MechanicalRecipeDocumentOpener()
  ];
  @:processWide("registered custom HXON document openers, configured at startup or in tests")
  static final customOpeners:Array<HxonDocumentOpener> = [];

  /** Register an additional opener checked ahead of extension and built-in openers. */
  public static function register(opener:HxonDocumentOpener):Void customOpeners.push(opener);

  /** Clear dynamically registered custom openers (primarily for tests). */
  public static function resetCustom():Void customOpeners.truncate(0);

  /** Find a registered `DocumentKindContribution` matching `rootKind` or `path` via `ExtensionCatalog`. */
  public static function findDocumentKind(rootKind:String, ?path:String,
      ?catalog:ExtensionCatalog):Null<DocumentKindContribution> {
    final active = catalog ?? ExtensionCatalog.builtin();
    return active.resolveDocumentKind(null, path, rootKind);
  }

  /**
   * Unified priority-ordered list of HXON document openers:
   * custom openers -> `ExtensionCatalog` `DocumentKindContribution` adapters -> built-in openers.
   */
  public static function openers(?catalog:ExtensionCatalog):Array<HxonDocumentOpener> {
    final active = catalog ?? ExtensionCatalog.builtin();
    final out:Array<HxonDocumentOpener> = [];
    final seen = Map<String, Bool>();
    function add(opener:HxonDocumentOpener):Void {
      final key = opener.id();
      if (seen.exists(key)) return;
      seen.set(key, true);
      out.push(opener);
    }
    for (opener in customOpeners) add(opener);
    for (contribution in active.documentKinds()) add(DocumentKindOpenerAdapter(contribution));
    for (opener in defaultOpeners) add(opener);
    return out;
  }

  /** Open `context` using the first matching opener from the unified registry. */
  public static function open(context:HxonOpenContext, ?catalog:ExtensionCatalog):Void {
    for (opener in openers(catalog)) {
      if (opener.matches(context)) {
        opener.open(context);
        return;
      }
    }
    throw Exception("Unsupported design document " + context.rootKind);
  }

  /**
   * Validate an overlay document and build its optional typed runtime attachment capability
   * through `ExtensionCatalog.resolveDocumentKind` in one shared path used by both project
   * variants and direct overlay opens.
   */
  public static function resolveAttachment(path:String, ?kind:String, ?source:String,
      ?assembly:EvaluatedAssembly, ?catalog:ExtensionCatalog):AttachedDocumentRecord {
    final active = catalog ?? ExtensionCatalog.builtin();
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

  /** Open a building `.hxon` source directly on `session`. */
  public static function openBuilding(session:ProjectDocumentSession, absolute:Null<String>, source:String,
      ?importBase:String):Void {
    final editing = ArchitectureSession(session, source, importBase ?? absolute, session.sharedBlueprintCache);
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var sensors:SensorConfiguration;
    try {
      final data = editing.geometry.prepare(editing.live, editing.live.building,
        services: editing.shownServices());
      next = EditorScene(data.records, owner, null, data.meshes);
      sensors = SensorConfiguration(null, owner);
    } catch (error:Exception) {
      next?.dispose();
      editing.dispose();
      throw error;
    }
    try session.replace(next, sensors, absolute, null, owner) catch (error:Exception) {
      editing.dispose();
      throw error;
    }
    session.setArchitecture(editing);
  }

  /** Open a multi-building `.site.hxon` source directly on `session`. */
  public static function openSite(session:ProjectDocumentSession, absolute:Null<String>, source:String):Void {
    final siteSession = SiteSession(source, absolute, session.sharedBlueprintCache);
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      final prepared = siteSession.prepareScene();
      next = EditorScene(prepared.records, owner, null, prepared.meshes, viewOnly: true);
      nextSensors = SensorConfiguration(null, owner);
      handedOff = true;
      session.replace(next, nextSensors, absolute, null, owner);
      session.setSite(siteSession);
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      siteSession.dispose();
      throw error;
    }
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
    // When opened inside a design project, open the project's root design and attach this overlay.
    if (context.owner != null && context.absolute != null) {
      final owner = context.owner;
      final rootLink = owner.links.find(link -> link.id == owner.rootId);
      if (rootLink != null && owner.location(rootLink) != context.absolute) {
        context.session.openLinked(owner.read(rootLink.id));
        _ = context.session.attachOverlayDocument(context.absolute, contribution.kind(), context.source);
        return;
      }
    }
    final record = HxonDocumentOpenerRegistry.resolveAttachment(context.absolute ?? "", contribution.kind(),
      context.source, null);
    final doc = ProjectDocumentSession.createDocument();
    context.session.replace(EditorScene([], doc), SensorConfiguration(null, doc), context.absolute, null, doc);
    context.session.setAttachedContributors(context.absolute == null && record.payload == null ? [] : [record]);
  }
}

private class BuildingDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "building";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Building";
  public function open(context:HxonOpenContext):Void
    HxonDocumentOpenerRegistry.openBuilding(context.session, context.absolute, context.source, context.importBase);
}

private class SiteDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "site";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Site";
  public function open(context:HxonOpenContext):Void
    HxonDocumentOpenerRegistry.openSite(context.session, context.absolute, context.source);
}

private class BlueprintAssemblyDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "blueprint-assembly";
  public function matches(context:HxonOpenContext):Bool
    return BlueprintAssemblySession.isBlueprintAssemblyDocument(context.document);
  public function open(context:HxonOpenContext):Void
    context.session.openBlueprintAssembly(context.absolute, context.source, context.owner);
}

private class MechanicalRecipeDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "mechanical-recipe";
  public function matches(context:HxonOpenContext):Bool
    return context.rootKind == "assembly" || context.rootKind == "components";
  public function open(context:HxonOpenContext):Void
    ProjectRecipeController.openMechanical(context.session, context.absolute, context.document, context.parts,
      owner: ProjectDocumentSession.adaptRecipeDesign(context.owner));
}
