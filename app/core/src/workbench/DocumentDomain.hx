package app.core.workbench;

import app.core.editor.ProjectBrowserTypes.ProjectBrowserSection;
import app.core.editor.SceneHierarchyProvider;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportSurface;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import std.collections.ReadonlyArray;

/**
 * Document-lifecycle extension capability contributed by workbenches (e.g. BIM buildings,
 * blueprint assemblies, mechanical recipe assemblies) through the unified `WorkbenchRegistry`.
 * Panels, commands, and inspector views live directly on `Workbench`.
 */
interface DocumentDomainHandler {
  public function isActive(session:DocumentSessionSurface):Bool;
  public function syncLayout(_workspace:DockWorkspaceModel,
      _session:DocumentSessionSurface,
      _designMode:Bool,
      _floatingHierarchy:Bool,
      _hasViewport:Bool):Void {}
  public function hierarchyProvider(_session:DocumentSessionSurface):Null<SceneHierarchyProvider> return null;
  public function onSelectionChanged(_session:DocumentSessionSurface, _key:String):Void {}
  public function allowsGenericObjectEdits(_session:DocumentSessionSurface):Bool return true;
  public function supportsSimulation():Bool return true;
  public function statusSummary(_session:DocumentSessionSurface):Null<String> return null;
  public function tick(_session:DocumentSessionSurface,
      _viewport:Null<ViewportSurface>,
      _requestFrame:() -> Void):Void {}
  public function onDocumentLoaded(_session:DocumentSessionSurface,
      _workspace:DockWorkspaceModel,
      _viewport:ViewportSurface):Void {}
  public function attachViewportHandles(_session:DocumentSessionSurface,
      _viewport:ViewportSurface,
      _scene:SceneSurface):Void {}
  public function showPanel(_workspace:DockWorkspaceModel, _session:DocumentSessionSurface, _id:String):Bool
    return false;
  public function projectSections(_session:DocumentSessionSurface,
      _openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> return null;
  public function canHandleEscape(_session:DocumentSessionSurface):Bool return false;
  public function handleEscape(_session:DocumentSessionSurface):Bool return false;
  public function designModeOnly(_session:DocumentSessionSurface):Bool return false;
  public function statusGridLabel(_session:DocumentSessionSurface):Null<String> return null;
  public function statusWorldLabel(_session:DocumentSessionSurface, _variantStack:String):Null<String> return null;
  public function hasOpenDocument(session:DocumentSessionSurface):Bool return isActive(session);
  public function tabIcon(_session:DocumentSessionSurface):Null<IconName> return null;
  public function moreMenuCommandIds(_session:DocumentSessionSurface):Array<String> return [];
  public function integrityCollisionPairs(_session:DocumentSessionSurface):Array<SceneCollisionPair> return [];
  public function canSave(_session:DocumentSessionSurface):Bool return true;
  public function canSaveAs(_session:DocumentSessionSurface):Bool return true;
  public function genericObjectEditLockReason(session:DocumentSessionSurface):Null<String>
    return allowsGenericObjectEdits(session) ? null
      : "This project's source file defines its parts. Extrusions can be added to scene documents.";
  public function canDeleteSelection(_host:WorkbenchHost):Bool return false;
  public function deleteSelection(_host:WorkbenchHost):Bool return false;
}

/** Optional capability implemented by workbenches that own specialized document lifecycles. */
interface DocumentDomainContributor {
  public function documentDomains():ReadonlyArray<DocumentDomainHandler>;
}

/** `WorkbenchCapability` wrapper contributing `DocumentDomainHandler`s from a `DeclaredWorkbench`. */
class DocumentDomainCapability implements WorkbenchCapability implements DocumentDomainContributor {
  public function new(final domains:Array<DocumentDomainHandler>) {}

  public function documentDomains():ReadonlyArray<DocumentDomainHandler> return domains;
}

/** Queries `DocumentDomainHandler` capabilities from a `WorkbenchRegistry`. */
class WorkbenchDomains {
  public static function all(registry:WorkbenchRegistry):Array<DocumentDomainHandler> {
    final result:Array<DocumentDomainHandler> = [];
    for (w in registry.all()) {
      if (w is DocumentDomainContributor) {
        for (domain in w.documentDomains()) result.push(domain);
      }
      for (capability in w.capabilities()) {
        if (capability is DocumentDomainContributor) {
          for (domain in capability.documentDomains()) result.push(domain);
        }
      }
    }
    return result;
  }

  public static function active(registry:WorkbenchRegistry,
      session:DocumentSessionSurface):Null<DocumentDomainHandler> {
    for (domain in all(registry)) {
      if (domain.isActive(session)) return domain;
    }
    return null;
  }

  public static function hasOpenDocument(session:DocumentSessionSurface):Bool {
    for (domain in all(session.workbenches())) {
      if (domain.hasOpenDocument(session)) return true;
    }
    return false;
  }

  public static function tabIcon(session:DocumentSessionSurface):Null<IconName> {
    for (domain in all(session.workbenches())) {
      final icon = domain.tabIcon(session);
      if (icon != null) return icon;
    }
    return null;
  }

  public static function statusWorldLabel(session:DocumentSessionSurface, variantStack:String):Null<String> {
    for (domain in all(session.workbenches())) {
      final label = domain.statusWorldLabel(session, variantStack);
      if (label != null) return label;
    }
    return null;
  }
}
