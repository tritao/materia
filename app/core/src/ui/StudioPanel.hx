package app.core.ui;

import haxeon.ui.Color;
import haxeon.ui.GridItem.GridPlacement;
import haxeon.ui.GridTemplate;
import haxeon.ui.GridTemplate.GridTrack;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.TextRole;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Icon;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.IconButton;
import haxeon.ui.widgets.controls.SectionHeader;
import haxeon.ui.widgets.controls.StatusBadge;
import haxeon.ui.widgets.layout.Card;
import haxeon.ui.widgets.layout.Grid;
import haxeon.ui.widgets.layout.GridCell;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** Options controlling visual state, accessibility, and tooltip for `StudioPanel.toolTile`. */
struct ToolTileOptions {
  public final enabled:Bool = true;
  public final selected:Bool = false;
  public final variant:ButtonVariant = ButtonVariant.Secondary;
  public final danger:Bool = false;
  public final accessibilityLabel:Null<String> = null;
  public final tooltip:Null<String> = null;
}

/** Optional selection, muted styling, accessibility, and trailing delete button for `StudioPanel.entityListRow`. */
typedef EntityListRowOptions = {
  @:optional final selected:Bool;
  @:optional final muted:Bool;
  @:optional final accessibilityLabel:String;
  @:optional final trailingDelete:() -> Void;
  @:optional final deleteLabel:String;
}

/**
 * Shared studio-grade dock panel primitives backed by native `haxeon.ui` widgets (`SectionHeader`, `Card`,
 * `StatusBadge`, `Grid` / `GridCell`):
 * - `collapsibleSection`: tinted chevron bar with optional count pill (zero ASCII `- `/`+ ` prefixes).
 * - `sectionBar`: matching non-collapsible section bar for static tool groups.
 * - `card`: single-node 1 px bordered vertical container with optional accent-selected state.
 * - `badge`: compact neutral pill with colored status dot.
 * - `toolGrid`: uniform equal-column native `Grid` so tool tiles align vertically across every row.
 * - `entityListRow`: full-width selectable list row with leading icon, title, right-aligned detail, and optional trailing delete button.
 */
