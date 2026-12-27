package bimkit.ui;

import app.core.editor.ProjectBrowserTypes.ProjectBrowserItem;
import app.core.editor.ProjectBrowserTypes.ProjectBrowserSection;
import app.core.editor.SceneHierarchyProvider;
import app.core.project.DocumentSessionSurface;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportSurface;
import app.core.workbench.DocumentDomain.DocumentDomainHandler;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;

/** Architecture (.hxon) document domain contributed by `BimWorkbench`: layout sync, building hierarchy, and roof handles. */
class BimDocumentDomain implements DocumentDomainHandler {
  final isViewportDragging:Null<(WorkbenchHost) -> Bool>;

  public function new(?isViewportDragging:(WorkbenchHost) -> Bool) {
    this.isViewportDragging = isViewportDragging;
  }

  public function isActive(session:DocumentSessionSurface):Bool
    return session.extensions.get(ArchitectureSession.DOC_KEY) != null;

  public function syncLayout(workspace:DockWorkspaceModel,
      session:DocumentSessionSurface,
      designMode:Bool,
      floatingHierarchy:Bool,
      hasViewport:Bool):Void {
    final active = isActive(session);
    EditorWorkspaceLayout.syncDrawingPanels(workspace, active && designMode);
    if (active && hasViewport) {
      // Reclaim left and bottom space in Architecture mode; panels stay toggleable from the top bar.
      if (floatingHierarchy) {
        for (panel in ["hierarchy", "bim", "sensors"]) {
          if (workspace.isOpen(panel))
            workspace.close(panel);
        }
      }
      for (panel in ["machine-control", "console", "telemetry"]) {
        if (workspace.isOpen(panel))
          workspace.close(panel);
      }
    }
  }

  public function hierarchyProvider(session:DocumentSessionSurface):Null<SceneHierarchyProvider> {
    return ArchitectureHierarchy(() -> session.extensions.get(ArchitectureSession.DOC_KEY)?.plan?.building,
      () -> session.extensions.get(ArchitectureSession.DOC_KEY)?.shownServices());
  }

  public function onSelectionChanged(session:DocumentSessionSurface, key:String):Void {
    session.extensions.get(ArchitectureSession.DOC_KEY)?.followSelection(key);
  }

  public function allowsGenericObjectEdits(session:DocumentSessionSurface):Bool {
    return session.extensions.get(ArchitectureSession.DOC_KEY) == null;
  }

  public function supportsSimulation():Bool return false;

