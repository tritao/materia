package app.editor;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import projectkit.authoring.ProjectModel.ProjectLink;

typedef ProjectBrowserItem = {
  final id:String;
  final label:String;
  final icon:IconName;
  final active:Bool;
  final onSelect:Void->Void;
}

typedef ProjectBrowserSection = {
  final id:String;
  final title:String;
  final items:Array<ProjectBrowserItem>;
}

/**
 * Unified collapsible Project Browser panel.
 * Domain-agnostic: each active EditorDomain contributes its own sections (e.g. Floor Plans,
 * Sheets, Schedules, Library, Code for Architecture; Variants/Missions for other domains).
 */
class ProjectBrowserPanel {
  public static function documents(project:DesignProject, current:Null<String>, select:ProjectLink->Void,
      setRoot:ProjectLink->Void, tokens:ThemeTokens):View {
    final sections:Array<ProjectBrowserSection> = [];
    for (kind in [projectkit.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final title = switch kind {
        case Building: "BUILDINGS";
        case Assembly: "ASSEMBLIES";
        case Part: "PARTS";
      };
      final icon = switch kind {
        case Building: IconName.Building;
        case Assembly: IconName.Hierarchy;
        case Part: IconName.Cube;
      };
      final items:Array<ProjectBrowserItem> = [];
      for (link in project.links) if (link.kind == kind) {
        final chosen = link;
        items.push({
          id: link.id,
          label: link.id == project.rootId ? link.label + " (startup)" : link.label,
          icon: icon,
          active: project.location(link) == current,
          onSelect: () -> select(chosen)
        });
      }
      sections.push({id: title, title: title, items: items});
    }
    for (link in project.links) if (project.location(link) == current && link.id != project.rootId) {
      final chosen = link;
      sections.push({
        id: "startup",
        title: "PROJECT",
        items: [{
          id: "set-root",
          label: "Set as startup",
          icon: IconName.Save,
          active: false,
          onSelect: () -> setRoot(chosen)
        }]
      });
    }
    return build(project.name, sections, tokens);
  }

  public static function build(documentTitle:String,
      sections:Array<ProjectBrowserSection>,
      tokens:ThemeTokens):View {
    var rootStyle = new LayoutStyle();
    rootStyle.width = LayoutAxis.grow();
    rootStyle.height = LayoutAxis.grow();
    rootStyle.background = tokens.surface;
    rootStyle.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    rootStyle.childGap = 8.0;

    var contentStyle = new LayoutStyle();
    contentStyle.width = LayoutAxis.grow();
    contentStyle.direction = LayoutDirection.TopToBottom;
    contentStyle.childGap = 12.0;

    var itemBtnStyle = new LayoutStyle();
    itemBtnStyle.width = LayoutAxis.grow();
    itemBtnStyle.childAlignX = LayoutAlignmentX.Start;
    itemBtnStyle.childAlignY = LayoutAlignmentY.Center;
    itemBtnStyle.padding = new Insets(8.0, 5.0, 8.0, 5.0);
    itemBtnStyle.childGap = 8.0;

    var sectionRows:Array<Keyed> = [];
    for (section in sections) {
      if (section.items.length == 0) continue;
      var secStyle = new LayoutStyle();
      secStyle.width = LayoutAxis.grow();
      secStyle.direction = LayoutDirection.TopToBottom;
      secStyle.childGap = 2.0;
      var rows:Array<Keyed> = [
        new Keyed("heading", new Text(section.title, null, tokens.textSecondary,
          TextStyleOverride.text(haxeon.ui.Length.px(11.0), haxeon.ui.Length.px(0.8))))
      ];
      for (item in section.items) {
        var select = item.onSelect;
        rows.push(new Keyed(item.id, new Button(item.label, itemBtnStyle, select, null, ButtonVariant.Navigation,
          item.active, [app.EditorStyles.ToolbarButton], item.icon, null, null, null, null, null,
          haxeon.ui.Length.px(14.0))));
      }
      sectionRows.push(new Keyed(section.id, new Column(rows, secStyle)));
    }

    var scrollStyle = new LayoutStyle();
    scrollStyle.width = LayoutAxis.grow();
    scrollStyle.height = LayoutAxis.grow();

    return new Column([
      new Keyed("title",
        new Text(documentTitle, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(13.0)))),
      new Keyed("divider", new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      new Keyed("sections",
        new ScrollView(new Column(sectionRows, contentStyle), scrollStyle, ScrollAxis.Vertical))
    ], rootStyle);
  }
}
