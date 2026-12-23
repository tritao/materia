package app.editor;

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
  public static function build(tabs:Array<DocumentTab>,
      activeIndex:Int,
      tokens:ThemeTokens,
      onSelect:Int->Void,
      onClose:Int->Void,
      onNew:Void->Void,
      newTabHint:String):View {
    var stripStyle = new LayoutStyle();
    stripStyle.width = LayoutAxis.grow();
    stripStyle.direction = LayoutDirection.LeftToRight;
    stripStyle.childAlignY = LayoutAlignmentY.Center;
    stripStyle.childGap = 3.0;

    var items:Array<Keyed> = [];
    if (tabs.length == 1) {
      items.push(new Keyed("path", new DocumentPathLabel(DocumentPathLabel.documentPath(tabs[0].session))));
    } else for (i in 0...tabs.length) {
      var index = i;
      var tab = tabs[i];
      var active = i == activeIndex;
      var dirty = tab.session.isDirty();
      var path = tab.session.path ?? tab.session.projectReference;
      var title = path == null ? tab.untitledLabel : std.fs.Path.of(path).name();
      var tipPath = compactPath(path ?? (title + " (unsaved)"));
      var icon = tab.session.architecture != null ? IconName.Building : IconName.Cube;

      if (i > 0 && !active && i - 1 != activeIndex) {
        items.push(new Keyed("sep-" + tab.id,
          new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0), tokens.border)));
      }

      var labelView = new Text(title, null, active ? tokens.textPrimary : tokens.textSecondary,
        TextStyleOverride.text(haxeon.ui.Length.px(12.5)));
      var selectStyle = new LayoutStyle();
      selectStyle.padding = new Insets(8.0, 0.0, tabs.length > 1 || dirty ? 4.0 : 8.0, 0.0);
      selectStyle.childGap = 5.0;
      var selectBtn = new Button(title, selectStyle, () -> onSelect(index), null, ButtonVariant.Navigation, active,
        [app.EditorStyles.DocTabLabel], icon, null, null, null, labelView, null, haxeon.ui.Length.px(13.0), tipPath);

      var tabCells:Array<Keyed> = [new Keyed("select", selectBtn)];
      if (dirty) {
        tabCells.push(new Keyed("dirty", new StyledBox(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0),
          tokens.accent, 3.0)));
      }
      if (tabs.length > 1) {
        var closeBtn = new Button("", null, () -> onClose(index), null, ButtonVariant.Navigation, null,
          [app.EditorStyles.DocTabClose], IconName.Close, null, null, null, null, null, haxeon.ui.Length.px(10.0),
          "Close " + title + " (Ctrl+W)");
        tabCells.push(new Keyed("close", closeBtn));
      }

      var rowStyle = new LayoutStyle();
      rowStyle.height = LayoutAxis.fixed(24.0);
      rowStyle.direction = LayoutDirection.LeftToRight;
      rowStyle.childAlignY = LayoutAlignmentY.Center;
      rowStyle.childGap = 2.0;
      rowStyle.padding = new Insets(0.0, 0.0, tabs.length > 1 ? 4.0 : (dirty ? 6.0 : 0.0), 0.0);

      var tabView:View = if (active) {
        var accentBar = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(2.0), tokens.accent);
        var innerStyle = new LayoutStyle();
        innerStyle.height = LayoutAxis.fixed(26.0);
        innerStyle.direction = LayoutDirection.TopToBottom;
        innerStyle.background = tokens.surface;
        innerStyle.radius = new haxeon.ui.CornerRadii(4.0, 4.0, 3.0, 3.0);
        innerStyle.clipToParent = true;
        var inner = new Column([
          new Keyed("accent", accentBar),
          new Keyed("content", new Row(tabCells, rowStyle))
        ], innerStyle);
        var borderStyle = new LayoutStyle();
        borderStyle.height = LayoutAxis.fixed(28.0);
        borderStyle.padding = new Insets(1.0, 1.0, 1.0, 1.0);
        borderStyle.background = tokens.border;
        borderStyle.radius = new haxeon.ui.CornerRadii(5.0, 5.0, 4.0, 4.0);
        new Column([new Keyed("inner", inner)], borderStyle);
      } else {
        rowStyle.height = LayoutAxis.fixed(28.0);
        rowStyle.background = Color.rgba(0.0, 0.0, 0.0, 0.0);
        rowStyle.radius = haxeon.ui.CornerRadii.all(5.0);
        new Row(tabCells, rowStyle);
      };

      var tipText = new Text(tipPath, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5)));
      items.push(new Keyed("doc-" + tab.id,
        new Tooltip(tabView, tipText, placement: TooltipPlacement.Below)));
    }

    var addStyle = new LayoutStyle();
    addStyle.padding = new Insets(5.0, 4.0, 5.0, 4.0);
    var addBtn = new Button("", addStyle, onNew, null, ButtonVariant.Navigation, null,
      [app.EditorStyles.ToolbarButton], IconName.Plus, null, null, null, null, null, haxeon.ui.Length.px(13.0),
      newTabHint);
    items.push(new Keyed("add-doc", new Tooltip(addBtn,
      new Text(newTabHint, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(11.5))),
      placement: TooltipPlacement.Below)));
    if (tabs.length > 1) items.push(new Keyed("grow", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))));
    return new Row(items, stripStyle);
  }

  static function compactPath(path:String):String {
    var home = #if wasm (null:Null<String>) #else std.process.Environment.variable("HOME") #end;
    if (home != null && home.length > 1 && path.startsWith(home + "/"))
      return "~" + path.substr(home.length);
    return path;
  }
}
