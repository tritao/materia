package app.core.editor.chrome;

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
import haxeon.ui.widgets.layout.Box;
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
  final onClick:() -> Void;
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
  public static inline final STATE_KEY:String = "ribbon";

  public private(set) var activeTabId:String = "";
  public private(set) var collapsed:Bool = false;
  @:unobservable public var onPersist:Null<() -> Void> = null;

  public function new() {}

  public function attach(store:SettingsStore):Void {
    load(store.getState(STATE_KEY));
    onPersist = () -> store.setState(STATE_KEY, toState());
  }

  public function resolveTab(tabs:Array<RibbonTab>):RibbonTab {
    for (tab in tabs) {
      if (tab.id == activeTabId) return tab;
    }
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
      JsonField("tab", JsonValue.Text(activeTabId)),
      JsonField("collapsed", JsonValue.Bool(collapsed))
    ]));

  public function load(state:Null<JsonValue>):Void {
    final fields = state?.asObject();
    if (fields == null) return;
    final savedTab = fields.string("tab");
    if (savedTab != null) activeTabId = savedTab;
    final savedCollapsed = fields.bool("collapsed");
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
      invalidate:() -> Void):View {
    final activeTab = model.resolveTab(tabs);
    final collapsed = model.collapsed;
    final tabBtnStyle = LayoutStyle();
    tabBtnStyle.padding = Insets(8.0, 4.0, 8.0, 4.0);
    final items:Array<Keyed> = [];
    for (tab in tabs) {
      final id = tab.id;
      final selected = id == activeTab.id && !collapsed;
      items.push(Keyed("tab-" + id, Button(tab.label, tabBtnStyle, () -> {
        model.selectTab(id);
        invalidate();
      }, null, ButtonVariant.Navigation, selected, [app.core.ui.EditorStyles.ToolbarButton], null, null, null, null,
        null,
        null,
        null, selected ? "Click to collapse ribbon" : "Show " + tab.label + " tools")));
    }
    final rowStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 2.0
    };
    return Row(items, rowStyle);
  }

  /** Collapse/expand chevron button for the right side of the header bar. */
  public static function collapseButton(model:RibbonModel, invalidate:() -> Void):View {
    final collapsed = model.collapsed;
    final style = LayoutStyle();
    style.padding = Insets(4.0, 4.0, 4.0, 4.0);
    return Button("", style, () -> {
      model.toggleCollapsed();
      invalidate();
    }, null, ButtonVariant.Navigation, null, [app.core.ui.EditorStyles.ToolbarButton],
      collapsed ? IconName.ChevronDown : IconName.ChevronUp, null, null, null, null, null, haxeon.ui.Length.px(12.0),
      collapsed ? "Expand ribbon" : "Collapse ribbon");
  }

  /** Single-row active tool strip (36px), rendered below the header bar when expanded. */
  public static function toolStrip(model:RibbonModel,
      tabs:Array<RibbonTab>,
      tokens:ThemeTokens,
      invalidate:() -> Void):View {
    final activeTab = model.resolveTab(tabs);
    final toolBarStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 2.0,
      rowGap = 4.0,
      padding = Insets(6.0, 4.0, 6.0, 4.0),
      background = tokens.surfaceRaised
    };

    final toolBtnStyle = LayoutStyle {padding = Insets(5.0, 4.0, 5.0, 4.0), childGap = 4.0};

    final toolItems:Array<Keyed> = [];
    for (gi in 0...activeTab.groups.length) {
      final group = activeTab.groups[gi];
      if (group.items.length == 0) continue;
      if (toolItems.length > 0) {
        toolItems.push(Keyed("div-" + gi, Box(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0),
          tokens.border)));
      }
      for (item in group.items) {
        final action = item.onClick;
        toolItems.push(Keyed(item.id, Button(item.label, toolBtnStyle, () -> {
          action();
          invalidate();
        }, null, ButtonVariant.Navigation, item.active, [app.core.ui.EditorStyles.ToolbarButton], item.icon, null, null,
          null,
          null, null, haxeon.ui.Length.px(14.0), item.hint)));
      }
    }
    return Row(toolItems, toolBarStyle);
  }
}
