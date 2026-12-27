package app.editor.chrome;

import app.project.ProjectDocumentSession;
import app.project.ProjectVariantController;
import app.project.SceneDocumentController;
import app.simulation.MissionController;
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

typedef DocumentTab = {
  final id:String;
  final untitledLabel:String;
  final session:ProjectDocumentSession;
  final documents:SceneDocumentController;
  final projectVariants:ProjectVariantController;
  final missionController:MissionController;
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
      onSelect:(Int) -> Void,
      onClose:(Int) -> Void,
      onNew:() -> Void,
      newTabHint:String,
      ?iconOf:(ProjectDocumentSession) -> IconName):View {
    var stripStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 3.0
    };

    var items:Array<Keyed> = [];
    final titles = tabTitles(tabs);
    for (i in 0...tabs.length) {
      var index = i;
      var tab = tabs[i];
      var active = i == activeIndex;
      var dirty = tab.session.isDirty();
      var title = titles[i];
      var name = accessibleName(tab);
      var icon = iconOf != null ? iconOf(tab.session) : IconName.Cube;

      if (i > 0 && !active && i - 1 != activeIndex) {
        items.push(new Keyed("sep-" + tab.id,
          new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0), tokens.border)));
      }

      var labelView = new MiddleEllipsisText(title, true,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.5)),
        TextStyleOverride.foreground(active ? tokens.textPrimary : tokens.textSecondary)));
      var selectStyle = new LayoutStyle {
        width = LayoutAxis.fit(0.0, MAX_LABEL_WIDTH),
        padding = new Insets(8.0, 0.0, 4.0, 0.0),
        childGap = 5.0
      };
      var selectBtn = new Button(title, selectStyle, () -> onSelect(index), null, ButtonVariant.Navigation, active,
        [app.ui.EditorStyles.DocTabLabel], icon, null, null, null, labelView, null, haxeon.ui.Length.px(13.0), name);

      var tabCells:Array<Keyed> = [new Keyed("select", selectBtn)];
      if (dirty) {
        tabCells.push(new Keyed("dirty", new StyledBox(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0),
          tokens.accent, 3.0)));
      }
      var closeBtn = new Button("", null, () -> onClose(index), null, ButtonVariant.Navigation, null,
        [app.ui.EditorStyles.DocTabClose], IconName.Close, null, null, null, null, null, haxeon.ui.Length.px(10.0),
        "Close " + title + " (Ctrl+W)");
      tabCells.push(new Keyed("close", closeBtn));

      var rowStyle = new LayoutStyle {
        height = LayoutAxis.fixed(24.0),
        direction = LayoutDirection.LeftToRight,
        childAlignY = LayoutAlignmentY.Center,
        childGap = 2.0,
        padding = new Insets(0.0, 0.0, 4.0, 0.0)
      };

      var tabView:View = if (active) {
        var accentBar = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(2.0), tokens.accent);
        var innerStyle = new LayoutStyle {
          height = LayoutAxis.fixed(26.0),
          direction = LayoutDirection.TopToBottom,
          background = tokens.surface,
          radius = new haxeon.ui.CornerRadii(4.0, 4.0, 3.0, 3.0),
          clipToParent = true
        };
        var inner = new Column([
          new Keyed("accent", accentBar),
          new Keyed("content", new Row(tabCells, rowStyle))
        ], innerStyle);
        var borderStyle = new LayoutStyle {
          height = LayoutAxis.fixed(28.0),
          padding = new Insets(1.0, 1.0, 1.0, 1.0),
          background = tokens.border,
          radius = new haxeon.ui.CornerRadii(5.0, 5.0, 4.0, 4.0)
        };
        new Column([new Keyed("inner", inner)], borderStyle);
      } else {
        rowStyle.height = LayoutAxis.fixed(28.0);
        rowStyle.background = Color.rgba(0.0, 0.0, 0.0, 0.0);
        rowStyle.radius = haxeon.ui.CornerRadii.all(5.0);
        new Row(tabCells, rowStyle);
      };

      var tipText = new Text(name, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5)));
      items.push(new Keyed("doc-" + tab.id,
        new Tooltip(tabView, tipText, placement: TooltipPlacement.Below)));
    }

    // The tabs shrink, and in the end are clipped, before they push the buttons after them out of the window.
    var tabsStyle = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 3.0,
      clipHorizontal = true
    };
    var stripItems:Array<Keyed> = [new Keyed("tabs", new Row(items, tabsStyle))];

    var addStyle = new LayoutStyle();
    addStyle.padding = new Insets(5.0, 4.0, 5.0, 4.0);
    var addBtn = new Button("", addStyle, onNew, null, ButtonVariant.Navigation, null,
      [app.ui.EditorStyles.ToolbarButton], IconName.Plus, null, null, null, null, null, haxeon.ui.Length.px(13.0),
      newTabHint);
    stripItems.push(new Keyed("add-doc", new Tooltip(addBtn,
      new Text(newTabHint, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5))),
      placement: TooltipPlacement.Below)));
    stripItems.push(new Keyed("grow", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))));
    return new Row(stripItems, stripStyle);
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
    var home = #if wasm (null:Null<String>) #else std.process.Environment.variable("HOME") #end;
    if (home != null && home.codePointCount() > 1 && path.startsWith(home + "/"))
      return "~" + path.removePrefix(home);
    return path;
  }
}