class StudioPanel {
  static final DetailTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.5)),
    TextStyleOverride.paragraph(TextWrap.None));
  static final TitleTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
    TextStyleOverride.paragraph(TextWrap.None));
  static final TileIconSize = Length.px(14.0);

  /** Full-width style for a button filling a `toolGrid` cell. */
  public static function tileStyle():LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0),
      childGap = 4.0,
      clipHorizontal = true
    };
  }

  /**
   * Tinted collapsible section bar matching `PropertyInspector.SectionHeaderClass`, using real chevron icons
   * and an optional trailing `CountBadge` pill. Zero ASCII `- ` / `+ ` prefixes.
   */
  public static function collapsibleSection(title:String, expanded:Bool, tokens:ThemeTokens, onToggle:() -> Void,
      ?count:Int):View {
    return SectionHeader(title, expanded, onToggle, count:);
  }

  /** Static (non-collapsible) section bar visually matching `collapsibleSection`. */
  public static function sectionBar(title:String, tokens:ThemeTokens, ?count:Int, ?topSpace:Float):View {
    return SectionHeader(title, count:, topSpace: topSpace ?? 0.0);
  }

  /**
   * Single-node 1 px bordered studio card for dock inspector sections, machine axes, and mission details.
   * Styled by `haxeon.ui.widgets.layout.Card` theme rules so borders and fills stay crisp in both themes
   * without nested wrapper nodes.
   */
  public static function card(rows:Array<Keyed>, ?padding:Insets, childGap:Float = 6.0,
      selected:Bool = false):View {
    return Card(rows, padding, childGap, selected);
  }

  /** Compact status / metadata pill with a 6 px accent dot and 11 px caption text. */
  public static function badge(label:String, accentTint:Color, tokens:ThemeTokens):View {
    return StatusBadge.dot(label, accentTint);
  }

  /**
   * Equal-column tool grid backed by `haxeon.ui.widgets.layout.Grid` using `GridTrack.fraction(1, 0)` tracks so
   * sibling cells share each row equally regardless of label length, while still shrinking gracefully with ellipsis
   * on narrow docks. When `stretchLast` is true and a 2-column grid has an odd trailing item, that item spans both
   * columns via `GridCell`.
   */
  public static function toolGrid(keyPrefix:String, items:Array<Keyed>, columns:Int = 2,
      gap:Float = 4.0, stretchLast:Bool = true):View {
    final cols = columns < 1 ? 1 : columns;
    final spanLast = stretchLast && cols == 2 && items.length > 1 && items.length % 2 == 1;
    final tracks = [for (_ in 0...cols) GridTrack.fraction(1.0, 0.0)];
    final cellStyle = LayoutStyle {
      width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      clipHorizontal = true
    };
    final cells:Array<Keyed> = [];
    for (index in 0...items.length) {
      final item = items[index];
      final column = spanLast && index == items.length - 1 ? GridPlacement.at(0, cols) : null;
      cells.push(Keyed(item.key.rawValue, GridCell(item.view.view, column:, style: cellStyle)));
    }
    return Grid(cells, GridTemplate.of(tracks), LayoutStyle {
      width = LayoutAxis.stretch(),
      columnGap = gap,
      rowGap = gap
    }, styleId: keyPrefix);
  }

  /** Icon + label tool button sized for `toolGrid` cells, with tooltip support. */
  public static function toolTile(label:String, icon:IconName, onClick:() -> Void, ?options:ToolTileOptions):View {
    final opts = options ?? ToolTileOptions();
    final variant = opts.variant;
    final cls = if (variant == ButtonVariant.Primary) []
      else if (opts.danger) [EditorStyles.ToolTileDanger]
      else [EditorStyles.ToolTile];
    final style = tileStyle();
    if (variant == ButtonVariant.Primary) {
      style.height = LayoutAxis.fixed(28.0);
      style.padding = Insets(6.0, 0.0, 6.0, 0.0);
    }
    final btn = Button(label, style, onClick, opts.enabled, variant, opts.selected, cls, leadingIcon: icon,
      ellipsizeLabel: true, iconSize: TileIconSize, accessibilityLabel: opts.accessibilityLabel);
    final tooltip = opts.tooltip;
    if (tooltip == null || tooltip == "") return btn;
    return Tooltip(btn, Text(tooltip), placement: TooltipPlacement.Below, fillAnchor: true);
  }

  /**
   * Full-width selectable entity list row: leading type icon, human-readable title, right-aligned muted value/detail,
   * and an optional trailing inline action icon button (e.g. Delete on the selected row).
   */
  public static function entityListRow(icon:IconName, title:String, detail:String, tokens:ThemeTokens,
      onSelect:() -> Void, ?options:EntityListRowOptions):View {
    final selected = options?.selected == true;
    final muted = options?.muted == true;
    final accessibilityLabel = options?.accessibilityLabel ?? title;
    final trailingDelete = options?.trailingDelete;
    final deleteLabel = options?.deleteLabel;
    final iconColor = selected ? tokens.accent : tokens.textSecondary;
    final titleColor = if (muted && !selected) tokens.textSecondary else tokens.textPrimary;
    final titleStyle = TextStyleOverride.combine(TitleTextStyle, TextStyleOverride.foreground(titleColor));
    final titleBox = Row([Keyed("title", MiddleEllipsisText(title, false, titleStyle))], LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      clipHorizontal = true
    });
    final contentItems:Array<Keyed> = [Keyed("title-box", titleBox)];
    if (detail != "") {
      final detailColor = selected ? tokens.textPrimary : tokens.textSecondary;
      contentItems.push(Keyed("detail",
        Text(detail, LayoutStyle {width = LayoutAxis.fit()}, detailColor, DetailTextStyle,
        TextRole.Caption)));
    }
    final content = Row(contentItems, LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 3.0,
      childAlignY = LayoutAlignmentY.Center
    });
    final rowBtn = Button(accessibilityLabel, LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0,
      clipHorizontal = true
    }, onSelect, true, ButtonVariant.Navigation, selected,
      classes: [EditorStyles.EntityRow],
      leadingView: Icon(icon, Length.px(12.0), iconColor),
      labelView: content,
      accessibilityLabel:);
    if (trailingDelete == null) return rowBtn;
    final delLabel = deleteLabel ?? ("Delete " + title);
    final delBtn = IconButton(IconName.Trash, delLabel, trailingDelete, LayoutStyle {
      width = LayoutAxis.fixed(18.0),
      height = LayoutAxis.fixed(18.0)
    });
    return Row([
      Keyed("select", rowBtn),
      Keyed("delete", Tooltip(delBtn, Text(delLabel), placement: TooltipPlacement.Above))
    ], LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 1.0,
      childAlignY = LayoutAlignmentY.Center
    });
  }
}
