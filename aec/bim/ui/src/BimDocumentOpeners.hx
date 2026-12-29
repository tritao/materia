package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import materia.cad.parametric.CompiledBlueprintCache;
import nativekit.scene.GeometryData;
import materia.project.scene.SceneObjectData;

/**
 * Narrow session surface implemented by `ProjectDocumentSession` for opening BIM building and
 * multi-building site `.hxon` documents without coupling `materia.bim.ui` to `app`.
 */
interface BimOpenHost extends DocumentSessionSurface {
  @:borrowed public function blueprintCache():CompiledBlueprintCache;
  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void;
}

/** HXON document openers and session installers owned by `materia.bim.ui`. */
class BimDocumentOpeners {
  public static function buildingOpener():HxonDocumentOpener return BuildingDocumentOpener();
  public static function siteOpener():HxonDocumentOpener return SiteDocumentOpener();

  /** The source of the building template `name`. */
  public static function buildingTemplate(name:String):String return switch materia.arch.Authoring.template(name) {
    case Ok(plan): plan.binding.document.source;
    case Err(reason): throw Exception('Could not make the "$name" building: $reason');
  };

  /** Open a building `.hxon` source directly on `host`. */
  public static function openBuilding(host:BimOpenHost, absolute:Null<String>, source:String,
      ?importBase:String):Void {
    final editing = ArchitectureSession(host, source, importBase ?? absolute, host.blueprintCache());
    try {
      final data = editing.geometry.prepare(editing.live, editing.live.building,
        services: editing.shownServices());
      host.installSceneRecords(data.records, data.meshes, absolute);
    } catch (error:Exception) {
      editing.dispose();
      throw error;
    }
    host.extensions.set(ArchitectureSession.DOC_KEY, editing);
  }

  /** Open a multi-building `.site.hxon` source directly on `host`. */
  public static function openSite(host:BimOpenHost, absolute:Null<String>, source:String):Void {
    final siteSession = SiteSession(source, absolute, host.blueprintCache(), host.plugins);
    try {
      final prepared = siteSession.prepareScene();
      host.installSceneRecords(prepared.records, prepared.meshes, absolute, true);
    } catch (error:Exception) {
      siteSession.dispose();
      throw error;
    }
    host.extensions.set(SiteSession.DOC_KEY, siteSession);
  }
}

private class BuildingDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "building";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Building";
  public function open(context:HxonOpenContext):Void {
    if (!(context.session is BimOpenHost)) throw Exception("Session does not support building documents");
    BimDocumentOpeners.openBuilding(context.session, context.absolute, context.source, context.importBase);
  }
}

private class SiteDocumentOpener implements HxonDocumentOpener {
  public function new() {}
  public function id():String return "site";
  public function matches(context:HxonOpenContext):Bool return context.rootKind == "Site";
  public function open(context:HxonOpenContext):Void {
    if (!(context.session is BimOpenHost)) throw Exception("Session does not support site documents");
    BimDocumentOpeners.openSite(context.session, context.absolute, context.source);
  }
}
