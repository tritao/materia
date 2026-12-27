package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;
import app.editor.chrome.ProjectBrowserPanel;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import bimkit.ui.AecDeliveryPanel;
import bimkit.ui.ArchKitPanel;
import bimkit.ui.SheetInspector;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.text.Text;

/** Built-in BIM workbench: building hierarchy, 2D floor plan, code panel, architecture inspector, and document domain. */
class BimWorkbench {
  static final domain = BimDocumentDomain();

  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("bim", "BIM", Architecture,
      "Inspect building hierarchy, floor plans, and architecture views", true, [
        "plan.leave-tool",
        "scene.toggle-services"
      ]), (commands, host) -> {
        if (host is ReferenceEditorApp) {
          commands.register(Command("plan.leave-tool", "Leave the plan tool", host.leavePlanTool,
            Shortcut(UiKey.Escape), host.canLeavePlanTool), ReferenceEditorApp.PLAN_SCOPE);
        }
        if (host is EditorWorkbenchHost) {
          commands.register(Command("scene.toggle-services", "Pipes and cables", () -> {
            host.session.architecture?.toggleServices();
            host.invalidateView();
          }, null, () -> !host.documents.blocked() && host.session.architecture?.hasServices() == true,
            () -> host.session.architecture?.servicesVisible == true));
        }
      }, {documentDomains: [domain],
        panels: [
          DockPanelDescriptor("bim", "BIM", false, true, IconName.Building),
          DockPanelDescriptor("floor-plan", "2D Plan", true, true, IconName.Grid),
          DockPanelDescriptor("hxon-source", "Code", true, true, IconName.Terminal)
        ],
        registerPanels: (_workspace, contents, host) -> {
          if (host is ReferenceEditorApp) {
            contents.push(DockPanelContent.observingWithWidth("bim", (context, _width) -> {
              final sections = host.activeDomain()?.projectSections(host.session, host.showDrawingPanel);
              if (sections != null) {
                return ProjectBrowserPanel.build(host.session.label(), sections, context.theme.tokens);
              }
              return Text("Open or create an .hxon building on the Start page to inspect its BIM hierarchy.");
            }));
            contents.push(DockPanelContent.observing("floor-plan",
              context -> ArchKitPanel.plan(host.session, host.files, context.theme.tokens)));
            contents.push(DockPanelContent.observing("hxon-source", _ -> ArchKitPanel.build(host.session, true)));
          }
        },
          inspectorView: (host, context) -> {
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
    });
  }
}
