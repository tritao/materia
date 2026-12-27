package app.editor.blueprint;

import simkit.blueprint.ui.BlueprintInspectorPanel;

import app.Main.ReferenceEditorApp;
import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.core.project.SceneFileDialogs;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneCollisionPair;
import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.editor.commands.AssemblyCommands;
import app.project.ProjectDocumentSession;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintScene;
import simkit.blueprint.ui.BlueprintViewportHandles;

/** Live editor domain for ADR-006 fixed-grammar `.assembly.hxon` blueprint assemblies. */
class BlueprintDomain implements EditorDomain {
  public function new() {}
  public function isActive(session:ProjectDocumentSession):Bool return session.blueprintAssembly != null;
  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      getSession:() -> ProjectDocumentSession, files:Null<SceneFileDialogs>):Void {}
  public function syncLayout(workspace:DockWorkspaceModel, session:ProjectDocumentSession,
      designMode:Bool, floatingHierarchy:Bool, hasViewport:Bool):Void {
    if (!isActive(session) || !hasViewport || !designMode) return;
    if (floatingHierarchy && workspace.isOpen("hierarchy")) workspace.close("hierarchy");
    for (panel in ["bim", "sensors", "console", "telemetry"]) {
      if (workspace.isOpen(panel)) workspace.close(panel);
    }
  }
  public function hierarchyProvider(session:ProjectDocumentSession):Null<SceneHierarchyProvider> {
    final bp = session.blueprintAssembly;
    return bp == null ? null : BlueprintHierarchy(bp);
  }
  public function onSelectionChanged(session:ProjectDocumentSession, key:String):Void {}
  public function allowsGenericObjectEdits(session:ProjectDocumentSession):Bool return !isActive(session);
  public function supportsSimulation():Bool return true;
  public function statusSummary(session:ProjectDocumentSession):Null<String> {
    final bp = session.blueprintAssembly;
    final assembly = bp?.assembly;
    if (assembly == null) return null;
    final total = assembly.resolved.length + assembly.unresolved.length;
    final unresolvedNote = assembly.unresolved.length > 0 ? ' · ${assembly.unresolved.length} unresolved' : "";
    return '${assembly.name} · $total components$unresolvedNote';
  }
  public function tick(session:ProjectDocumentSession, viewport:Null<EditorPerspectiveViewport>,
      requestFrame:() -> Void):Void {}
  public function onDocumentLoaded(session:ProjectDocumentSession, workspace:DockWorkspaceModel,
      viewport:EditorPerspectiveViewport):Void {
    if (!isActive(session)) return;
    workspace.activate("perspective");
    viewport.fitAll();
  }
  public function attachViewportHandles(session:ProjectDocumentSession, viewport:EditorPerspectiveViewport,
      scene:EditorScene):Void {
    _ = scene;
    final bp = session.blueprintAssembly;
    if (viewport.parameters == null && bp != null && !bp.closed) {
      viewport.parameters = BlueprintViewportHandles(bp, session.scene, () -> session.blueprintAssembly == bp);
    }
  }
  public function showPanel(workspace:DockWorkspaceModel, session:ProjectDocumentSession, id:String):Bool {
    if (!isActive(session) || id != "drawing") return false;
    EditorWorkspaceLayout.showPanel(workspace, "drawing");
    return true;
  }
  public function projectSections(session:ProjectDocumentSession,
      openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> return null;

  public function inspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    if (!(host is ReferenceEditorApp)) return null;
    final blueprint = host.session.blueprintAssembly;
    if (blueprint == null) return null;
    final groupKey = host.treeModel.selectionKey();
    final enabled = !host.documents.blocked() && !host.isSimulationActive();
    final targetId = host.session.selectedBlueprintTarget() ?? BlueprintScene.targetId(blueprint, groupKey);
    final onRetry = () -> {
      _ = host.session.retryBlueprintRegistry();
    };
    final onExport = (kind:BlueprintExportKind) -> AssemblyCommands.exportBlueprint(host, kind);
    if (targetId != null) {
      return BlueprintInspectorPanel.build(blueprint, targetId, context, enabled, onRetry, onExport);
    }
    return BlueprintInspectorPanel.buildAssemblyOverview(blueprint, context, enabled, onRetry, onExport);
  }

  public function moreMenuCommandIds(session:ProjectDocumentSession):Array<String> {
    if (session.blueprintAssembly == null) return [];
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

  public function integrityCollisionPairs(session:ProjectDocumentSession):Array<SceneCollisionPair> {
    final bp = session.blueprintAssembly;
    return (bp != null && bp.integrityOverlay.enabled && bp.integrityOverlay.active)
      ? bp.integrityOverlay.toCollisionPairs() : [];
  }
}

private class BlueprintHierarchy implements SceneHierarchyProvider {
  final session:BlueprintAssemblySession;
  public function new(session:BlueprintAssemblySession) this.session = session;

  public function build(objectIds:Array<String>, labelOf:(String) -> String):Null<SceneHierarchySnapshot> {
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
