package app.editor.chrome;

import app.editor.chrome.ExampleBrowser.ExampleFamily;
import haxeon.ui.Length;
import haxeon.ui.widgets.controls.SearchField;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.project.ExampleLoadController;
import app.project.TabSessionController;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Icon;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.controls.Spinner;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;

/** Start page dock panel: new document shortcuts, recent files, and bundled examples. */
class StartPanel {
  /** The width of a card with a picture: an example or a recent file. */
  static inline final CARD_WIDTH:Float = 250.0;

  /** The width of a card that starts something new, where the pane has room for it. */
  static inline final ACTION_CARD_WIDTH:Float = 210.0;

  /** The least width of such a card, which its button still fits: narrower panes put fewer cards on a row. */
  static inline final MIN_ACTION_CARD_WIDTH:Float = 150.0;

  /** The space between cards. */
  static inline final CARD_GAP:Float = 10.0;

  /** Opening is allowed only while nothing loads and the document is not blocked. */
  public static function build(app:ReferenceEditorApp, _context:BuildContext, width:Float = 1000.0):View {
    final tokens = app.appearance.theme.tokens;
    final interactive = app.startLoading == null && !app.documents.blocked();
    final rows:Array<Keyed> = [Keyed("title",
      Text("Start", null, tokens.textPrimary, TextStyleOverride.text(Length.px(22.0))))];
    final loading = app.startLoading;
    if (loading != null) rows.push(Keyed("loading", loadingRow(app, loading)));
    else if (app.startFailure != null) {
      rows.push(Keyed("failure",
        Text(app.startFailure, null, tokens.danger, TextStyleOverride.text(Length.px(13.0)))));
    }

    final contentWidth = Math.max(1.0, width - 48.0);
    final cardWidth = Math.min(CARD_WIDTH, contentWidth);
    // Four, two or one on a row, so that no card is left alone under three others.
    final actionColumns = if (actionCardsFit(4, contentWidth)) 4 else if (actionCardsFit(2, contentWidth)) 2 else 1;
    var actionWidth = Math.min(ACTION_CARD_WIDTH,
      Math.floor((contentWidth - CARD_GAP * (actionColumns - 1)) / actionColumns));
    rows.push(Keyed("new-heading", EditorStyles.sectionHeading("NEW FILE", tokens)));
    final shortcuts = [
      commandCard("empty", "editor.new", "Empty scene", IconName.NewFile, ["Start with a blank scene"], app,
        actionWidth),
      commandCard("part", "editor.new-part", "New part", IconName.Cube, ["Sketch and pad a solid"], app,
        actionWidth),
      commandCard("open", "editor.open", "Open file...", IconName.FolderOpen, ["Open a saved scene or project"], app,
        actionWidth)
    ];
    #if wasm
    shortcuts.push(commandCard("open-folder", "editor.open-folder", "Open folder...", IconName.FolderOpen,
      ["Open a design with the files it uses"], app, actionWidth));
    #else
    shortcuts.push(Keyed("new-project", card(app, {
      title: "New project...",
      icon: IconName.NewFile,
      lines: ["Start from an HXON design"],
      enabled: interactive && app.files != null && !app.simulation.isActive(),
      onClick: () -> TabSessionController.requestNewProject(app),
      width: actionWidth
    })));
    #end
    rows.push(Keyed("new", cardGrid(shortcuts, actionColumns)));
    rows.push(Keyed("buildings", buildingRow(app, interactive)));

    #if !wasm
    final canCreate = interactive && app.files != null && !app.simulation.isActive();
    rows.push(Keyed("templates-heading", EditorStyles.sectionHeading("NEW PROJECT FROM TEMPLATE", tokens)));
    rows.push(Keyed("templates", cardRow([
      Keyed("building", card(app, {
        title: "Building",
        icon: IconName.Building,
        lines: ["Empty ground floor"],
        enabled: canCreate,
        onClick: () -> TabSessionController.requestProjectTemplate(app, Building, "Building"),
        width: actionWidth
      })),
      Keyed("assembly", card(app, {
        title: "Assembly",
        icon: IconName.Hierarchy,
        lines: ["Motor and mounting plate"],
        enabled: canCreate,
        onClick: () -> TabSessionController.requestProjectTemplate(app, Assembly, "Assembly"),
        width: actionWidth
      })),
      Keyed("part", card(app, {
        title: "Part",
        icon: IconName.Cube,
        lines: ["Pivot lug with editable sketch"],
        enabled: canCreate,
        onClick: () -> TabSessionController.requestProjectTemplate(app, Part, "Part"),
        width: actionWidth
      }))
    ])));
    #end

    rows.push(Keyed("recent-heading", EditorStyles.sectionHeading("RECENT FILES", tokens)));
    final recentCards:Array<Keyed> = [];
    final recent = recentFiles(app);
    for (path in recent) {
      recentCards.push(Keyed("recent:" + path, recentCard(app, path, cardWidth, interactive)));
    }
    rows.push(Keyed("recent",
      recentCards.length == 0 ? Text("Files you open or save appear here.",
      null,
      tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0))) : cardRow(recentCards)));

    final browser = app.startExamples;
    final available = ExampleCatalog.available();
    final families = browser.filtered(available);
    var count = 0;
    for (family in families) count += family.examples.length;
    rows.push(Keyed("examples-heading", inlineRow([
      Keyed("heading", EditorStyles.sectionHeading("EXAMPLES", tokens)),
      Keyed("count", Text(count + (count == 1 ? " example" : " examples"), null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0))))
    ])));
    rows.push(Keyed("search", SearchField(browser.query, value -> {
      browser.search(value);
      app.invalidateView();
    }, null, "Search examples...")));
    final filters:Array<Keyed> = [];
    for (category in ExampleBrowser.categories) {
      final chosenCategory = category;
      final button = Button(category, null, () -> {
        browser.selectCategory(chosenCategory);
        app.invalidateView();
      }, null, browser.category == category ? ButtonVariant.Primary : ButtonVariant.Secondary,
        browser.category == category);
      filters.push(Keyed(category, button));
    }
    rows.push(Keyed("categories", cardRow(filters)));
    final columns = Math.max(1.0, Math.floor((contentWidth + CARD_GAP) / (CARD_WIDTH + CARD_GAP))).toInt();
    final allFamilies = ExampleBrowser.families(available);
    for (category in ExampleBrowser.categories) {
      if (category == "All") continue;
      final categoryFamilies = [for (family in families) if (family.category == category) family];
      if (categoryFamilies.length == 0) continue;
      if (browser.category == "All") {
        rows.push(Keyed("category-heading:" + category,
          Text(category, null, tokens.textPrimary, TextStyleOverride.text(Length.px(18.0)))));
      }
      final singles:Array<Keyed> = [];
      final groupedFamilies:Array<ExampleFamily> = [];
      for (family in categoryFamilies) {
        var grouped = false;
        for (original in allFamilies) {
          if (original.id == family.id) grouped = original.examples.length > 1;
        }
        if (grouped) {
          groupedFamilies.push(family);
        }
        else {
          var entry = family.examples[0];
          singles.push(Keyed(entry.id, exampleCard(app, family, entry, cardWidth, false, interactive)));
        }
      }
      if (singles.length > 0) {
        rows.push(Keyed("singles:" + category,
          cardGrid(singles, columns)));
      }
      for (family in groupedFamilies) {
        rows.push(Keyed("family-heading:" + family.id,
          Text(family.title, null, tokens.textSecondary, TextStyleOverride.text(Length.px(14.0)))));
        final variants = [for (entry in family.examples) Keyed(entry.id,
          exampleCard(app, family, entry, cardWidth, true, interactive))];
        rows.push(Keyed("family:" + family.id, cardGrid(variants, columns)));
      }
    }
    if (count == 0) {
      rows.push(Keyed("empty",
        Text(available.length == 0
        ? "No bundled examples were found next to this build." : "No examples match. Try another search or category.",
        null,
        tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
      if (available.length > 0) {
        rows.push(Keyed("clear", Button("Clear filters", null, () -> {
          browser.search("");
          browser.selectCategory("All");
          app.invalidateView();
        })));
      }
    }

    final showAtStartup = app.preferences.showStartPage;
    rows.push(Keyed("startup", Checkbox("Show this page at startup", showAtStartup, value -> {
      app.preferences.setShowStartPage(value);
      app.invalidateView();
    })));

    final content = Column(rows, contentStyle(app));
    final scrollStyle = EditorStyles.fillStyle();
    scrollStyle.background = tokens.surface;
    return ScrollView(content, scrollStyle);
  }

  /** Whether `count` new-file cards fit side by side in `width`. */
  static function actionCardsFit(count:Int, width:Float):Bool
    return width >= count * MIN_ACTION_CARD_WIDTH + (count - 1) * CARD_GAP;

  /** Untitled buildings, on one line where it fits to keep the first examples in view. Saving one asks where to put it. */
  static function buildingRow(app:ReferenceEditorApp, enabled:Bool):View {
    final items = [Keyed("heading", EditorStyles.sectionHeading("NEW BUILDING", app.appearance.theme.tokens))];
    for (name in ["Empty", "House", "Apartment"]) {
      final template = name;
      items.push(Keyed(template, Button(template, null, () -> TabSessionController.requestRunInTab(app, () -> {
        app.session.newBuilding(template);
        app.workspace.close("start");
      }), enabled, ButtonVariant.Secondary, null, null, IconName.Building)));
    }
    return inlineRow(items);
  }

  /** A section heading with its content beside it, continued below where the pane is too narrow. */
  static function inlineRow(items:Array<Keyed>):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap,
      childGap = CARD_GAP,
      rowGap = CARD_GAP
    };
    return Row(items, style);
  }

  /** The first few recent files that still exist. */
  static function recentFiles(app:ReferenceEditorApp):Array<String> {
    final result:Array<String> = [];
    for (path in app.preferences.recent) {
      if (!app.preferences.recentExists(path)) continue;
      if (result.length >= 3) break;
      result.push(path);
    }
    return result;
  }

  static function exampleBadge(entry:ExampleEntry):String {
    #if wasm
    if (entry.tag == "Editable project") return "Project example";
    #end
    return entry.tag;
  }

  /** One semantic button covers the preview, title and description. */
  static function exampleCard(app:ReferenceEditorApp,
      family:ExampleFamily,
      entry:ExampleEntry,
      width:Float,
      variant:Bool,
      enabled:Bool):View {
    final tokens = app.appearance.theme.tokens;
    final title = variant ? ExampleBrowser.variantTitle(entry) : entry.title;
    var details = [Keyed("title",
      Text(title, null, tokens.textPrimary, TextStyleOverride.text(Length.px(14.0))))];
    details = details.concat(description(app, entry.description, exampleBadge(entry)));
    final actionLabel = switch (entry.kind) {
      case Project(_) | DocumentProject(_):
        "Open project";
      case DesignFile(_):
        "Open building";
      case Script(_) | WorkerRackToTable | WorkerGallery:
        "Open example";
    };
    final actionStyle = LayoutStyle {childAlignY = LayoutAlignmentY.Center, childGap = 4.0};
    details.push(Keyed("open-label",
      Row([
        Keyed("label", Text(actionLabel, null, tokens.accent, TextStyleOverride.text(Length.px(12.0)))),
        Keyed("icon", Icon(IconName.ArrowRight, Length.px(12.0), tokens.accent))
      ],
      actionStyle)));
    return pictureCard(title,
      StartExamplePreview.build(family, entry, tokens.accent, tokens.border, width, app.thumbnails),
      details,
      width,
      enabled,
      () -> ExampleLoadController.requestExample(app, entry),
      "Open " + entry.title);
  }

  /** A recent file: with its picture when saving it left one, otherwise a plain card. */
  static function recentCard(app:ReferenceEditorApp, path:String, width:Float, enabled:Bool):View {
    final name = std.fs.Path.of(path).name();
    final parent = std.fs.Path.of(path).parent();
    final lines = [shorten(parent?.toString() ?? "", 34)];
    var open = () -> app.requestOpenPath(path);
    final image = app.thumbnails.load(path);
    if (image == null) {
      return card(app, {
        title: name,
        icon: IconName.NewFile,
        lines: lines,
        enabled: enabled,
        onClick: open,
        width: width
      });
    }
    final tokens = app.appearance.theme.tokens;
    final title = shorten(name, 28);
    final details = [Keyed("title",
      Text(title, null, tokens.textPrimary, TextStyleOverride.text(Length.px(14.0))))];
    return pictureCard(title,
      StartExamplePreview.framed(image, tokens.border, width),
      details.concat(description(app, lines, null)),
      width,
      enabled,
      open,
      "Open " + name);
  }

  /** One button with `preview` above its padded `details`; `accessibleName` says what it opens. */
  static function pictureCard(title:String,
      preview:View,
      details:Array<Keyed>,
      width:Float,
      enabled:Bool,
      onClick:() -> Void,
      accessibleName:String):View {
    final detailsStyle = LayoutStyle {
      childGap = 4.0,
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      width = LayoutAxis.grow()
    };
    final labelStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()};
    final style = LayoutStyle {
      width = LayoutAxis.fixed(width),
      height = LayoutAxis.fit(),
      padding = Insets(0, 0, 0, 0)
    };
    final button = Button(title, style, onClick, enabled, ButtonVariant.Secondary, null,
      null, null, null, null, null, Column([
        Keyed("preview", preview),
        Keyed("details", Column(details, detailsStyle))
      ],
      labelStyle), null, null, accessibleName);
    return button;
  }

  /** Explicit rows use the dock pane width rather than the scroll content's intrinsic width. */
  static function cardGrid(cards:Array<Keyed>, columns:Int):View {
    final rows:Array<Keyed> = [];
    var index = 0;
    while (index < cards.length) {
      final rowStyle = LayoutStyle {width = LayoutAxis.grow(), childGap = CARD_GAP};
      rows.push(Keyed("row:" + index,
        Row(cards.slice(index, index + columns), rowStyle)));
      index += columns;
    }
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = CARD_GAP};
    return Column(rows, style);
  }

  /** Spinner, current phase and elapsed time for a running build, with a Cancel button. */
  static function loadingRow(app:ReferenceEditorApp, entry:ExampleEntry):View {
    final tokens = app.appearance.theme.tokens;
    final status = ExampleLoadController.loadingStatus(app);
    final text = status
      == null ? "Opening " + entry.title : status.title + " · " + status.phase + " · " + status.elapsedSeconds + " s";
    final rowStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 10.0
    };
    final items:Array<Keyed> = [
      Keyed("spinner", Spinner("Opening " + entry.title)),
      Keyed("text", Text(text, null, tokens.accent, TextStyleOverride.text(Length.px(13.0))))
    ];
    if (status != null) {
      final cancel = Button("Cancel", null, () -> ExampleLoadController.cancelExampleLoad(app), !status.cancelling,
        ButtonVariant.Secondary);
      items.push(Keyed("cancel", cancel));
    }
    return Row(items, rowStyle);
  }

  static function contentStyle(app:ReferenceEditorApp):LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.TopToBottom
    };
    // Tight enough for the first examples to show without scrolling in a 1600 x 1000 window.
    style.childGap = 8.0;
    style.padding = Insets(24.0, 12.0, 24.0, 20.0);
    style.background = app.appearance.theme.tokens.surface;
    return style;
  }

  static function cardRow(cards:Array<Keyed>):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childGap = CARD_GAP,
      rowGap = CARD_GAP
    };
    return Row(cards, style);
  }

  static function cardStyle(app:ReferenceEditorApp, width:Float):LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.fixed(width),
      // As tall as the tallest card beside it, whose description may take a line more.
      height = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap = 4.0,
      padding = Insets(10.0, 8.0, 10.0, 8.0),
      background = app.appearance.theme.tokens.surfaceRaised
    };
    return style;
  }

  static function description(app:ReferenceEditorApp,
      lines:Array<String>, tag:Null<String>):Array<Keyed> {
    final secondary = app.appearance.theme.tokens.textSecondary;
    final result:Array<Keyed> = [for (index in 0...lines.length) Keyed("line:" + index,
      Text(lines[index], null, secondary, TextStyleOverride.text(Length.px(12.0))))];
    if (tag != null) {
      result.push(Keyed("tag",
        Text(tag, null, app.appearance.theme.tokens.accent, TextStyleOverride.text(Length.px(11.0)))));
    }
    return result;
  }

  static function card(app:ReferenceEditorApp, spec:{final title:String;
  final icon:IconName;
  final lines:Array<String>;
  ?tag:String,
    final enabled:Bool;
  final onClick:() -> Void;
  final width:Float;
  }):View {
    final button = Button(shorten(spec.title, 28), null, spec.onClick, spec.enabled, ButtonVariant.Secondary, null,
      null, spec.icon);
    final rows = [Keyed("action", button)].concat(description(app, spec.lines, spec.tag));
    return Column(rows, cardStyle(app, spec.width));
  }

  static function commandCard(key:String,
      commandId:String,
      title:String,
      icon:IconName,
      lines:Array<String>,
      app:ReferenceEditorApp,
      width:Float):Keyed {
    final button = CommandButton(commandId, app.commands, variant: ButtonVariant.Secondary, displayLabel: title,
      leadingIcon: icon);
    final rows = [Keyed("action", button)].concat(description(app, lines, null));
    return Keyed(key, Column(rows, cardStyle(app, width)));
  }

  static function exampleIcon(entry:ExampleEntry):IconName return switch (entry.kind) {
    case Project(_) | DocumentProject(_):
      IconName.Cube;
    case DesignFile(_):
      IconName.Building;
    case Script(_) | WorkerRackToTable | WorkerGallery:
      IconName.Radar;
  };

  static function shorten(value:String, maximum:Int):String {
    if (value.codePointCount() <= maximum) return value;
    var start = value.endIndex();
    final begin = value.startIndex();
    var remaining = maximum - 3;
    while (remaining > 0 && begin.isBefore(start)) {
      start = value.indexBefore(start);
      remaining--;
    }
    return "..." + value.slice(start);
  }
}
