package app.editor.chrome;

import app.core.editor.chrome.StyledBox;

import app.project.ProjectDocumentSession;
import app.project.ProjectVariantController;
import app.project.SceneDocumentController;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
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
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import machinekit.ui.MissionController;

typedef DocumentTab = {
  final id:String;
  final untitledLabel:String;
  final session:ProjectDocumentSession;
  final documents:SceneDocumentController;
  final projectVariants:ProjectVariantController;
  final missionController:MissionController;
}

/** Tab selection, close, new-tab, and icon callbacks for `DocumentTabBar.build`. */
typedef DocumentTabBarCallbacks = {
  final onSelect:(Int) -> Void;
  final onClose:(Int) -> Void;
  final onNew:() -> Void;
  ?iconOf:(ProjectDocumentSession) -> IconName
}

/**
 * Top-bar per-file document tab strip (Fusion / SolidCraft / VS Code style):
 * each open file is a unified tab container with icon, title, dirty indicator, and close button inside.
 */
class DocumentTabBar {
  /** The file name most projects share, which says nothing without its folder. */
  static inline final PROJECT_FILE_NAME = "materia.project.hxon";

  /** The widest a tab's label button gets; a longer title is shortened in the middle. */
  static inline final MAX_LABEL_WIDTH = 200.0;

  public static function build(tabs:Array<DocumentTab>,
      activeIndex:Int,
      tokens:ThemeTokens,
      newTabHint:String,
      callbacks:DocumentTabBarCallbacks):View {
    final onSelect = callbacks.onSelect;
    final onClose = callbacks.onClose;
    final onNew = callbacks.onNew;
    final iconOf = callbacks.iconOf;
    final stripStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 3.0
    };

