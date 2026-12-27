package app.editor.chrome;

import app.core.editor.chrome.StyledBox;

import app.editor.chrome.DocumentTabBar.DocumentTab;
import app.project.DesignProject;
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
  final onSelect:() -> Void;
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
 * Domain-agnostic: each active workbench document domain contributes its own sections (e.g. Floor Plans,
 * Sheets, Schedules, Library, Code for Architecture; Variants/Missions for other domains).
 */
class ProjectBrowserPanel {
  static inline final SIMULATION_LOCK = "Stop the simulation before opening another document";

  /**
   * The documents a design project links, with `controls` for the current one below them. `tabs` are the open ones, to
   * mark which are open and unsaved. While `simulating`, only the current document can be chosen.
   */
  public static function documents(project:DesignProject, current:Null<String>, select:(ProjectLink) -> Void,
      controls:(ProjectLink) -> View, tokens:ThemeTokens, ?tabs:Array<DocumentTab>, simulating:Bool = false):View {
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
      for (link in project.links) {
        if (link.kind == kind) {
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
            badge: if (session == null) null else if (session.isDirty()) "Unsaved" else if (active) null else "Open",
            hint: DocumentTabBar.compactPath(location),
            blocked: simulating && !active ? SIMULATION_LOCK : null
          });
        }
      }
      sections.push({id: title, title: title, items: items});
    }
    final selected = project.links.find(link -> project.location(link) == current);
    return build(project.name, sections, tokens, selected == null ? null : controls(selected));
  }

  public static function build(documentTitle:String,
      sections:Array<ProjectBrowserSection>,
      tokens:ThemeTokens, ?actions:View):View {
    final rootStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      background = tokens.surface,
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 8.0
    };

    final contentStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap = 12.0
    };

    final itemBtnStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignX = LayoutAlignmentX.Start,
      childAlignY = LayoutAlignmentY.Center,
      padding = Insets(8.0, 5.0, 8.0, 5.0),
      childGap = 8.0
    };

    final sectionRows:Array<Keyed> = [];
    for (section in sections) {
      if (section.items.length == 0) continue;
      final secStyle = LayoutStyle {
        width = LayoutAxis.grow(),
        direction = LayoutDirection.TopToBottom,
        childGap = 2.0
      };
      final rows:Array<Keyed> = [
        Keyed("heading", Text(section.title, null, tokens.textSecondary,
          TextStyleOverride.text(haxeon.ui.Length.px(11.0), haxeon.ui.Length.px(0.8))))
      ];
      for (item in section.items) {
        rows.push(Keyed(item.id, itemRow(item, itemBtnStyle, tokens)));
      }
      sectionRows.push(Keyed(section.id, Column(rows, secStyle)));
    }

    if (actions != null) sectionRows.push(Keyed("project-actions", actions));
    final scrollStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};

    return Column([
      Keyed("title",
        Text("Documents", null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(13.0)))),
      Keyed("document",
        Tooltip(MiddleEllipsisText(documentTitle, true,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.0)),
        TextStyleOverride.foreground(tokens.textSecondary))),
        Text(documentTitle), placement: TooltipPlacement.Below, fillAnchor: true, onlyWhenTruncated: true)),
      Keyed("divider", StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      Keyed("sections",
        ScrollView(Column(sectionRows, contentStyle), scrollStyle, ScrollAxis.Vertical))
    ], rootStyle);
  }

  static function itemRow(item:ProjectBrowserItem, style:LayoutStyle, tokens:ThemeTokens):View {
    final badge = item.badge;
    final blocked = item.blocked;
    final badgeView:Null<View> = badge == null ? null : Text(badge, null, tokens.textSecondary,
      TextStyleOverride.text(haxeon.ui.Length.px(11.0)));
    final button = Button(item.label, style, item.onSelect, blocked == null, ButtonVariant.Navigation, item.active,
      [app.core.ui.EditorStyles.ToolbarButton], item.icon, trailingView: badgeView, ellipsizeLabel: true,
      iconSize: haxeon.ui.Length.px(14.0),
      accessibilityLabel: badge == null ? null : item.label + " (" + badge.toLowerCase() + ")");
    final hint = blocked ?? item.hint;
    return Tooltip(button, Text(hint ?? item.label), placement: TooltipPlacement.Below, fillAnchor: true,
      onlyWhenTruncated: hint == null);
  }
}
