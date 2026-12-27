package app.editor.chrome;

import app.editor.chrome.ExampleBrowser.ExampleFamily;
import haxeon.ui.Length;
import haxeon.ui.widgets.controls.SearchField;

import app.Main.ReferenceEditorApp;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.project.ExampleLoadController;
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
    var tokens = app.appearance.theme.tokens;
    var interactive = app.startLoading == null && !app.documents.blocked();
    var rows:Array<Keyed> = [new Keyed("title",
      new Text("Start", null, tokens.textPrimary, TextStyleOverride.text(Length.px(22.0))))];
    var loading = app.startLoading;
    if (loading != null) rows.push(new Keyed("loading", loadingRow(app, loading)));
    else if (app.startFailure != null) {
      rows.push(new Keyed("failure",
        new Text(app.startFailure, null, tokens.danger, TextStyleOverride.text(Length.px(13.0)))));
    }

    var contentWidth = Math.max(1.0, width - 48.0);
    var cardWidth = Math.min(CARD_WIDTH, contentWidth);
    // Four, two or one on a row, so that no card is left alone under three others.
    var actionColumns = actionCardsFit(4, contentWidth) ? 4 : actionCardsFit(2, contentWidth) ? 2 : 1;
    var actionWidth = Math.min(ACTION_CARD_WIDTH,
      Math.floor((contentWidth - CARD_GAP * (actionColumns - 1)) / actionColumns));
    rows.push(new Keyed("new-heading", app.sectionHeading("NEW FILE")));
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
    shortcuts.push(new Keyed("new-project", card(app, "New project...", IconName.NewFile,
      ["Start from an HXON design"], null, interactive && app.files != null && !app.simulation.isActive(),
      app.requestNewProject, actionWidth)));
    #end
    rows.push(new Keyed("new", cardGrid(shortcuts, actionColumns)));
    rows.push(new Keyed("buildings", buildingRow(app, interactive)));

    #if !wasm
    final canCreate = interactive && app.files != null && !app.simulation.isActive();
    rows.push(new Keyed("templates-heading", app.sectionHeading("NEW PROJECT FROM TEMPLATE")));
    rows.push(new Keyed("templates", cardRow([
      new Keyed("building", card(app, "Building", IconName.Building, ["Empty ground floor"], null,
        canCreate, () -> app.requestProjectTemplate(Building, "Building"), actionWidth)),
      new Keyed("assembly", card(app, "Assembly", IconName.Hierarchy, ["Motor and mounting plate"], null,
        canCreate, () -> app.requestProjectTemplate(Assembly, "Assembly"), actionWidth)),
      new Keyed("part", card(app, "Part", IconName.Cube, ["Pivot lug with editable sketch"], null,
        canCreate, () -> app.requestProjectTemplate(Part, "Part"), actionWidth))
    ])));
    #end

    rows.push(new Keyed("recent-heading", app.sectionHeading("RECENT FILES")));
    var recentCards:Array<Keyed> = [];
    var recent = recentFiles(app);
    for (path in recent) {
      recentCards.push(new Keyed("recent:" + path, recentCard(app, path, cardWidth, interactive)));
    }
    rows.push(new Keyed("recent",
      recentCards.length == 0 ? new Text("Files you open or save appear here.",
      null,
      tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0))) : cardRow(recentCards)));

    var browser = app.startExamples;
    var available = ExampleCatalog.available();
    var families = browser.filtered(available);
    var count = 0;
    for (family in families) count += family.examples.length;
    rows.push(new Keyed("examples-heading", inlineRow([
      new Keyed("heading", app.sectionHeading("EXAMPLES")),
      new Keyed("count", new Text(count + (count == 1 ? " example" : " examples"), null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0))))
    ])));
    rows.push(new Keyed("search", new SearchField(browser.query, value -> {
      browser.search(value);
      app.invalidateView();
    }, null, "Search examples...")));
    var filters:Array<Keyed> = [];
    for (category in ExampleBrowser.categories) {
      var chosenCategory = category;
      var button = new Button(category, null, () -> {
        browser.selectCategory(chosenCategory);
        app.invalidateView();
      }, null, browser.category == category ? ButtonVariant.Primary : ButtonVariant.Secondary,
        browser.category == category);
      filters.push(new Keyed(category, button));
    }
    rows.push(new Keyed("categories", cardRow(filters)));
    var columns = Math.max(1.0, Math.floor((contentWidth + CARD_GAP) / (CARD_WIDTH + CARD_GAP))).toInt();
    var allFamilies = ExampleBrowser.families(available);
    for (category in ExampleBrowser.categories) {
      if (category == "All") continue;
      var categoryFamilies = [for (family in families) if (family.category == category) family];
      if (categoryFamilies.length == 0) continue;
      if (browser.category == "All") {
        rows.push(new Keyed("category-heading:" + category,
          new Text(category, null, tokens.textPrimary, TextStyleOverride.text(Length.px(18.0)))));
      }
      var singles:Array<Keyed> = [];
      var groupedFamilies:Array<ExampleFamily> = [];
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
          singles.push(new Keyed(entry.id, exampleCard(app, family, entry, cardWidth, false, interactive)));
        }
      }
      if (singles.length > 0) {
        rows.push(new Keyed("singles:" + category,
          cardGrid(singles, columns)));
      }
      for (family in groupedFamilies) {
        rows.push(new Keyed("family-heading:" + family.id,
          new Text(family.title, null, tokens.textSecondary, TextStyleOverride.text(Length.px(14.0)))));
        var variants = [for (entry in family.examples) new Keyed(entry.id,
          exampleCard(app, family, entry, cardWidth, true, interactive))];
        rows.push(new Keyed("family:" + family.id, cardGrid(variants, columns)));
      }
    }
    if (count == 0) {
      rows.push(new Keyed("empty",
        new Text(available.length == 0
        ? "No bundled examples were found next to this build." : "No examples match. Try another search or category.",
        null,
        tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
      if (available.length > 0) {
        rows.push(new Keyed("clear", new Button("Clear filters", null, () -> {
          browser.search("");
          browser.selectCategory("All");
          app.invalidateView();
        })));
      }
    }

    var showAtStartup = app.preferences.showStartPage;
    rows.push(new Keyed("startup", new Checkbox("Show this page at startup", showAtStartup, value -> {
      app.preferences.setShowStartPage(value);
      app.invalidateView();
    })));

    var content = new Column(rows, contentStyle(app));
    var scrollStyle = ReferenceEditorApp.fillStyle();
    scrollStyle.background = tokens.surface;
    return new ScrollView(content, scrollStyle);
  }

  /** Whether `count` new-file cards fit side by side in `width`. */
  static function actionCardsFit(count:Int, width:Float):Bool
    return width >= count * MIN_ACTION_CARD_WIDTH + (count - 1) * CARD_GAP;

  /** Untitled buildings, on one line where it fits to keep the first examples in view. Saving one asks where to put it. */
  static function buildingRow(app:ReferenceEditorApp, enabled:Bool):View {
    final items = [new Keyed("heading", app.sectionHeading("NEW BUILDING"))];
    for (name in ["Empty", "House", "Apartment"]) {
      final template = name;
      items.push(new Keyed(template, new Button(template, null, () -> app.requestRunInTab(() -> {
        app.session.newBuilding(template);
        app.workspace.close("start");
      }), enabled, ButtonVariant.Secondary, null, null, IconName.Building)));
    }
    return inlineRow(items);
  }

  /** A section heading with its content beside it, continued below where the pane is too narrow. */
  static function inlineRow(items:Array<Keyed>):View {
    final style = new LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap,
      childGap = CARD_GAP,
      rowGap = CARD_GAP
    };
    return new Row(items, style);
  }

  /** The first few recent files that still exist. */
  static function recentFiles(app:ReferenceEditorApp):Array<String> {
    var result:Array<String> = [];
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
    var tokens = app.appearance.theme.tokens;
    var title = variant ? ExampleBrowser.variantTitle(entry) : entry.title;
    var details = [new Keyed("title",
      new Text(title, null, tokens.textPrimary, TextStyleOverride.text(Length.px(14.0))))];
    details = details.concat(description(app, entry.description, exampleBadge(entry)));
    var actionLabel = switch (entry.kind) {
      case Project(_) | DocumentProject(_):
        "Open project";
      case DesignFile(_):
        "Open building";
      case Script(_) | WorkerRackToTable | WorkerGallery:
        "Open example";
    };
    var actionStyle = new LayoutStyle {childAlignY = LayoutAlignmentY.Center, childGap = 4.0};
    details.push(new Keyed("open-label",
      new Row([
        new Keyed("label", new Text(actionLabel, null, tokens.accent, TextStyleOverride.text(Length.px(12.0)))),
        new Keyed("icon", new Icon(IconName.ArrowRight, Length.px(12.0), tokens.accent))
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
    var name = std.fs.Path.of(path).name(), parent = std.fs.Path.of(path).parent();
    var lines = [shorten(parent?.toString() ?? "", 34)];
    var open = () -> app.requestOpenPath(path);
    var image = app.thumbnails.load(path);
    if (image == null) return card(app, name, IconName.NewFile, lines, null, enabled, open, width);
    var tokens = app.appearance.theme.tokens, title = shorten(name, 28);
    var details = [new Keyed("title",
      new Text(title, null, tokens.textPrimary, TextStyleOverride.text(Length.px(14.0))))];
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
    var detailsStyle = new LayoutStyle {
      childGap = 4.0,
      padding = new Insets(10.0, 10.0, 10.0, 10.0),
      width = LayoutAxis.grow()
    };
    var labelStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()};
    var style = new LayoutStyle {
      width = LayoutAxis.fixed(width),
      height = LayoutAxis.fit(),
      padding = new Insets(0, 0, 0, 0)
    };
    var button = new Button(title, style, onClick, enabled, ButtonVariant.Secondary, null,
      null, null, null, null, null, new Column([
        new Keyed("preview", preview),
        new Keyed("details", new Column(details, detailsStyle))
      ],
      labelStyle), null, null, accessibleName);
    return button;
  }

  /** Explicit rows use the dock pane width rather than the scroll content's intrinsic width. */
  static function cardGrid(cards:Array<Keyed>, columns:Int):View {
    var rows:Array<Keyed> = [];
    var index = 0;
    while (index < cards.length) {
      var rowStyle = new LayoutStyle {width = LayoutAxis.grow(), childGap = CARD_GAP};
      rows.push(new Keyed("row:" + index,
        new Row(cards.slice(index, index + columns), rowStyle)));
      index += columns;
    }
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = CARD_GAP};
    return new Column(rows, style);
  }

  /** Spinner, current phase and elapsed time for a running build, with a Cancel button. */
  static function loadingRow(app:ReferenceEditorApp, entry:ExampleEntry):View {
    var tokens = app.appearance.theme.tokens;
    var status = ExampleLoadController.loadingStatus(app);
    var text = status
      == null ? "Opening " + entry.title : status.title + " · " + status.phase + " · " + status.elapsedSeconds + " s";
    var rowStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 10.0
    };
    var items:Array<Keyed> = [
      new Keyed("spinner", new Spinner("Opening " + entry.title)),
      new Keyed("text", new Text(text, null, tokens.accent, TextStyleOverride.text(Length.px(13.0))))
    ];
    if (status != null) {
      var cancel = new Button("Cancel", null, () -> ExampleLoadController.cancelExampleLoad(app), !status.cancelling,
        ButtonVariant.Secondary);
      items.push(new Keyed("cancel", cancel));
    }
    return new Row(items, rowStyle);
  }

  static function contentStyle(app:ReferenceEditorApp):LayoutStyle {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.TopToBottom
    };
    // Tight enough for the first examples to show without scrolling in a 1600 x 1000 window.
    style.childGap = 8.0;
    style.padding = new Insets(24.0, 12.0, 24.0, 20.0);
    style.background = app.appearance.theme.tokens.surface;
    return style;
  }

  static function cardRow(cards:Array<Keyed>):View {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childGap = CARD_GAP,
      rowGap = CARD_GAP
    };
    return new Row(cards, style);
  }

  static function cardStyle(app:ReferenceEditorApp, width:Float):LayoutStyle {
    var style = new LayoutStyle {
      width = LayoutAxis.fixed(width),
      // As tall as the tallest card beside it, whose description may take a line more.
      height = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap = 4.0,
      padding = new Insets(10.0, 8.0, 10.0, 8.0),
      background = app.appearance.theme.tokens.surfaceRaised
    };
    return style;
  }

  static function description(app:ReferenceEditorApp,
      lines:Array<String>, tag:Null<String>):Array<Keyed> {
    var secondary = app.appearance.theme.tokens.textSecondary;
    var result:Array<Keyed> = [for (index in 0...lines.length) new Keyed("line:" + index,
      new Text(lines[index], null, secondary, TextStyleOverride.text(Length.px(12.0))))];
    if (tag != null) {
      result.push(new Keyed("tag",
        new Text(tag, null, app.appearance.theme.tokens.accent, TextStyleOverride.text(Length.px(11.0)))));
    }
    return result;
  }

  static function card(app:ReferenceEditorApp,
      title:String,
      icon:IconName,
      lines:Array<String>,
      tag:Null<String>,
      enabled:Bool,
      onClick:() -> Void,
      width:Float):View {
    var button = new Button(shorten(title, 28), null, onClick, enabled, ButtonVariant.Secondary, null, null, icon);
    var rows = [new Keyed("action", button)].concat(description(app, lines, tag));
    return new Column(rows, cardStyle(app, width));
  }

  static function commandCard(key:String,
      commandId:String,
      title:String,
      icon:IconName,
      lines:Array<String>,
      app:ReferenceEditorApp,
      width:Float):Keyed {
    var button = new CommandButton(commandId, app.commands, variant: ButtonVariant.Secondary, displayLabel: title,
      leadingIcon: icon);
    var rows = [new Keyed("action", button)].concat(description(app, lines, null));
    return new Keyed(key, new Column(rows, cardStyle(app, width)));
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