  public function statusSummary(session:DocumentSessionSurface):Null<String> {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null) return null;
    final b = editing.plan.building;
    final storeys = b.storeys.length;
    final area = b.areaM2().roundTo(1);
    return storeys + (storeys == 1 ? " storey" : " storeys") + " · " + area + " m²";
  }

  public function tick(session:DocumentSessionSurface,
      viewport:Null<ViewportSurface>,
      requestFrame:() -> Void):Void {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null) return;
    if (editing.fitScene && viewport != null) {
      editing.fitScene = false;
      viewport.fitAll();
    }
    if (editing.pending) {
      editing.tick();
      requestFrame();
    }
  }

  public function onDocumentLoaded(session:DocumentSessionSurface,
      workspace:DockWorkspaceModel,
      viewport:ViewportSurface):Void {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null) return;
    editing.openCodePanel = () -> {
      EditorWorkspaceLayout.syncDrawingPanels(workspace, true);
      workspace.open("hxon-source", "floor-plan");
    };
    workspace.activate(editing.tool == "Room" ? "floor-plan" : "perspective");
    viewport.fitAll();
  }

  public function attachViewportHandles(session:DocumentSessionSurface,
      viewport:ViewportSurface,
      scene:SceneSurface):Void {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (viewport.parameters == null && editing != null) {
      viewport.parameters = ArchitectureHandles(editing, scene, viewport.frameSelected,
        viewport.frameRegion);
    }
  }

  public function showPanel(workspace:DockWorkspaceModel, session:DocumentSessionSurface, id:String):Bool {
    if (session.extensions.get(ArchitectureSession.DOC_KEY) == null) return false;
    EditorWorkspaceLayout.syncDrawingPanels(workspace, true);
    workspace.open(id, "floor-plan");
    return true;
  }

  public function projectSections(session:DocumentSessionSurface,
      openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null) return null;
    final inPlan = editing.tool != "Sheet" && editing.tool != "Quantities" && editing.tool != "Delivery"
      && editing.tool != "Section" && editing.tool != "Elevation";
    final activeLevel = editing.plan.levels[editing.floorIndex].id;

    // 1. Floor Plans
    final floorItems:Array<ProjectBrowserItem> = [];
    for (level in editing.plan.levels) {
      final levelId = level.id;
      floorItems.push({id: "floor-" + levelId,
        label: level.label + " (" + (level.elevation / 1000) + " m)",
        icon: IconName.Grid,
        active: inPlan && activeLevel == levelId,
        onSelect: () -> {
          editing.selectFloor(levelId);
          if (!inPlan) editing.setTool("Select");
          openPanel("floor-plan");
        }
      });
    }

    // 2. Views (3D, Sections, Elevations)
    final viewItems:Array<ProjectBrowserItem> = [{
      id: "view-3d",
      label: "3D Model",
      icon: IconName.Cube,
      active: false,
      onSelect: () -> openPanel("perspective")
    },
      {id: "view-section",
      label: "Sections",
      icon: IconName.Sliders,
      active: editing.tool == "Section",
      onSelect: () -> {
        editing.setTool("Section");
        openPanel("floor-plan");
      }
    },
      {id: "view-elevation",
      label: "Elevations",
      icon: IconName.Building,
      active: editing.tool == "Elevation",
      onSelect: () -> {
        editing.setTool("Elevation");
        openPanel("floor-plan");
      }
    }];

    // 3. Documentation (Sheets & Quantities)
    final docItems:Array<ProjectBrowserItem> = [];
    for (sheet in editing.plan.binding.value.sheet) {
      final sid = sheet.header.id ?? "";
      final label = (sheet.number != "" ? sheet.number + " · " : "")
        + (sheet.header.labels.length > 0 ? sheet.header.labels[0] : "Sheet");
      docItems.push({id: "sheet-" + sid,
        label: label,
        icon: IconName.NewFile,
        active: editing.tool == "Sheet" && editing.sheets.active == sid,
        onSelect: () -> {
          editing.setTool("Sheet");
          _ = editing.sheets.show(editing, sid);
          openPanel("floor-plan");
        }
      });
    }
    docItems.push({id: "quantities",
      label: "Quantities & Schedules",
      icon: IconName.Activity,
      active: editing.tool == "Quantities",
      onSelect: () -> {
        editing.setTool("Quantities");
        openPanel("floor-plan");
      }
    });
    docItems.push({id: "delivery",
      label: "Delivery & Check",
      icon: IconName.Check,
      active: editing.tool == "Delivery",
      onSelect: () -> {
        editing.setTool("Delivery");
        openPanel("floor-plan");
      }
    });

    // 4. Library (Assemblies & Opening Types)
    final libItems:Array<ProjectBrowserItem> = [{id: "lib-assemblies",
      label: "Assemblies",
      icon: IconName.Hierarchy,
      active: editing.assemblies.open,
      onSelect: () -> {
        editing.openingLibrary.open = false;
        editing.assemblies.show(editing.plan, session.sceneSurface.selectedId);
        openPanel("inspector");
      }
    },
      {id: "lib-openings",
      label: "Opening Types",
      icon: IconName.FolderOpen,
      active: editing.openingLibrary.open,
      onSelect: () -> {
        editing.assemblies.open = false;
        editing.openingLibrary.show(editing.plan, session.sceneSurface.selectedId);
        openPanel("inspector");
      }
    }];

    // 5. Source
    final sourceItems:Array<ProjectBrowserItem> = [
      {
        id: "source-hxon",
        label: session.label() + " (Code)",
        icon: IconName.Terminal,
        active: false,
        onSelect: () -> openPanel("hxon-source")
      }
    ];

    // 6. The files of a variant, the complete building first
    final sections:Array<ProjectBrowserSection> = [];
    final layers = session.variant;
    if (layers != null) {
      sections.push({id: "sec-variant", title: "VARIANT", items: [for (layer in layers.layers) {
        final own = layer == layers.active;
        {
          id: "variant-" + layer.fileName(),
          label: layer.label() + " (" + layer.fileName() + ")",
          icon: own ? IconName.Sliders : IconName.Building,
          active: own,
          badge: own ? "Edits go here" : "Read-only",
          hint: layer.path,
          blocked: own ? null : '${layer.path}. Open this file to change it',
          onSelect: () -> openPanel("hxon-source")
        };
      }]});
    }

    return sections.concat([
      {id: "sec-floors", title: "FLOOR PLANS", items: floorItems},
      {id: "sec-views", title: "VIEWS", items: viewItems},
      {id: "sec-docs", title: "SHEETS & SCHEDULES", items: docItems},
      {id: "sec-lib", title: "LIBRARY", items: libItems},
      {id: "sec-source", title: "SOURCE", items: sourceItems}
    ]);
  }

  public function canHandleEscape(session:DocumentSessionSurface):Bool {
    final building = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (building == null) return false;
    return building.displayMenuOpen || building.checksOpen
      || (building.tool != "Select" && !ArchKitPanel.isDocumentView(building.tool));
  }

  public function handleEscape(session:DocumentSessionSurface):Bool {
    final building = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (building == null) return false;
    if (building.displayMenuOpen || building.checksOpen) building.closePopovers();
    else ArchKitPanel.leaveTool(building);
    return true;
  }

  public function designModeOnly(session:DocumentSessionSurface):Bool
    return session.extensions.get(ArchitectureSession.DOC_KEY) != null;

  public function statusGridLabel(session:DocumentSessionSurface):Null<String> {
    final building = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (building == null) return null;
    return "Plan grid " + (building.camera.grid ? "On" : "Off") + " · Snap "
      + (building.camera.snap ? "On" : "Off");
  }

  public function statusWorldLabel(session:DocumentSessionSurface, variantStack:String):Null<String> {
    if (session.extensions.get(ArchitectureSession.DOC_KEY) != null)
      return variantStack == "" ? "Building" : "Building · " + variantStack;
    final openSite = session.extensions.get(SiteSession.DOC_KEY);
    if (openSite != null) return 'Site · ${openSite.document.site.buildings.length} buildings';
    return null;
  }

  public function hasOpenDocument(session:DocumentSessionSurface):Bool
    return session.extensions.get(ArchitectureSession.DOC_KEY) != null
      || session.extensions.get(SiteSession.DOC_KEY) != null;

  public function tabIcon(session:DocumentSessionSurface):Null<IconName>
    return hasOpenDocument(session) ? IconName.Building : null;

  public function genericObjectEditLockReason(session:DocumentSessionSurface):Null<String>
    return session.extensions.get(ArchitectureSession.DOC_KEY) != null
      ? "This document is a building. Extrusions can be added to scene documents." : null;

  public function canDeleteSelection(host:WorkbenchHost):Bool {
    final editing = host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
    final dragging = isViewportDragging;
    if (editing == null || host.isDocumentBlocked() || (dragging != null && dragging(host))) return false;
    final key = host.sceneSurface.treeSelectionKey();
    return key.startsWith("hxon:") || key.startsWith("arch:space:") || editing.code.localRoom != "";
  }

  public function deleteSelection(host:WorkbenchHost):Bool {
    final editing = host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null) return false;
    final before = editing.plan;
    if (editing.tool != "Select") editing.setTool("Select");
    editing.deleteSelected();
    if (editing.plan != before) return true;
    if (editing.status != "") host.reportFailure(editing.status);
    return false;
  }
}
