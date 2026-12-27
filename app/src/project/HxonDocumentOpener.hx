package app.project;

import app.blueprint.BlueprintAssemblySession;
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
}

private class BuildingDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "building";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Building";
  public function open(context:HxonOpenContext):Void
    context.session.openBuilding(context.absolute, context.source, context.importBase);
}

private class SiteDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "site";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Site";
  public function open(context:HxonOpenContext):Void
    context.session.openSite(context.absolute, context.source);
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
    context.session.openMechanical(context.absolute, context.document, context.parts, owner: context.owner);
}
