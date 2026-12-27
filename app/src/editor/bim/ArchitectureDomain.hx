package app.editor.bim;

import app.Main.ReferenceEditorApp;
import app.core.editor.SceneHierarchyProvider;
import app.core.project.SceneFileDialogs;
import app.core.ui.EditorWorkspaceLayout;
import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserItem;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import bimkit.ui.AecDeliveryPanel;
import bimkit.ui.ArchKitPanel;
import bimkit.ui.ArchitectureHandles;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.SheetInspector;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;

/** Architecture (.hxon) editor domain: 2D Floor Plan, Code panel, semantic building hierarchy, and roof handles. */
class ArchitectureDomain implements EditorDomain {
  public function new() {}

  public function isActive(session:ProjectDocumentSession):Bool return session.architecture != null;

  public function registerPanels(workspace:DockWorkspaceModel,
      contents:Array<DockPanelContent>,
      getSession:() -> ProjectDocumentSession,
      files:Null<SceneFileDialogs>):Void {
    workspace.register(DockPanelDescriptor("floor-plan", "2D Plan", true, true, IconName.Grid));
    workspace.register(DockPanelDescriptor("hxon-source", "Code", true, true, IconName.Terminal));
    contents.push(DockPanelContent.observing("floor-plan",
      context -> ArchKitPanel.plan(getSession(), files, context.theme.tokens)));
    contents.push(DockPanelContent.observing("hxon-source", _ -> ArchKitPanel.build(getSession(), true)));
  }

