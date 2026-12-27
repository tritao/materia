package app.project;

import app.bim.ArchitectureSession;
import app.bim.SiteSession;
import app.blueprint.BlueprintAssemblySession;
import app.blueprint.ProjectRecipeController;
import app.simulation.SensorConfiguration;
import app.ui.EditorScene;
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
    new BuildingDocumentOpener(),
    new SiteDocumentOpener(),
    new BlueprintAssemblyDocumentOpener(),
    new MechanicalRecipeDocumentOpener()
  ];
  @:processWide("registered custom HXON document openers, configured at startup or in tests")
  static final customOpeners:Array<HxonDocumentOpener> = [];

  /** Register an additional opener checked ahead of the built-in openers. */
  public static function register(opener:HxonDocumentOpener):Void customOpeners.push(opener);

  /** Clear dynamically registered custom openers (primarily for tests). */
  public static function resetCustom():Void customOpeners.truncate(0);

  /** Open `context` using the first matching opener, throwing if none recognize the root kind. */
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
    throw new Exception("Unsupported design document " + context.rootKind);
  }

  /** Open a building `.hxon` source directly on `session`. */
  public static function openBuilding(session:ProjectDocumentSession, absolute:Null<String>, source:String,
      ?importBase:String):Void {
    final editing = new ArchitectureSession(session, source, importBase ?? absolute, session.sharedBlueprintCache);
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var sensors:SensorConfiguration;
    try {
      final data = editing.geometry.prepare(editing.live, editing.live.building,
        services: editing.shownServices());
      next = new EditorScene(data.records, owner, null, data.meshes);
      sensors = new SensorConfiguration(null, owner);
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
    final siteSession = new SiteSession(source, absolute, session.sharedBlueprintCache);
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      final prepared = siteSession.prepareScene();
      next = new EditorScene(prepared.records, owner, null, prepared.meshes, viewOnly: true);
      nextSensors = new SensorConfiguration(null, owner);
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
