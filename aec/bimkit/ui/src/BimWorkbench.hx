package bimkit.ui;

import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.text.Text;

/** Optional host-side hooks wired into `BimWorkbench` (document domain capability, project browser, panel routing). */
typedef BimWorkbenchOptions = {
  ?capabilities:Array<WorkbenchCapability>,
  ?openPanel:(WorkbenchHost, String) -> Void,
  ?buildProjectBrowser:(WorkbenchHost, BuildContext) -> Null<View>,
  ?canLeavePlanTool:(WorkbenchHost) -> Bool,
  ?leavePlanTool:(WorkbenchHost) -> Void,
  ?isViewportDragging:(WorkbenchHost) -> Bool
}

/** BIM workbench: building hierarchy, 2D floor plan, HXON source code panel, and architecture/site inspectors. */
class BimWorkbench {
  public static inline final PLAN_SCOPE = "plan";

  public static function create(?options:BimWorkbenchOptions):Workbench {
    final openPanel = options?.openPanel;
    final buildProjectBrowser = options?.buildProjectBrowser;
    final canLeavePlanTool = options?.canLeavePlanTool;
    final leavePlanTool = options?.leavePlanTool;
    final capabilities:Array<WorkbenchCapability> = [
      DocumentDomainCapability([BimDocumentDomain(options?.isViewportDragging)])
    ];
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
          if (leavePlanTool != null) {
            leavePlanTool(host);
            return;
          }
          final architecture = host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
          if (architecture == null) return;
          if (architecture.displayMenuOpen || architecture.checksOpen) architecture.closePopovers();
          else ArchKitPanel.leaveTool(architecture);
          host.invalidateView();
        }, Shortcut(UiKey.Escape), () -> {
          if (canLeavePlanTool != null) return canLeavePlanTool(host);
          final architecture = host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
          if (architecture == null) return false;
          return architecture.displayMenuOpen || architecture.checksOpen
            || (architecture.tool != "Select" && !ArchKitPanel.isDocumentView(architecture.tool));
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
            final browser = buildProjectBrowser == null ? null : buildProjectBrowser(host, context);
            if (browser != null) return browser;
            return Text("Open or create an .hxon building on the Start page to inspect its BIM hierarchy.");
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
          if (openPanel != null) openPanel(host, "hxon-source");
          else host.workspace.open("hxon-source", "floor-plan");
        }, host.files, context.theme.tokens);
      }
      final openSite = session.extensions.get(SiteSession.DOC_KEY);
      if (openSite != null) {
        return AecDeliveryPanel.build(openSite.delivery, null, context.theme.tokens, session.path);
      }
      return null;
    }
    });
  }
}