    final items:Array<Keyed> = [];
    final titles = tabTitles(tabs);
    for (i in 0...tabs.length) {
      final index = i;
      final tab = tabs[i];
      final active = i == activeIndex;
      final dirty = tab.session.isDirty();
      final title = titles[i];
      final name = accessibleName(tab);
      final icon = iconOf != null ? iconOf(tab.session) : IconName.Cube;

      if (i > 0 && !active && i - 1 != activeIndex) {
        items.push(Keyed("sep-" + tab.id,
          StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0), tokens.border)));
      }

      final labelView = MiddleEllipsisText(title, true,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.5)),
        TextStyleOverride.foreground(active ? tokens.textPrimary : tokens.textSecondary)));
      final selectStyle = LayoutStyle {
        width = LayoutAxis.fit(0.0, MAX_LABEL_WIDTH),
        padding = Insets(8.0, 0.0, 4.0, 0.0),
        childGap = 5.0
      };
      final selectBtn = Button(title, selectStyle, () -> onSelect(index), null, ButtonVariant.Navigation, active,
        [app.core.ui.EditorStyles.DocTabLabel], icon, null, null, null, labelView, null, haxeon.ui.Length.px(13.0),
        name);

      final tabCells:Array<Keyed> = [Keyed("select", selectBtn)];
      if (dirty) {
        tabCells.push(Keyed("dirty", StyledBox(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0),
          tokens.accent, 3.0)));
      }
      final closeBtn = Button("", null, () -> onClose(index), null, ButtonVariant.Navigation, null,
        [app.core.ui.EditorStyles.DocTabClose], IconName.Close, null, null, null, null, null, haxeon.ui.Length.px(10.0),
        "Close " + title + " (Ctrl+W)");
      tabCells.push(Keyed("close", closeBtn));

      final rowStyle = LayoutStyle {
        height = LayoutAxis.fixed(24.0),
        direction = LayoutDirection.LeftToRight,
        childAlignY = LayoutAlignmentY.Center,
        childGap = 2.0,
        padding = Insets(0.0, 0.0, 4.0, 0.0)
      };

      final tabView:View = if (active) {
        final accentBar = StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(2.0), tokens.accent);
        final innerStyle = LayoutStyle {
          height = LayoutAxis.fixed(26.0),
          direction = LayoutDirection.TopToBottom,
          background = tokens.surface,
          radius = haxeon.ui.CornerRadii(4.0, 4.0, 3.0, 3.0),
          clipToParent = true
        };
        final inner = Column([
          Keyed("accent", accentBar),
          Keyed("content", Row(tabCells, rowStyle))
        ], innerStyle);
        final borderStyle = LayoutStyle {
          height = LayoutAxis.fixed(28.0),
          padding = Insets(1.0, 1.0, 1.0, 1.0),
          background = tokens.border,
          radius = haxeon.ui.CornerRadii(5.0, 5.0, 4.0, 4.0)
        };
        Column([Keyed("inner", inner)], borderStyle);
      } else {
        rowStyle.height = LayoutAxis.fixed(28.0);
        rowStyle.background = Color.rgba(0.0, 0.0, 0.0, 0.0);
        rowStyle.radius = haxeon.ui.CornerRadii.all(5.0);
        Row(tabCells, rowStyle);
      };

      final tipText = Text(name, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5)));
      items.push(Keyed("doc-" + tab.id,
        Tooltip(tabView, tipText, placement: TooltipPlacement.Below)));
    }

    // The tabs shrink, and in the end are clipped, before they push the buttons after them out of the window.
    final tabsStyle = LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 3.0,
      clipHorizontal = true
    };
    final stripItems:Array<Keyed> = [Keyed("tabs", Row(items, tabsStyle))];

    final addStyle = LayoutStyle();
    addStyle.padding = Insets(5.0, 4.0, 5.0, 4.0);
    final addBtn = Button("", addStyle, onNew, null, ButtonVariant.Navigation, null,
      [app.core.ui.EditorStyles.ToolbarButton], IconName.Plus, null, null, null, null, null, haxeon.ui.Length.px(13.0),
      newTabHint);
    stripItems.push(Keyed("add-doc", Tooltip(addBtn,
      Text(newTabHint, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5))),
      placement: TooltipPlacement.Below)));
    stripItems.push(Keyed("grow", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))));
    return Row(stripItems, stripStyle);
  }

  static function documentPath(tab:DocumentTab):Null<String> return tab.session.path ?? tab.session.projectReference;

  /** What a tab's tooltip and assistive technology call it: its path, whether it has unsaved changes, and what a variant builds on. */
  static function accessibleName(tab:DocumentTab):String {
    final path = documentPath(tab);
    final layers = tab.session.variant;
    return compactPath(path ?? tab.untitledLabel) + (path == null || tab.session.isDirty() ? " (unsaved)" : "")
      + (layers == null ? "" : " · " + layers.summary());
  }

  /**
   * Each tab's file name, with as many parent folders as it takes to tell it from the other tabs. A project file with
   * the usual name always has its folder.
   */
  static function tabTitles(tabs:Array<DocumentTab>):Array<String> {
    final paths = [for (tab in tabs) documentPath(tab)];
    return [for (i in 0...tabs.length) {
      final path = paths[i];
      if (path == null) {
        tabs[i].untitledLabel;
      }
      else {
        final others = [for (other in paths) if (other != null && other != path) other];
        var depth = pathTail(path, 1) == PROJECT_FILE_NAME ? 2 : 1;
        var title = pathTail(path, depth);
        while (others.exists(other -> pathTail(other, depth) == title)) {
          final longer = pathTail(path, depth + 1);
          if (longer == title) break;
          depth++;
          title = longer;
        }
        title;
      }
    }];
  }

  /** The last `count` parts of a path, joined with "/"; all of them when it has fewer. */
  static function pathTail(path:String, count:Int):String {
    var part = std.fs.Path.of(path);
    var tail = part.name();
    for (_ in 1...count) {
      final parent = part.parent();
      if (parent == null || parent.name() == "") break;
      part = parent;
      tail = part.name() + "/" + tail;
    }
    return tail;
  }

  /** A path with the home folder written as "~". */
  public static function compactPath(path:String):String {
    final home = #if wasm (null:Null<String>) #else std.process.Environment.variable("HOME") #end;
    if (home != null && home.codePointCount() > 1 && path.startsWith(home + "/"))
      return "~" + path.removePrefix(home);
    return path;
  }
}
