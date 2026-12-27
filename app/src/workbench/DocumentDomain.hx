package app.workbench;

import app.core.editor.SceneHierarchyProvider;
import app.core.ui.SceneCollisionPair;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchRegistry;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import std.collections.ReadonlyArray;

/**
 * Document-lifecycle extension capability contributed by workbenches (e.g. BIM buildings,
 * blueprint assemblies, mechanical recipe assemblies) through the unified `WorkbenchRegistry`.
 * Panels, commands, and inspector views live directly on `Workbench`.
 */
interface DocumentDomainHandler {
  public function isActive(session:ProjectDocumentSession):Bool;
  public function syncLayout(_workspace:DockWorkspaceModel,
      _session:ProjectDocumentSession,
      _designMode:Bool,
      _floatingHierarchy:Bool,
      _hasViewport:Bool):Void {}
  public function hierarchyProvider(_session:ProjectDocumentSession):Null<SceneHierarchyProvider> return null;
  public function onSelectionChanged(_session:ProjectDocumentSession, _key:String):Void {}
  public function allowsGenericObjectEdits(_session:ProjectDocumentSession):Bool return true;
  public function supportsSimulation():Bool return true;
  public function statusSummary(_session:ProjectDocumentSession):Null<String> return null;
  public function tick(_session:ProjectDocumentSession,
      _viewport:Null<EditorPerspectiveViewport>,
      _requestFrame:() -> Void):Void {}
  public function onDocumentLoaded(_session:ProjectDocumentSession,
      _workspace:DockWorkspaceModel,
      _viewport:EditorPerspectiveViewport):Void {}
  public function attachViewportHandles(_session:ProjectDocumentSession,
      _viewport:EditorPerspectiveViewport,
      _scene:EditorScene):Void {}
  public function showPanel(_workspace:DockWorkspaceModel, _session:ProjectDocumentSession, _id:String):Bool
    return false;
  public function projectSections(_session:ProjectDocumentSession,
      _openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> return null;
  public function canHandleEscape(_session:ProjectDocumentSession):Bool return false;
  public function handleEscape(_session:ProjectDocumentSession):Bool return false;
  public function designModeOnly(_session:ProjectDocumentSession):Bool return false;
  public function statusGridLabel(_session:ProjectDocumentSession):Null<String> return null;
  public function statusWorldLabel(_session:ProjectDocumentSession, _variantStack:String):Null<String> return null;
  public function hasOpenDocument(session:ProjectDocumentSession):Bool return isActive(session);
  public function tabIcon(_session:ProjectDocumentSession):Null<IconName> return null;
  public function moreMenuCommandIds(_session:ProjectDocumentSession):Array<String> return [];
  public function integrityCollisionPairs(_session:ProjectDocumentSession):Array<SceneCollisionPair> return [];
  public function canSave(_session:ProjectDocumentSession):Bool return true;
  public function canSaveAs(_session:ProjectDocumentSession):Bool return true;
  public function genericObjectEditLockReason(session:ProjectDocumentSession):Null<String>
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
      session:ProjectDocumentSession):Null<DocumentDomainHandler> {
    for (domain in all(registry)) {
      if (domain.isActive(session)) return domain;
    }
    return null;
  }

  public static function hasOpenDocument(session:ProjectDocumentSession):Bool {
    for (domain in all(session.workbenches())) {
      if (domain.hasOpenDocument(session)) return true;
    }
    return false;
  }

  public static function tabIcon(session:ProjectDocumentSession):Null<IconName> {
    for (domain in all(session.workbenches())) {
      final icon = domain.tabIcon(session);
      if (icon != null) return icon;
    }
    return null;
  }

  public static function statusWorldLabel(session:ProjectDocumentSession, variantStack:String):Null<String> {
    for (domain in all(session.workbenches())) {
      final label = domain.statusWorldLabel(session, variantStack);
      if (label != null) return label;
    }
    return null;
  }
}
