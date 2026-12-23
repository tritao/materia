package app.editor;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.settings.SettingsStore;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import std.Observable;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

typedef RibbonItem = {
  final id:String;
  final label:String;
  final icon:IconName;
  final active:Bool;
  final hint:String;
  final onClick:Void->Void;
}

typedef RibbonGroup = {
  final id:String;
  final items:Array<RibbonItem>;
}

typedef RibbonTab = {
  final id:String;
  final label:String;
  final groups:Array<RibbonGroup>;
}

/** Persisted state for the slim collapsible Fusion-style ribbon bar. */
class RibbonModel implements Observable {
  public static inline var STATE_KEY:String = "ribbon";

  public var activeTabId(default, null):String = "";
  public var collapsed(default, null):Bool = false;
  @:unobservable public var onPersist:Null<Void->Void> = null;

  public function new() {}

  public function attach(store:SettingsStore):Void {
    load(store.getState(STATE_KEY));
    onPersist = () -> store.setState(STATE_KEY, toState());
  }

  public function resolveTab(tabs:Array<RibbonTab>):RibbonTab {
    for (tab in tabs) if (tab.id == activeTabId) return tab;
    return tabs[0];
  }

  public function selectTab(id:String):Void {
    if (activeTabId == id && !collapsed) {
      collapsed = true;
    } else {
      activeTabId = id;
      collapsed = false;
    }
    persist();
  }

  public function toggleCollapsed():Void {
    collapsed = !collapsed;
    persist();
  }

  public function toState():JsonValue
    return JsonValue.Object(JsonObject.of([
      new JsonField("tab", JsonValue.Text(activeTabId)),
      new JsonField("collapsed", JsonValue.Bool(collapsed))
    ]));

  public function load(state:Null<JsonValue>):Void {
    var fields = state == null ? null : state.asObject();
    if (fields == null) return;
    var savedTab = fields.string("tab");
    if (savedTab != null) activeTabId = savedTab;
    var savedCollapsed = fields.bool("collapsed");
    if (savedCollapsed != null) collapsed = savedCollapsed;
  }

  function persist():Void if (onPersist != null) onPersist();
}

/**
 * Slim, single-row collapsible Fusion-style ribbon bar driven by EditorDomain.ribbonTabs.
 * Tabs sit inline inside the main File bar (2 bars total, 1 bar when collapsed).
 */
class RibbonBar {
  /** Inline ribbon tab buttons for the main header bar, on further rows where one is too narrow for them. */
  public static function tabsView(model:RibbonModel,
      tabs:Array<RibbonTab>,
      invalidate:Void->Void):View {
    var activeTab = model.resolveTab(tabs);
    var collapsed = model.collapsed;
    var tabBtnStyle = new LayoutStyle();
    tabBtnStyle.padding = new Insets(8.0, 4.0, 8.0, 4.0);
    var items:Array<Keyed> = [];
    for (tab in tabs) {
      var id = tab.id;
      var selected = id == activeTab.id && !collapsed;
      items.push(new Keyed("tab-" + id, new Button(tab.label, tabBtnStyle, () -> {
        model.selectTab(id);
        invalidate();
      }, null, ButtonVariant.Navigation, selected, [app.EditorStyles.ToolbarButton], null, null, null, null, null, null,
        null, selected ? "Click to collapse ribbon" : "Show " + tab.label + " tools")));
    }
    var rowStyle = new LayoutStyle();
    rowStyle.width = LayoutAxis.grow();
    rowStyle.direction = LayoutDirection.LeftToRight;
    rowStyle.wrapMode = LayoutWrapMode.Wrap;
    rowStyle.childAlignY = LayoutAlignmentY.Center;
    rowStyle.childGap = 2.0;
    return new Row(items, rowStyle);
  }

  /** Collapse/expand chevron button for the right side of the header bar. */
  public static function collapseButton(model:RibbonModel, invalidate:Void->Void):View {
    var collapsed = model.collapsed;
    var style = new LayoutStyle();
    style.padding = new Insets(4.0, 4.0, 4.0, 4.0);
    return new Button("", style, () -> {
      model.toggleCollapsed();
      invalidate();
    }, null, ButtonVariant.Navigation, null, [app.EditorStyles.ToolbarButton],
      collapsed ? IconName.ChevronDown : IconName.ChevronUp, null, null, null, null, null, haxeon.ui.Length.px(12.0),
      collapsed ? "Expand ribbon" : "Collapse ribbon");
  }

  /** Single-row active tool strip (36px), rendered below the header bar when expanded. */
  public static function toolStrip(model:RibbonModel,
      tabs:Array<RibbonTab>,
      tokens:ThemeTokens,
      invalidate:Void->Void):View {
    var activeTab = model.resolveTab(tabs);
    var toolBarStyle = new LayoutStyle();
    toolBarStyle.width = LayoutAxis.grow();
    toolBarStyle.height = LayoutAxis.fit();
    toolBarStyle.direction = LayoutDirection.LeftToRight;
    toolBarStyle.wrapMode = LayoutWrapMode.Wrap;
    toolBarStyle.childAlignY = LayoutAlignmentY.Center;
    toolBarStyle.childGap = 2.0;
    toolBarStyle.rowGap = 4.0;
    toolBarStyle.padding = new Insets(6.0, 4.0, 6.0, 4.0);
    toolBarStyle.background = tokens.surfaceRaised;

    var toolBtnStyle = new LayoutStyle();
    toolBtnStyle.padding = new Insets(5.0, 4.0, 5.0, 4.0);
    toolBtnStyle.childGap = 4.0;

    var toolItems:Array<Keyed> = [];
    for (gi in 0...activeTab.groups.length) {
      var group = activeTab.groups[gi];
      if (group.items.length == 0) continue;
      if (toolItems.length > 0)
        toolItems.push(new Keyed("div-" + gi, new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0),
          tokens.border)));
      for (item in group.items) {
        var action = item.onClick;
        toolItems.push(new Keyed(item.id, new Button(item.label, toolBtnStyle, () -> {
          action();
          invalidate();
        }, null, ButtonVariant.Navigation, item.active, [app.EditorStyles.ToolbarButton], item.icon, null, null, null,
          null, null, haxeon.ui.Length.px(14.0), item.hint)));
      }
    }
    return new Row(toolItems, toolBarStyle);
  }
}
