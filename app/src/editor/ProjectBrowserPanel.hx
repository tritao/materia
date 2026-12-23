package app.editor;

import app.editor.DocumentTabBar.DocumentTab;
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
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import projectkit.authoring.ProjectModel.ProjectLink;

typedef ProjectBrowserItem = {
  final id:String;
  final label:String;
  final icon:IconName;
  final active:Bool;
  final onSelect:Void->Void;
  /** A short state after the label, such as "Unsaved"; part of the row's accessible name. */
  @:optional final badge:String;
  /** What the row shows on hover. Without one, only a shortened label shows whole. */
  @:optional final hint:String;
  /** Why the row cannot be chosen now, which disables it. */
  @:optional final blocked:String;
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
  static inline final SIMULATION_LOCK = "Stop the simulation before opening another document";

  /**
   * The documents a design project links, with `controls` for the current one below them. `tabs` are the open ones, to
   * mark which are open and unsaved. While `simulating`, only the current document can be chosen.
   */
  public static function documents(project:DesignProject, current:Null<String>, select:ProjectLink->Void,
      controls:ProjectLink->View, tokens:ThemeTokens, ?tabs:Array<DocumentTab>, simulating:Bool = false):View {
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
        final location = project.location(link);
        final active = location == current;
        final session = tabs?.find(tab -> tab.session.path == location)?.session;
        items.push({
          id: link.id,
          label: link.id == project.rootId ? link.label + " (startup)" : link.label,
          icon: icon,
          active: active,
          onSelect: () -> select(chosen),
          badge: session == null ? null : session.isDirty() ? "Unsaved" : active ? null : "Open",
          hint: DocumentTabBar.compactPath(location),
          blocked: simulating && !active ? SIMULATION_LOCK : null
        });
      }
      sections.push({id: title, title: title, items: items});
    }
    final selected = project.links.find(link -> project.location(link) == current);
    return build(project.name, sections, tokens, selected == null ? null : controls(selected));
  }

  public static function build(documentTitle:String,
      sections:Array<ProjectBrowserSection>,
      tokens:ThemeTokens, ?actions:View):View {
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
        rows.push(new Keyed(item.id, itemRow(item, itemBtnStyle, tokens)));
      }
      sectionRows.push(new Keyed(section.id, new Column(rows, secStyle)));
    }

    if (actions != null) sectionRows.push(new Keyed("project-actions", actions));
    var scrollStyle = new LayoutStyle();
    scrollStyle.width = LayoutAxis.grow();
    scrollStyle.height = LayoutAxis.grow();

    return new Column([
      new Keyed("title",
        new Text("Documents", null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(13.0)))),
      new Keyed("document",
        new Tooltip(new MiddleEllipsisText(documentTitle, true,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.0)),
        TextStyleOverride.foreground(tokens.textSecondary))),
        new Text(documentTitle), placement: TooltipPlacement.Below, fillAnchor: true, onlyWhenTruncated: true)),
      new Keyed("divider", new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      new Keyed("sections",
        new ScrollView(new Column(sectionRows, contentStyle), scrollStyle, ScrollAxis.Vertical))
    ], rootStyle);
  }

  static function itemRow(item:ProjectBrowserItem, style:LayoutStyle, tokens:ThemeTokens):View {
    final badge = item.badge, blocked = item.blocked;
    final badgeView:Null<View> = badge == null ? null : new Text(badge, null, tokens.textSecondary,
      TextStyleOverride.text(haxeon.ui.Length.px(11.0)));
    final button = new Button(item.label, style, item.onSelect, blocked == null, ButtonVariant.Navigation, item.active,
      [app.EditorStyles.ToolbarButton], item.icon, trailingView: badgeView, ellipsizeLabel: true,
      iconSize: haxeon.ui.Length.px(14.0),
      accessibilityLabel: badge == null ? null : item.label + " (" + badge.toLowerCase() + ")");
    final hint = blocked ?? item.hint;
    return new Tooltip(button, new Text(hint ?? item.label), placement: TooltipPlacement.Below, fillAnchor: true,
      onlyWhenTruncated: hint == null);
  }
}