  public function syncLayout(workspace:DockWorkspaceModel,
      session:ProjectDocumentSession,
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

  public function hierarchyProvider(session:ProjectDocumentSession):Null<SceneHierarchyProvider> {
    return ArchitectureHierarchy(() -> session.architecture?.plan?.building,
      () -> session.architecture?.shownServices());
  }

  public function onSelectionChanged(session:ProjectDocumentSession, key:String):Void {
    session.architecture?.followSelection(key);
  }

  public function allowsGenericObjectEdits(session:ProjectDocumentSession):Bool {
    return session.architecture == null;
  }

  public function supportsSimulation():Bool return false;

  public function statusSummary(session:ProjectDocumentSession):Null<String> {
    final candidate = session.architecture;
    if (candidate == null) return null;
    final editing:ArchitectureSession = candidate;
    final b = editing.plan.building;
    final storeys = b.storeys.length;
    final area = b.areaM2().roundTo(1);
    return storeys + (storeys == 1 ? " storey" : " storeys") + " · " + area + " m²";
  }

  public function tick(session:ProjectDocumentSession,
      viewport:Null<EditorPerspectiveViewport>,
      requestFrame:() -> Void):Void {
    final editing = session.architecture;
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

  public function onDocumentLoaded(session:ProjectDocumentSession,
      workspace:DockWorkspaceModel,
      viewport:EditorPerspectiveViewport):Void {
    final editing = session.architecture;
    if (editing == null) return;
    editing.openCodePanel = () -> {
      EditorWorkspaceLayout.syncDrawingPanels(workspace, true);
      workspace.open("hxon-source", "floor-plan");
    };
    workspace.activate(editing.tool == "Room" ? "floor-plan" : "perspective");
    viewport.fitAll();
  }

  public function attachViewportHandles(session:ProjectDocumentSession,
      viewport:EditorPerspectiveViewport,
      scene:EditorScene):Void {
    if (viewport.parameters == null && session.architecture != null) {
      viewport.parameters = ArchitectureHandles(session.architecture, scene, viewport.frameSelected,
        viewport.frameRegion);
    }
  }

  public function showPanel(workspace:DockWorkspaceModel, session:ProjectDocumentSession, id:String):Bool {
    if (session.architecture == null) return false;
    EditorWorkspaceLayout.syncDrawingPanels(workspace, true);
    workspace.open(id, "floor-plan");
    return true;
  }

  public function projectSections(session:ProjectDocumentSession,
      openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> {
    final candidate = session.architecture;
    if (candidate == null) return null;
    final editing:ArchitectureSession = candidate;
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
        editing.assemblies.show(editing.plan, session.scene.selectedId);
        openPanel("inspector");
      }
    },
      {id: "lib-openings",
      label: "Opening Types",
      icon: IconName.FolderOpen,
      active: editing.openingLibrary.open,
      onSelect: () -> {
        editing.assemblies.open = false;
        editing.openingLibrary.show(editing.plan, session.scene.selectedId);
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

  public function inspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    if (!(host is ReferenceEditorApp)) return null;
    final architecture = host.session.architecture;
    if (architecture != null && architecture.tool == "Sheet") return SheetInspector.build(architecture, host.files);
    if (architecture != null) {
      return ArchKitPanel.build(host.session, false, () -> host.showDrawingPanel("hxon-source"),
        host.files, context.theme.tokens);
    }
    final openSite = host.session.site;
    if (openSite != null) {
      return AecDeliveryPanel.build(openSite.delivery, null, context.theme.tokens, host.session.path);
    }
    return null;
  }

  public function canHandleEscape(session:ProjectDocumentSession):Bool {
    final building = session.architecture;
    if (building == null) return false;
    return building.displayMenuOpen || building.checksOpen
      || (building.tool != "Select" && !ArchKitPanel.isDocumentView(building.tool));
  }

  public function handleEscape(session:ProjectDocumentSession):Bool {
    final building = session.architecture;
    if (building == null) return false;
    if (building.displayMenuOpen || building.checksOpen) building.closePopovers();
    else ArchKitPanel.leaveTool(building);
    return true;
  }

  public function designModeOnly(session:ProjectDocumentSession):Bool return session.architecture != null;

  public function statusGridLabel(session:ProjectDocumentSession):Null<String> {
    final building = session.architecture;
    if (building == null) return null;
    return "Plan grid " + (building.camera.grid ? "On" : "Off") + " · Snap "
      + (building.camera.snap ? "On" : "Off");
  }

  public function statusWorldLabel(session:ProjectDocumentSession, variantStack:String):Null<String> {
    if (session.architecture != null) return variantStack == "" ? "Building" : "Building · " + variantStack;
    final openSite = session.site;
    if (openSite != null) return 'Site · ${openSite.document.site.buildings.length} buildings';
    return null;
  }

  public function hasOpenDocument(session:ProjectDocumentSession):Bool
    return session.architecture != null || session.site != null;

  public function tabIcon(session:ProjectDocumentSession):Null<IconName>
    return hasOpenDocument(session) ? IconName.Building : null;

  public function genericObjectEditLockReason(session:ProjectDocumentSession):Null<String>
    return session.architecture != null
      ? "This document is a building. Extrusions can be added to scene documents." : null;

  public function canDeleteSelection(host:WorkbenchHost):Bool {
    if (!(host is EditorWorkbenchHost)) return false;
    final editing = host.session.architecture;
    final viewport = host.perspectiveViewport;
    if (editing == null || host.documents.blocked() || (viewport != null && viewport.dragging())) return false;
    final key = host.scene.treeSelectionKey();
    return key.startsWith("hxon:") || key.startsWith("arch:space:") || editing.code.localRoom != "";
  }

  public function deleteSelection(host:WorkbenchHost):Bool {
    if (!(host is EditorWorkbenchHost)) return false;
    final editing = host.session.architecture;
    if (editing == null) return false;
    final before = editing.plan;
    if (editing.tool != "Select") editing.setTool("Select");
    editing.deleteSelected();
    if (editing.plan != before) return true;
    if (editing.status != "") host.reportFailure(editing.status);
    return false;
  }

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    commands.register(Command("scene.toggle-services", "Pipes and cables", () -> {
      host.session.architecture?.toggleServices();
      host.invalidateView();
    }, null, () -> !host.documents.blocked() && host.session.architecture?.hasServices() == true,
      () -> host.session.architecture?.servicesVisible == true));
  }
}
