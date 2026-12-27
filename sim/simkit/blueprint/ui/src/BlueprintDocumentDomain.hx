package simkit.blueprint.ui;

import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.core.project.DocumentSessionSurface;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportSurface;
import app.core.workbench.DocumentDomain.DocumentDomainHandler;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;

/** Optional host-specific hooks supplied when rendering the blueprint inspector panel. */
typedef BlueprintInspectorOptions = {
  ?selectedTarget:(WorkbenchHost) -> Null<String>,
  ?retryRegistry:(WorkbenchHost) -> Void,
  ?onExport:(WorkbenchHost, BlueprintExportKind) -> Void
}

/** Live document domain for ADR-006 fixed-grammar `.assembly.hxon` blueprint assemblies, contributed by `AssemblyWorkbench`. */
class BlueprintDocumentDomain implements DocumentDomainHandler {
  public function new() {}

  public function isActive(session:DocumentSessionSurface):Bool
    return session.extensions.get(BlueprintAssemblySession.DOC_KEY) != null;

  public function syncLayout(workspace:DockWorkspaceModel, session:DocumentSessionSurface,
      designMode:Bool, floatingHierarchy:Bool, hasViewport:Bool):Void {
    if (!isActive(session) || !hasViewport || !designMode) return;
    if (floatingHierarchy && workspace.isOpen("hierarchy")) workspace.close("hierarchy");
    for (panel in ["bim", "sensors", "console", "telemetry"]) {
      if (workspace.isOpen(panel)) workspace.close(panel);
    }
  }

  public function hierarchyProvider(session:DocumentSessionSurface):Null<SceneHierarchyProvider> {
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    return bp == null ? null : BlueprintHierarchy(bp);
  }

  public function allowsGenericObjectEdits(session:DocumentSessionSurface):Bool return !isActive(session);

  public function supportsSimulation():Bool return true;

  public function statusSummary(session:DocumentSessionSurface):Null<String> {
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    final assembly = bp?.assembly;
    if (assembly == null) return null;
    final total = assembly.resolved.length + assembly.unresolved.length;
    final unresolvedNote = assembly.unresolved.length > 0 ? ' · ${assembly.unresolved.length} unresolved' : "";
    return '${assembly.name} · $total components$unresolvedNote';
  }

  public function onDocumentLoaded(session:DocumentSessionSurface, workspace:DockWorkspaceModel,
      viewport:ViewportSurface):Void {
    if (!isActive(session)) return;
    workspace.activate("perspective");
    viewport.fitAll();
  }

  public function attachViewportHandles(session:DocumentSessionSurface, viewport:ViewportSurface,
      scene:SceneSurface):Void {
    _ = scene;
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (viewport.parameters == null && bp != null && !bp.closed) {
      viewport.parameters = BlueprintViewportHandles(bp, session.sceneSurface,
        () -> session.extensions.get(BlueprintAssemblySession.DOC_KEY) == bp);
    }
  }

  public function showPanel(workspace:DockWorkspaceModel, session:DocumentSessionSurface, id:String):Bool {
    if (!isActive(session) || (id != "drawing" && id != "project-variants")) return false;
    EditorWorkspaceLayout.showPanel(workspace, id);
    return true;
  }

  public static function inspectorView(host:WorkbenchHost, context:BuildContext,
      ?options:BlueprintInspectorOptions):Null<View> {
    final blueprint = host.documentSession.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (blueprint == null) return null;
    final groupKey = host.selectedTreeKey() ?? "";
    final enabled = !host.isDocumentBlocked() && !host.isSimulationActive();
    final selectedTarget = options?.selectedTarget;
    final hostTarget = selectedTarget == null ? null : selectedTarget(host);
    final targetId = hostTarget ?? BlueprintScene.targetId(blueprint, groupKey);
    final retryRegistry = options?.retryRegistry;
    final onRetry = retryRegistry == null ? null : () -> retryRegistry(host);
    final exportHandler = options?.onExport;
    final onExport = exportHandler == null ? null : (kind:BlueprintExportKind) -> exportHandler(host, kind);
    if (targetId != null) {
      return BlueprintInspectorPanel.build(blueprint, targetId, context, enabled, onRetry, onExport);
    }
    return BlueprintInspectorPanel.buildAssemblyOverview(blueprint, context, enabled, onRetry, onExport);
  }

  public function moreMenuCommandIds(session:DocumentSessionSurface):Array<String> {
    if (session.extensions.get(BlueprintAssemblySession.DOC_KEY) == null) return [];
    return [
      "assembly.export-stl",
      "assembly.export-bom-json",
      "assembly.export-bom-csv",
      "assembly.export-mjcf",
      "assembly.export-drawing-pdf",
      "assembly.export-drawing-svg",
      "assembly.export-drawing-dxf",
      "assembly.export-bundle"
    ];
  }

  public function integrityCollisionPairs(session:DocumentSessionSurface):Array<SceneCollisionPair> {
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    return (bp != null && bp.integrityOverlay.enabled && bp.integrityOverlay.active)
      ? bp.integrityOverlay.toCollisionPairs() : [];
  }
}

private class BlueprintHierarchy implements SceneHierarchyProvider {
  final session:BlueprintAssemblySession;
  public function new(session:BlueprintAssemblySession) this.session = session;

  public function build(objectIds:Array<String>, _labelOf:(String) -> String):Null<SceneHierarchySnapshot> {
    final assembly = session.assembly;
    if (assembly == null) return null;
    final rootKey = "blueprint-assembly";
    final groups = Map<String, SceneHierarchyGroup>();
    final children = Map<String, Array<String>>();
    final parents = Map<String, String>();
    final available = [for (id in objectIds) id => true];
    function addGroup(key:String, label:String, path:String, kind:String):Array<String> {
      groups.set(key, {
        label: label,
        path: path,
        kind: kind,
        icon: IconName.Hierarchy,
        defaultExpanded: true,
        unitLabel: "components"
      });
      final members:Array<String> = [];
      children.set(key, members);
      return members;
    }

    final rootMembers = addGroup(rootKey, assembly.name, assembly.name, "Blueprint assembly");
    for (occ in assembly.resolved) {
      final sceneId = BlueprintScene.objectId(occ.id);
      if (available.exists(sceneId)) {
        rootMembers.push(sceneId);
        parents.set(sceneId, rootKey);
      }
    }
    for (missing in assembly.unresolved) {
      final key = BlueprintScene.unresolvedKey(missing.id);
      _ = addGroup(key, missing.label + " (unresolved)", assembly.name + " / " + missing.label, "Unresolved");
      rootMembers.push(key);
      parents.set(key, rootKey);
    }
    if (assembly.variants.length > 0) {
      final variantsRoot = "blueprint-variants";
      final variantMembers = addGroup(variantsRoot, "Variants", assembly.name + " / Variants", "Variants");
      rootMembers.push(variantsRoot);
      parents.set(variantsRoot, rootKey);
      for (variant in assembly.variants) {
        final key = BlueprintScene.variantKey(variant.id);
        _ = addGroup(key, variant.label, assembly.name + " / Variants / " + variant.label, "Variant");
        variantMembers.push(key);
        parents.set(key, variantsRoot);
      }
    }
    return {groups: groups, children: children, parents: parents, shortLabels: [], rootOrder: [rootKey]};
  }
}
