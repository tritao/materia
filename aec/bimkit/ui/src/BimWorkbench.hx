package bimkit.ui;

import app.core.project.FileDocumentOpener.FileDocumentOpenerRegistry;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.WorkbenchDescriptor;
import bimkit.ui.IfcDocumentDomain.IfcFileOpener;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.text.Text;

/** Contributions to `BimWorkbench` from other kits. Host services come from `WorkbenchHost.extensions`. */
typedef BimWorkbenchOptions = {
  ?capabilities:Array<WorkbenchCapability>
}

/** BIM workbench: building hierarchy, 2D floor plan, HXON source code panel, and architecture/site/IFC inspectors. */
class BimWorkbench {
  public static inline final PLAN_SCOPE = "plan";

  public static function create(?options:BimWorkbenchOptions):Workbench {
    FileDocumentOpenerRegistry.registerDefault(IfcFileOpener());
    final domain = BimDocumentDomain();
    final capabilities:Array<WorkbenchCapability> = [DocumentDomainCapability([domain, IfcDocumentDomain()])];
    final extraCapabilities = options?.capabilities;
    if (extraCapabilities != null) {
      for (capability in extraCapabilities) capabilities.push(capability);
    }

    return DeclaredWorkbench(WorkbenchDescriptor("bim", "BIM", Architecture,
      "Inspect building hierarchy, floor plans, and architecture views", true, [
        "plan.leave-tool",
        "scene.toggle-services"
      ]), (commands, host) -> {
        commands.register(Command("plan.leave-tool", "Leave the plan tool", () -> {
          final planTool = host.extensions.get(HostServices.PLAN_TOOL);
          if (planTool != null) planTool.leavePlanTool();
          else if (domain.handleEscape(host.documentSession)) host.invalidateView();
        }, Shortcut(UiKey.Escape), () -> {
          final planTool = host.extensions.get(HostServices.PLAN_TOOL);
          return planTool != null ? planTool.canLeavePlanTool() : domain.canHandleEscape(host.documentSession);
        }), PLAN_SCOPE);
        commands.register(Command("scene.toggle-services", "Pipes and cables", () -> {
          host.documentSession.extensions.get(ArchitectureSession.DOC_KEY)?.toggleServices();
          host.invalidateView();
        }, null,
          () -> !host.isDocumentBlocked()
          && host.documentSession.extensions.get(ArchitectureSession.DOC_KEY)?.hasServices() == true,
          () -> host.documentSession.extensions.get(ArchitectureSession.DOC_KEY)?.servicesVisible == true));
      }, {capabilities: capabilities,
        panels: [
          DockPanelDescriptor("bim", "BIM", false, true, IconName.Building),
          DockPanelDescriptor("floor-plan", "2D Plan", true, true, IconName.Grid),
          DockPanelDescriptor("hxon-source", "Code", true, true, IconName.Terminal)
        ],
        registerPanels: (_workspace, contents, host) -> {
          contents.push(DockPanelContent.observingWithWidth("bim", (context, _width) -> {
            return host.extensions.get(HostServices.PROJECT_BROWSER)?.buildProjectBrowser(context)
              ?? Text("Open or create an .hxon building on the Start page to inspect its BIM hierarchy.");
          }));
          contents.push(DockPanelContent.observing("floor-plan",
            context -> ArchKitPanel.plan(host.documentSession, host.files, context.theme.tokens)));
          contents.push(DockPanelContent.observing("hxon-source", _ -> ArchKitPanel.build(host.documentSession, true)));
        },
          inspectorView: (host, context) -> {
      final session = host.documentSession;
      final architecture = session.extensions.get(ArchitectureSession.DOC_KEY);
      if (architecture != null && architecture.tool == "Sheet") return SheetInspector.build(architecture, host.files);
      if (architecture != null) {
        return ArchKitPanel.build(session, false, () -> {
          final drawingPanels = host.extensions.get(HostServices.PANELS);
          if (drawingPanels != null) drawingPanels.openDrawingPanel("hxon-source");
          else host.workspace.open("hxon-source", "floor-plan");
        }, host.files, context.theme.tokens);
      }
      final openSite = session.extensions.get(SiteSession.DOC_KEY);
      if (openSite != null) {
        return BuildingPanel.build(openSite.delivery, null, context.theme.tokens, session.path);
      }
      final ifc = session.extensions.get(IfcSession.DOC_KEY);
      if (ifc != null) return IfcInspectorPanel.build(ifc, context.theme.tokens, session.sceneSurface);
      return null;
    }
    });
  }
}
