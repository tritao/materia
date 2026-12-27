package app.project;

import app.blueprint.BlueprintAssemblySession;
import app.blueprint.ProjectRecipeController;
import app.simulation.SensorConfiguration;
import app.ui.EditorScene;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.SiteSession;
import componentkit.commands.DocumentKindContribution;
import componentkit.commands.ExtensionCatalog;
import std.document.Document;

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

  /** Register an additional opener checked ahead of the built-in openers. */
  public static function register(opener:HxonDocumentOpener):Void customOpeners.push(opener);

  /** Clear dynamically registered custom openers (primarily for tests). */
  public static function resetCustom():Void customOpeners.truncate(0);

  /** Find a registered `DocumentKindContribution` matching `rootKind` or `path` via `ExtensionCatalog`. */
  public static function findDocumentKind(rootKind:String, ?path:String,
      ?catalog:ExtensionCatalog):Null<DocumentKindContribution> {
    final active = catalog ?? ExtensionCatalog.builtin();
    final byRoot = active.findDocumentKindForRoot(rootKind);
    if (byRoot != null) return byRoot;
    return path == null ? null : active.findDocumentKind(path);
  }

  /** Open `context` using the first matching opener, or a registered `DocumentKindContribution` on `ExtensionCatalog`. */
  public static function open(context:HxonOpenContext):Void {
    for (opener in customOpeners) {
      if (opener.matches(context)) {
        opener.open(context);
        return;
      }
    }
    for (opener in defaultOpeners) {
      if (opener.matches(context)) {
        opener.open(context);
        return;
      }
    }
    final contribution = findDocumentKind(context.rootKind, context.absolute);
    if (contribution != null) {
      openRegisteredDocumentKind(context, contribution);
      return;
    }
    throw Exception("Unsupported design document " + context.rootKind);
  }

  static function openRegisteredDocumentKind(context:HxonOpenContext, contribution:DocumentKindContribution):Void {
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
        context.session.setAttachedDocuments([context.absolute]);
        return;
      }
    }
    final doc = ProjectDocumentSession.createDocument();
    context.session.replace(EditorScene([], doc), SensorConfiguration(null, doc), context.absolute, null, doc);
    context.session.setAttachedDocuments(context.absolute == null ? [] : [context.absolute]);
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
    session.architecture = editing;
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
      session.site = siteSession;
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
      owner: context.owner);
}
