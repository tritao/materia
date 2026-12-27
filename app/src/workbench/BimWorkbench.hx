package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.editor.chrome.ProjectBrowserPanel;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.text.Text;

/** Built-in BIM workbench: building hierarchy panel and plan tool escape command. */
class BimWorkbench {
  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("bim", "BIM", Architecture,
      "Inspect building hierarchy, floor plans, and architecture views", true, ["plan.leave-tool"]),
      (commands, host) -> {
        if (host is ReferenceEditorApp) {
          commands.register(Command("plan.leave-tool", "Leave the plan tool", host.leavePlanTool,
            Shortcut(UiKey.Escape), host.canLeavePlanTool), ReferenceEditorApp.PLAN_SCOPE);
        }
      }, {panels: [DockPanelDescriptor("bim", "BIM", false, true, IconName.Building)],
        registerPanels: (_workspace, contents, host) -> {
          if (host is ReferenceEditorApp) {
            contents.push(DockPanelContent.observingWithWidth("bim", (context, _width) -> {
              final sections = host.activeDomain()?.projectSections(host.session, host.showDrawingPanel);
              if (sections != null) {
                return ProjectBrowserPanel.build(host.session.label(), sections, context.theme.tokens);
              }
              return Text("Open or create an .hxon building on the Start page to inspect its BIM hierarchy.");
            }));
          }
        }
    });
  }
}
