package app.core.ui;

import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyEditor;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import std.Observable;

/** Pluggable catalog source rendered inside the generic `CatalogBrowser` dock panel. */
interface CatalogSource {
  public function id():String;
  public function title():String;
  public function isAvailable():Bool return true;
  public function build(context:BuildContext):View;
}

/**
 * Shared domain-free widget primitives for searchable, faceted object and supplier catalog panels.
 */
class CatalogBrowserWidgets {
  /** Default viewport height for scrollable catalog result lists (about five rows). */
  public static inline final DEFAULT_RESULTS_HEIGHT = 200.0;

  public static function stretchStyle():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.stretch();
    return style;
  }

  /** Fills a narrow dock and stops growing in a wide one. */
  public static function fieldStyle():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.grow(0, 360);
    return style;
  }

  /** Standard vertical panel column layout for catalog views. */
  public static function panelStyle():LayoutStyle
    return LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 7};

  /** Full-width button that ellipsizes in narrow docks while keeping the full accessible label. */
  public static function actionButton(label:String,
      escaping onClick:() -> Void,
      enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Secondary,
      selected:Bool = false,
      ?accessibilityLabel:String):Button
    return Button(label, stretchStyle(), onClick, enabled, variant, selected, ellipsizeLabel: true,
      accessibilityLabel:);

  /**
   * Full-width action disabled whenever `reason != null`, explaining the reason on hover/focus.
   * When enabled, hovers reveal the full label if truncated by a narrow dock.
   */
  public static function guardedButton(label:String,
      escaping onClick:() -> Void,
      reason:Null<String>,
      variant:ButtonVariant = ButtonVariant.Secondary,
      ?accessibilityLabel:String):View {
    final button = actionButton(label, onClick, reason == null, variant, false, accessibilityLabel);
    return Tooltip(button, Text(reason ?? accessibilityLabel ?? label), placement: TooltipPlacement.Below,
      fillAnchor: true, onlyWhenTruncated: reason == null);
  }

  /** Singular/plural counter label such as `"1 part"` or `"2 parts"`. */
  public static function counted(count:Int, noun:String):String return '$count $noun' + (count == 1 ? "" : "s");

  /** Text field styled with the inspector input box so empty fields keep their height. */
  public static function inputField(value:String, escaping onChange:(String) -> Void, label:String,
      ?placeholder:String, escaping ?onSubmit:(String) -> Void):TextField
    return TextField(value, onChange, fieldStyle(), label, placeholder:, classes: [PropertyEditor.InputClass],
      onSubmit:);

  /** Wrapping secondary or status text inside a catalog panel. */
  public static function note(text:String, color:Color, size:Float = 12):Text
    return Text(text, stretchStyle(), color, TextStyleOverride.combine(TextStyleOverride.text(Length.px(size)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));

  /** Full-width search input for filtering catalog entries. */
  public static function searchField(query:String, escaping onChange:(String) -> Void,
      placeholder:String = "Search…"):SearchField
    return SearchField(query, onChange, null, placeholder);

  /** Full-width facet dropdown (series, category, kind). */
  public static function facetSelect(options:Array<SelectOption<String>>, selected:String,
      escaping onChange:(String) -> Void, label:String):Select<String> {
    final style = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    return Select<String>(options, selected, onChange, style, true, label);
  }

  /** Bounded scrollable list of catalog result rows. */
  public static function resultsList(rows:Array<Keyed>, maxHeight:Float = DEFAULT_RESULTS_HEIGHT):ScrollView {
    final listStyle = stretchStyle();
    listStyle.childGap = 4;
    final listViewport = stretchStyle();
    listViewport.height = LayoutAxis.fixed(Math.min(maxHeight, rows.length * 40));
    return ScrollView(Column(rows, listStyle), listViewport);
  }
}

/**
 * Generic multi-source object and supplier catalog browser host.
 * Domain extensions register `CatalogSource` instances instead of owning standalone browser docks.
 */
class CatalogBrowser implements Observable {
  final sources:Array<CatalogSource> = [];
  public var activeSourceId:String = "";

  public function new() {}

  /** Register a catalog source (replacing any existing source with the same id). */
  public function register(source:CatalogSource):Void {
    final id = source.id();
    for (i in 0...sources.length) {
      if (sources[i].id() == id) {
        sources[i] = source;
        return;
      }
    }
    sources.push(source);
    if (activeSourceId == "") activeSourceId = id;
  }

  /** All registered catalog sources in registration order. */
  public function all():Array<CatalogSource> return sources.copy();

  /** Look up a registered catalog source by id, or null if absent. */
  public function source(id:String):Null<CatalogSource> {
    for (entry in sources) {
      if (entry.id() == id) return entry;
    }
    return null;
  }

  /** Activate the catalog source with `id`, returning true when found. */
  public function select(id:String):Bool {
    if (source(id) == null) return false;
    activeSourceId = id;
    return true;
  }

  /** Currently available catalog sources in registration order. */
  public function available():Array<CatalogSource> return [for (entry in sources) if (entry.isAvailable()) entry];

  /** Currently selected available catalog source, defaulting to the first available source. */
  public function active():Null<CatalogSource> {
    final visible = available();
    if (visible.length == 0) return null;
    for (entry in visible) {
      if (entry.id() == activeSourceId) return entry;
    }
    return visible[0];
  }

  /** Render the active catalog source, with a source switcher when multiple sources are available. */
  public function build(context:BuildContext, ?onSwitch:() -> Void):View {
    final visible = available();
    final current = active();
    if (current == null) {
      return Column([
        Keyed("empty", CatalogBrowserWidgets.note("No catalog sources registered.", context.theme.tokens.textSecondary))
      ], CatalogBrowserWidgets.panelStyle());
    }
    if (visible.length <= 1) return current.build(context);
    final options = [for (entry in visible) SelectOption<String>(entry.id(), entry.title(), entry.id())];
    final rows:Array<Keyed> = [Keyed("catalog-source", CatalogBrowserWidgets.facetSelect(options, current.id(), id -> {
      activeSourceId = id;
      if (onSwitch != null) onSwitch();
    }, "Catalog source")),
      Keyed("catalog-body:" + current.id(), current.build(context))];
    final style = CatalogBrowserWidgets.stretchStyle();
    style.height = LayoutAxis.grow();
    return Column(rows, style);
  }
}
