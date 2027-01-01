package app.core.ui;

import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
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
import haxeon.ui.widgets.controls.CountBadge;
import haxeon.ui.widgets.controls.IconButton;
import haxeon.ui.widgets.layout.Box;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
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
 * Shared studio-grade dock panel primitives layered on `ThemeTokens` and `EditorStyles`:
 * - `collapsibleSection`: tinted `surfaceSunken` chevron bar with optional count pill (zero ASCII `- `/`+ ` prefixes).
 * - `sectionBar`: matching non-collapsible section bar for static tool groups.
 * - `toolGrid`: uniform equal-column flex grid so tool tiles align vertically across every row.
 * - `entityListRow`: full-width selectable list row with leading icon, title, right-aligned detail, and optional trailing delete button.
 */
class StudioPanel {
  static final SectionTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0), Length.px(0.8)),
    TextStyleOverride.paragraph(TextWrap.None));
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
    final accessible = count == null ? title : title + " (" + count + ")";
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 6.0,
      clipHorizontal = true
    };
    final labelRow = Row([
      Keyed("text", Text(title, LayoutStyle {width = LayoutAxis.grow()}, tokens.textSecondary, SectionTextStyle,
        TextRole.Caption))
    ].concat(count == null ? [] : [Keyed("count", CountBadge(count))]), LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    });
    return Button(accessible, style, onToggle, true, ButtonVariant.Navigation,
      classes: [EditorStyles.SectionHeader],
      leadingIcon: expanded ? IconName.ChevronDown : IconName.ChevronRight,
      labelView: labelRow,
      iconSize: Length.px(12.0),
      accessibilityLabel: accessible);
  }

  /** Static (non-collapsible) section bar visually matching `collapsibleSection`. */
  public static function sectionBar(title:String, tokens:ThemeTokens, ?count:Int, ?topSpace:Float):View {
    final items:Array<Keyed> = [
      Keyed("text", Text(title, LayoutStyle {width = LayoutAxis.grow()}, tokens.textSecondary, SectionTextStyle,
        TextRole.Caption))
    ];
    if (count != null) items.push(Keyed("count", CountBadge(count)));
    final bar = Row(items, LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fixed(24.0),
      padding = Insets(8.0, 0.0, 6.0, 0.0),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(4.0)
    });
    if (topSpace == null || topSpace <= 0.0) return bar;
    return Column([
      Keyed("gap", Spacer(LayoutAxis.stretch(), LayoutAxis.fixed(topSpace))),
      Keyed("bar", bar)
    ], LayoutStyle {width = LayoutAxis.stretch()});
  }

  /**
   * Single-node 1 px bordered studio card for dock inspector sections, machine axes, and mission details.
   * Styled via `EditorStyles.StudioCard` / `StudioCardSelected` so borders and fills stay crisp in both themes
   * without nested wrapper nodes.
   */
  public static function card(rows:Array<Keyed>, ?padding:Insets, childGap:Float = 6.0,
      selected:Bool = false):View {
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = padding ?? Insets(10.0, 8.0, 10.0, 8.0),
      childGap
    };
    return Column(rows, style,
      classes: selected ? [EditorStyles.StudioCard, EditorStyles.StudioCardSelected] : [EditorStyles.StudioCard]);
  }

  /** Compact status / metadata pill with a 6 px accent dot and 11 px caption text. */
  public static function badge(label:String, accentTint:Color, tokens:ThemeTokens):View {
    return Row([
      Keyed("dot", Box(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0), accentTint, 3.0)),
      Keyed("text", Text(label, null, tokens.textPrimary, TextStyleOverride.text(Length.px(11.0))))
    ], LayoutStyle {
      width = LayoutAxis.fit(),
      height = LayoutAxis.fit(),
      padding = Insets(5.0, 2.0, 5.0, 2.0),
      childGap = 4.0,
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  /**
   * Equal-column tool grid using `LayoutAxis.grow(0, 0, 1, 0)` (zero flex-basis) so sibling cells share each row
   * mathematically equally regardless of label length, while still shrinking gracefully with ellipsis on narrow docks.
   * When `stretchLast` is true and a 2-column grid has an odd trailing item, that item spans the full row width.
   */
  public static function toolGrid(keyPrefix:String, items:Array<Keyed>, columns:Int = 2,
      gap:Float = 4.0, stretchLast:Bool = true):View {
    final cols = columns < 1 ? 1 : columns;
    final rows:Array<Keyed> = [];
    final spanLast = stretchLast && cols == 2 && items.length > 1 && items.length % 2 == 1;
    var rowIndex = 0;
    var index = 0;
    while (index < items.length) {
      final remaining = items.length - index;
      final fullRow = spanLast && remaining == 1;
      final rowCols = fullRow ? 1 : cols;
      final cells:Array<Keyed> = [];
      for (col in 0...rowCols) {
        if (index < items.length) {
          final item = items[index];
          cells.push(Keyed(item.key.rawValue, Row([item], LayoutStyle {
            width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0),
            childAlignY = LayoutAlignmentY.Center,
            clipHorizontal = true
          })));
          index++;
        } else {
          cells.push(Keyed(keyPrefix + "-pad-" + rowIndex + "-" + col,
            Spacer(LayoutAxis.grow(0.0, 0.0, 1.0, 0.0), LayoutAxis.fixed(0.0))));
        }
      }
      rows.push(Keyed(keyPrefix + "-r" + rowIndex, Row(cells, LayoutStyle {
        width = LayoutAxis.stretch(),
        childGap = gap,
        childAlignY = LayoutAlignmentY.Center
      })));
      rowIndex++;
    }
    return Column(rows, LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = gap
    });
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
