package materia.machine.extrusion.ui;

import app.core.ui.StudioPanel;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.ui.CatalogBrowser;
import app.core.ui.CatalogBrowser.CatalogBrowserWidgets;
import app.core.ui.CatalogBrowser.CatalogSource;
import app.core.ui.EditorStyles;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.parametric.Document;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.CanvasView;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.machine.extrusion.ExtrusionCatalog;
import materia.machine.extrusion.ExtrusionFrameBuilder;
import materia.machine.extrusion.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.extrusion.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.project.AtomicWrite;
import std.bytes.Bytes;

/** Host surface implemented directly by `ReferenceEditorApp` for extrusion and Motedis catalog panels. */
interface ExtrusionPanelHost extends WorkbenchHost {
  public var extrusionBrowser:ExtrusionBrowser {
    get;
  }
  public final catalogBrowser:CatalogBrowser;
  public var extrusionScene:ExtrusionEditingSurface {
    get;
  }

  public function isKinematicPreviewOpen():Bool;
  public function extrusionDocumentLock():Null<String>;
  public function extrusionPendingReason():Null<String>;
  public function requestNewSceneTab():Void;
  public function isEmptyUntitledTab():Bool;
  public function hasOpenDocumentPath(path:String):Bool;
  public function extrusionRecipeDocument():Null<Document>;
  public var extrusionFrameSession:ExtrusionFrameSessionSurface {
    get;
  }
  public function openGeneratedFrameArtifact(bytes:Bytes, path:String):Void;
  public function beginExtrusionPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void):Void;
  public function cancelExtrusionPick():Void;
}

/** Catalog source adapter registering the extrusion and supplier catalog inside `CatalogBrowser`. */
class ExtrusionCatalogSource implements CatalogSource {
  public function new(final host:ExtrusionPanelHost) {}

  public function id():String return "extrusions";

  public function title():String return "Extrusions & Supplier Catalog";

  public function build(context:BuildContext):View return ExtrusionLibraryPanel.build(host, context);
}

/** Docked library: filters, actual geometry preview, insertion and repeat. */
class ExtrusionLibraryPanel {
  static inline function stretchStyle():LayoutStyle return CatalogBrowserWidgets.stretchStyle();

  static inline function actionButton(label:String,
      escaping onClick:() -> Void,
      enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Secondary,
      selected:Bool = false,
      ?accessibilityLabel:String):Button
    return CatalogBrowserWidgets.actionButton(label, onClick, enabled, variant, selected, accessibilityLabel);

  static inline function guardedButton(label:String,
      escaping onClick:() -> Void,
      reason:Null<String>,
      variant:ButtonVariant = ButtonVariant.Secondary,
      ?accessibilityLabel:String):View
    return CatalogBrowserWidgets.guardedButton(label, onClick, reason, variant, accessibilityLabel);

  static inline function counted(count:Int, noun:String):String return CatalogBrowserWidgets.counted(count, noun);

  static inline function inputField(value:String, escaping onChange:(String) -> Void, label:String,
      ?placeholder:String, escaping ?onSubmit:(String) -> Void):TextField
    return CatalogBrowserWidgets.inputField(value, onChange, label, placeholder, onSubmit);

  static inline function note(text:String, color:Color, size:Float = 12):Text
    return CatalogBrowserWidgets.note(text, color, size);

  /** Why the scene cannot take a part now, or null when it can. */
  public static function lockReason(host:ExtrusionPanelHost):Null<String> {
    if (host.isSimulationActive()) return EditorStyles.SIMULATION_LOCK_HINT;
    if (host.isKinematicPreviewOpen()) return "A geometry preview is open. Close it to edit the scene.";
    final document = host.extrusionDocumentLock();
    if (document != null) return document;
    final pending = host.extrusionPendingReason();
    if (pending != null) return pending;
    if (!host.canEditObjects()) return "Finish the current drag first.";
    return host.extrusionScene.canCreate() ? null : "This scene has reached its limit of 10,000 objects.";
  }

  /** Why a file chooser cannot open now, or null when it can. */
  public static function fileReason(host:ExtrusionPanelHost):Null<String>
    return host.files == null ? "This needs the desktop app's file chooser." : host.extrusionPendingReason();

  static function lockView(host:ExtrusionPanelHost, context:BuildContext, reason:String):View {
    if (host.isSimulationActive()) return EditorStyles.simulationLockHint(host.commands, host.themeTokens(), context);
    final rows:Array<Keyed> = [Keyed("reason", note(reason, host.themeTokens().textSecondary))];
    if (host.extrusionDocumentLock() != null) {
      rows.push(Keyed("new-scene",
        guardedButton("New scene", host.requestNewSceneTab, host.extrusionPendingReason())));
    }
    final style = stretchStyle();
    style.childGap = 4;
    return Column(rows, style);
  }

  static function buildBrowseRows(host:ExtrusionPanelHost, browser:ExtrusionBrowser,
      tokens:haxeon.ui.theme.ThemeTokens):Array<Keyed> {
    final rows:Array<Keyed> = [Keyed("heading", StudioPanel.sectionBar("EXTRUSION LIBRARY", tokens)),
      Keyed("motedis", actionButton("Motedis catalog…", () -> {
        _ = host.catalogBrowser.select("motedis");
        browser.error = null;
        host.invalidateView();
      }, accessibilityLabel: "Motedis product catalog…")),
        Keyed("frame", actionButton("Build frame…", () -> {
      final current = host.extrusionFrameSession.extrusionFrameSettings();
      if (current != null) browser.loadFrame(current);
      browser.frameEnabled = true;
      browser.error = null;
      host.invalidateView();
    }, accessibilityLabel: "Build rectangular frame…")),
      Keyed("schedule", actionButton("Cut list & BOM…", () -> {
      browser.scheduleEnabled = true;
      browser.error = null;
      host.invalidateView();
    })),
      Keyed("search", CatalogBrowserWidgets.searchField(browser.query, value -> {
      browser.query = value;
      browser.error = null;
      host.invalidateView();
    }, "Search parts…"))];
    final series = [SelectOption<String>("all", "All series", "")];
    for (id in ExtrusionCatalog.seriesIds()) series.push(SelectOption<String>(id, id, id));
    rows.push(Keyed("series", CatalogBrowserWidgets.facetSelect(series, browser.series, value -> {
      browser.series = value;
      browser.error = null;
      host.invalidateView();
    }, "Extrusion series")));
    final types = [SelectOption<String>("all", "All parts", "")];
    for (item in [
      {id: "profile", label: "Profiles"},
      {id: "nut", label: "Slot nuts"},
      {id: "bracket", label: "Angle brackets"},
      {id: "cap", label: "End caps"}
    ]) {
      types.push(SelectOption<String>(item.id, item.label, item.id));
    }
    rows.push(Keyed("kind", CatalogBrowserWidgets.facetSelect(types, browser.kind, value -> {
      browser.kind = value;
      browser.error = null;
      host.invalidateView();
    }, "Part type")));
    final found = browser.filtered();
    rows.push(Keyed("count", Text(counted(found.length, "part"), null, tokens.textSecondary,
      TextStyleOverride.text(Length.px(12)))));
    final results:Array<Keyed> = [];
    for (entry in found) {
      final id = entry.id;
      results.push(Keyed(id, actionButton(ExtrusionBrowser.label(entry), () -> {
        browser.select(id);
        host.invalidateView();
      }, true, ButtonVariant.Secondary, id == browser.selectedId)));
    }
    if (results.length == 0) {
      rows.push(Keyed("empty", Text("No matching parts.")));
      if (browser.series != "" || browser.kind != "") {
        rows.push(Keyed("clear-filters",
          actionButton("Show all series and types", () -> {
            browser.series = "";
            browser.kind = "";
            browser.error = null;
            host.invalidateView();
          })));
      }
    } else {
      rows.push(Keyed("results:" + browser.query + ":" + browser.series + ":" + browser.kind,
        CatalogBrowserWidgets.resultsList(results)));
    }
    return rows;
  }

  static function buildActionRows(host:ExtrusionPanelHost, context:BuildContext, browser:ExtrusionBrowser,
      selected:Null<materia.machine.extrusion.ExtrusionLibrary.ExtrusionLibraryEntry>, previewError:Null<String>,
      tokens:haxeon.ui.theme.ThemeTokens):Array<Keyed> {
    final lock = lockReason(host);
    final actions:Array<Keyed> = [];
    if (selected == null) {
      actions.push(Keyed("selection",
        note("Select a part to preview and insert.", tokens.textSecondary)));
    }
    else {
      actions.push(Keyed("selected", note(ExtrusionBrowser.label(selected), tokens.textSecondary)));
      if (selected.kind == "profile") {
        actions.push(Keyed("length-label", note("Cut length (mm, or with a unit such as 1.2 m)",
          tokens.textSecondary)));
        actions.push(Keyed("length", inputField(browser.lengthText, value -> {
          browser.lengthText = value;
          browser.previewPending = true;
          browser.error = null;
          host.invalidateView();
        }, "Cut length (mm)", onSubmit: _ -> {
          browser.applyPreview();
          host.invalidateView();
        })));
        if (!browser.canInsert()) {
          actions.push(Keyed("length-error",
            note("Enter a positive cut length in mm.", tokens.danger)));
        }
        else if (browser.previewPending) {
          actions.push(Keyed("length-pending",
            actionButton("Update preview (Enter)", () -> {
              browser.applyPreview();
              host.invalidateView();
            })));
        }
      }
    }
    if (selected != null && (selected.kind == "nut" || selected.kind == "bracket" || selected.kind == "cap")) {
      actions.push(Keyed("mount-mode",
        guardedButton(selected.kind == "cap" ? "Mount to end…" : "Mount to slot…", () -> {
          browser.mountExistingId = "";
          browser.mountEnabled = true;
          browser.previewPending = false;
          browser.error = null;
          try browser.useTarget(host.extrusionScene, host.extrusionScene.selectedId) catch (_:Exception) {
            // The selection is not an extrusion; the panel asks for a target.
          }
          host.invalidateView();
        }, lock)));
    }
    final insertReason = lock ?? (if (selected == null) "Select a part first." else if (!browser.canInsert())
      "Enter a positive cut length first." else if (previewError != null && !browser.previewPending)
      "This part could not be built. See the message below." else null);
    actions.push(Keyed("insert",
      guardedButton("Insert part", () -> perform(host, false), insertReason, ButtonVariant.Primary)));
    final repeats = browser.lastLabel();
    actions.push(Keyed("repeat", guardedButton("Repeat last", () -> perform(host, true),
      lock ?? (if (repeats == null) "Insert a part first." else null))));
    if (repeats != null) {
      actions.push(Keyed("repeat-label",
        note("Repeat last inserts: " + repeats, tokens.textSecondary, 11)));
    }
    if (previewError != null) actions.push(Keyed("preview-error", note(previewError, tokens.danger)));
    if (browser.error != null) actions.push(Keyed("error", note(browser.error, tokens.danger)));
    if (lock != null) actions.push(Keyed("locked", lockView(host, context, lock)));
    return actions;
  }

  public static function build(host:ExtrusionPanelHost, context:BuildContext):View {
    final browser = host.extrusionBrowser;
    final tokens = host.themeTokens();
    if (browser.scheduleEnabled) return schedulePanel(host);
    if (browser.frameEnabled) return framePanel(host);
    if (browser.mountEnabled) return mountPanel(host, context);
    final rows = buildBrowseRows(host, browser, tokens);
    final selected = browser.selection();
    var previewError:Null<String> = null;
    if (selected != null) {
      try {
        final mesh = browser.shownPreview();
        if (mesh != null) rows.push(Keyed("preview:" + selected.id, preview(mesh, "Selected component preview")));
      } catch (failure:Exception) previewError = "Could not preview part: " + '$failure';
    }
    final sourced = selected != null && selected.kind == "profile"
      && materia.machine.extrusion.SupplierExtrusions.has(selected.values.token("profile"));
    rows.push(Keyed("accuracy", note(sourced
      ? "Nominal supplier CAD section. Source and verification are in the Inspector."
      : "Generic geometry. Dimensions, sections and mass are approximate.", tokens.textSecondary, 11)));
    final actions = buildActionRows(host, context, browser, selected, previewError, tokens);

    final browseStyle = stretchStyle();
    browseStyle.padding = Insets(10, 10, 10, 10);
    browseStyle.childGap = 7;
    // The actions stay below the scrolling part, so a short dock never hides them behind the results.
    final actionStyle = stretchStyle();
    actionStyle.padding = Insets(10, 6, 10, 10);
    actionStyle.childGap = 5;
    final panelStyle = EditorStyles.fillStyle();
    panelStyle.background = tokens.surface;
    return Column([
      Keyed("browse", ScrollView(Column(rows, browseStyle), EditorStyles.fillStyle())),
      Keyed("actions", Column(actions, actionStyle))
    ], panelStyle);
  }

  static function schedulePanel(host:ExtrusionPanelHost):View {
    final browser = host.extrusionBrowser;
    final tokens = host.themeTokens();
    final style = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 8};
    final rows:Array<Keyed> = [Keyed("heading", StudioPanel.sectionBar("CUT LIST & BOM", tokens))];
    rows.push(Keyed("back", actionButton("Back to library", () -> {
      browser.scheduleEnabled = false;
      browser.error = null;
      host.invalidateView();
    })));
    try {
      final current = ExtrusionProjectSchedule(host.extrusionScene, host.extrusionRecipeDocument());
      final schedule = current.schedule;
      final summary:Array<Keyed> = [];
      summary.push(Keyed("totals",
        Text(counted(schedule.memberCount, "cut profile") + " · " + schedule.totalLength + " mm total\n"
        + counted(schedule.componentCount, "itemized component"))));
      for (line in schedule.cutList()) {
        summary.push(Keyed(line.profile + ":" + line.length,
          Text(line.quantity + " × " + line.profile + " · " + line.length + " mm", null, tokens.textSecondary,
          TextStyleOverride.text(Length.px(12)))));
      }
      rows.push(Keyed("summary-card", StudioPanel.card(summary)));
      if (current.unitemized > 0) {
        rows.push(Keyed("unitemized",
          Text(current.unitemized + " scene objects have no component recipe and are excluded.", null,
          tokens.textSecondary)));
      }
      function exportButton(cuts:Bool):Void {
        final key = cuts ? "cut-list" : "bom";
        rows.push(Keyed(key, guardedButton(cuts ? "Export cut list CSV…" : "Export BOM CSV…", () -> {
          final chooser = host.files;
          if (chooser == null) return;
          chooser.chooseExport(cuts ? "Export extrusion cut list" : "Export project BOM", key + ".csv",
            (path, error) -> {
              if (error != null) browser.error = error;
              else if (path != null) {
                try {
                  final live = ExtrusionProjectSchedule(host.extrusionScene, host.extrusionRecipeDocument());
                  AtomicWrite.text(path, cuts ? live.schedule.cutCsv() : live.schedule.bomCsv());
                  host.log("Exported " + key + ": " + path);
                  browser.error = null;
                } catch (failure:Exception) browser.error = '$failure';
              }
              host.invalidateView();
            });
        }, schedule.componentCount == 0 ? "This project has no library parts to list." : fileReason(host),
          cuts ? ButtonVariant.Primary : ButtonVariant.Secondary, cuts ? null : "Export project BOM CSV…")));
      }
      exportButton(true);
      exportButton(false);
      rows.push(Keyed("stock-heading", StudioPanel.sectionBar("STOCK CUTTING PLAN", tokens)));
      function stockInput(key:String, label:String, value:String, change:(String) -> Void, ?placeholder:String):Void {
        rows.push(Keyed(key + "-label", Text(label)));
        rows.push(Keyed(key + "-input", inputField(value, text -> {
          change(text);
          browser.error = null;
          host.invalidateView();
        }, label, placeholder)));
      }
      stockInput("lengths", "Available bar lengths (mm, comma separated)", browser.stockLengths,
        text -> browser.stockLengths = text);
      stockInput("kerf", "Saw kerf (mm)", browser.sawKerf, text -> browser.sawKerf = text);
      stockInput("minimum", "Minimum reusable offcut (mm)", browser.reusableMinimum,
        text -> browser.reusableMinimum = text);
      stockInput("offcuts", "Offcuts: profile:length:quantity; …", browser.stockOffcuts,
        text -> browser.stockOffcuts = text, "None");
      try {
        final plan = stockPlan(browser, schedule);
        final totals:Array<Keyed> = [];
        for (purchase in plan.purchases()) {
          totals.push(Keyed("purchase-" + purchase.profile + ":" + purchase.length,
            Text("Buy " + purchase.quantity + " × " + purchase.profile + " · " + purchase.length + " mm")));
        }
        totals.push(Keyed("stock-totals", plan.bars.length == 0
          ? note("There are no profiles to cut. Insert one from the library first.", tokens.textSecondary)
          : Text("Purchased: " + plan.purchasedLength + " mm\nKerf: " + plan.kerfLoss + " mm · scrap: "
          + plan.scrapLength + " mm\nReusable offcuts: " + plan.reusableLength + " mm")));
        rows.push(Keyed("stock-result", StudioPanel.card(totals)));
        for (i in 0...Math.min(100, plan.bars.length).toInt()) {
          final bar = plan.bars[i];
          rows.push(Keyed("stock-bar-" + i,
            Text("Bar " + (i + 1) + " · " + bar.profile + " · " + bar.length + " mm"
            + (bar.reused ? " offcut" : "") + "\n" + bar.cuts.join(" + ") + " mm · remainder " + bar.remaining
            + " mm", null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
        }
        if (plan.bars.length > 100) {
          rows.push(Keyed("stock-more",
            Text("Showing the first 100 bars. Export includes every bar.")));
        }
        rows.push(Keyed("stock-export", guardedButton("Export plan CSV…", () -> {
          final chooser = host.files;
          if (chooser == null) return;
          chooser.chooseExport("Export stock cutting plan", "stock-cutting-plan.csv", (path, error) -> {
            if (error != null) browser.error = error;
            else if (path != null) {
              try {
                final live = stockPlan(browser,
                  ExtrusionProjectSchedule(host.extrusionScene, host.extrusionRecipeDocument()).schedule);
                AtomicWrite.text(path, live.csv());
                browser.error = null;
                host.log("Exported stock cutting plan: " + path);
              } catch (failure:Exception) browser.error = '$failure';
            }
            host.invalidateView();
          });
        }, plan.bars.length == 0 ? "There are no profiles to cut." : fileReason(host),
          accessibilityLabel: "Export stock cutting plan CSV…")));
      } catch (failure:Exception) rows.push(Keyed("stock-error", note('$failure', tokens.danger)));
      rows.push(Keyed("stock-method",
        Text("Greedy plan; not guaranteed optimal. Offcuts are used first. Each cut consumes kerf except an exact remaining length. No end trimming is included. Settings and offcuts are planning inputs; exporting does not consume inventory.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
      rows.push(Keyed("notes",
        Text("Cut lengths exclude saw kerf and waste. The BOM includes authored library parts and present generated MachineKit components. Geometry and hardware accuracy follow their source recipes.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(Keyed("validation", note('$failure', tokens.danger)));
    final error = browser.error;
    if (error != null) rows.push(Keyed("error", note(error, tokens.danger)));
    return ScrollView(Column(rows, style), EditorStyles.fillStyle());
  }

  /** The cutting plan for the typed stock; throws one line for each field that holds no usable size. */
  static function stockPlan(browser:ExtrusionBrowser,
      schedule:materia.machine.extrusion.ExtrusionSchedule):materia.machine.extrusion.ExtrusionStockPlan {
    final problems:Array<String> = [];
    for (text in browser.stockLengths.split(",")) {
      if (!isSize(text, false)) {
        problems.push("Available bar lengths: enter positive lengths in mm, separated by commas");
        break;
      }
    }
    if (!isSize(browser.sawKerf, true)) problems.push("Saw kerf: enter 0 or a positive width in mm");
    if (!isSize(browser.reusableMinimum, true))
      problems.push("Minimum reusable offcut: enter 0 or a positive length in mm");
    for (record in browser.stockOffcuts.split(";")) {
      final fields = record.split(":");
      // The browser explains a record that is not written as profile:length:quantity.
      if (fields.length == 3 && !isSize(fields[1], false)) {
        problems.push("Offcuts: enter a positive length in mm for " + fields[0].trim());
        break;
      }
    }
    if (problems.length > 0) throw problems.join("\n");
    return browser.stockPlan(schedule);
  }

  static function isSize(text:String, allowZero:Bool):Bool {
    if (!ExtrusionBrowser.isUnsignedDecimal(text.trim(), false)) return false;
    final value = Float.parse(text.trim()).unwrapOr(Math.NaN);
    return Math.isFinite(value) && (value > 0 || (allowZero && value == 0));
  }

  static function framePanel(host:ExtrusionPanelHost):View {
    final browser = host.extrusionBrowser;
    final tokens = host.themeTokens();
    final style = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 8};
    final rows:Array<Keyed> = [Keyed("heading", StudioPanel.sectionBar("RECTANGULAR FRAME", tokens))];
    rows.push(Keyed("back", actionButton("Back to library", () -> {
      browser.frameEnabled = false;
      browser.error = null;
      host.invalidateView();
    })));
    final current = host.extrusionFrameSession.extrusionFrameSettings();
    if (current != null) {
      final currentFrame = current;
      final currentRows:Array<Keyed> = [];
      currentRows.push(Keyed("current-settings",
        Text("Current: " + currentFrame.width + " × " + currentFrame.depth + " × " + currentFrame.height
        + " mm · " + currentFrame.profile)));
      currentRows.push(Keyed("load", actionButton("Load dimensions", () -> {
        browser.loadFrame(currentFrame);
        host.invalidateView();
      }, accessibilityLabel: "Load current frame dimensions")));
      rows.push(Keyed("current-frame", StudioPanel.card(currentRows)));
    }
    final options = [for (id in ExtrusionCatalog.seriesIds())
      SelectOption<String>(id, id + " · fully open single cell", id + "-1x1")];
    options.push(SelectOption<String>("motedis", "Motedis 20 × 20 · supplier CAD", "MOTEDIS-20x20-I5"));
    final selectStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    rows.push(Keyed("profile", Select<String>(options, browser.frameProfile, value -> {
      browser.frameProfile = value;
      host.invalidateView();
    }, selectStyle, true, "Frame profile")));
    if (current != null) rows.push(Keyed("proposal", Text("Proposed dimensions")));
    function dimension(key:String, label:String, value:String, change:(String) -> Void):Void {
      rows.push(Keyed(key + "-label", Text(label + " (mm)")));
      rows.push(Keyed(key, inputField(value, next -> {
        change(next);
        browser.error = null;
        host.invalidateView();
      }, label + " in mm")));
    }
    dimension("width", "Outside width", browser.frameWidth, value -> browser.frameWidth = value);
    dimension("depth", "Outside depth", browser.frameDepth, value -> browser.frameDepth = value);
    dimension("height", "Post height", browser.frameHeight, value -> browser.frameHeight = value);
    var valid = false;
    var unchanged = false;
    try {
      final proposed = browser.frame();
      valid = true;
      unchanged = current != null && proposed.profile == current.profile && proposed.width == current.width
        && proposed.depth == current.depth && proposed.height == current.height;
      rows.push(Keyed("summary",
        Text("12 cut profiles · 16 brackets\n32 nuts · 32 screws · 8 caps\nDimensions cover the stock; caps add 2 mm at each post end.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(Keyed("validation", note('$failure', tokens.danger)));
    if (current != null) {
      var problems:Array<String> = [];
      if (valid) {
        try problems = host.extrusionFrameSession.extrusionFrameProblems(browser.frame()) catch (failure:Exception)
          problems = ['$failure'];
      }
      if (valid && problems.length == 0) {
        rows.push(Keyed("attachment-preview",
          Text("Attachment preview: all mounted accessories remain compatible.")));
      }
      for (i in 0...problems.length) {
        rows.push(Keyed("attachment-problem-" + i,
          note(problems[i], tokens.danger)));
      }
      rows.push(Keyed("apply", guardedButton("Apply to current frame", () -> {
        try {
          host.extrusionFrameSession.resizeExtrusionFrame(browser.frame());
          browser.error = null;
          host.invalidateView();
        } catch (failure:Exception) {
          browser.error = '$failure';
          host.invalidateView();
        }
      }, if (!valid) "Correct the frame dimensions first." else if (problems.length > 0)
        "Move or detach the attachments listed above first." else if (unchanged)
        "The frame already has these dimensions." else lockReason(host),
        ButtonVariant.Primary)));
      rows.push(Keyed("attachment-note",
        Text("Incompatible attachments must be moved along their slot or detached before applying. Resizing is one undoable edit.")));
    }
    rows.push(Keyed("create", guardedButton("Create frame…", () -> createFrameProject(host),
      if (!valid) "Correct the frame dimensions first." else if (host.isSimulationActive())
      EditorStyles.SIMULATION_LOCK_HINT else fileReason(host),
      current == null ? ButtonVariant.Primary : ButtonVariant.Secondary, "Create new frame project…")));
    if (!host.isEmptyUntitledTab()) {
      rows.push(Keyed("create-note",
        note("The new project opens in its own tab. " + documentName(host) + " stays open.", tokens.textSecondary)));
    }
    rows.push(Keyed("note",
      Text("Creates a fixed-joint assembly with matching hardware. No load capacity is certified.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    final error = browser.error;
    if (error != null) rows.push(Keyed("error", note(error, tokens.danger)));
    return ScrollView(Column(rows, style), EditorStyles.fillStyle());
  }

  /** The open document's name as its tab shows it; a generated project has only a reference, not a path. */
  static function documentName(host:ExtrusionPanelHost):String {
    final session = host.documentSession;
    final project = session.projectReference;
    return session.path == null && project != null ? std.fs.Path.of(project).name() ?? project : session.label();
  }

  /** Saves the frame and opens it in the tab New would use, so it never replaces the open document. */
  static function createFrameProject(host:ExtrusionPanelHost):Void {
    final browser = host.extrusionBrowser;
    final chooser = host.files;
    if (chooser == null) return;
    browser.error = null;
    final plan = browser.frame();
    chooser.chooseExport("Save generated frame", "Extrusion frame.mtrg", (path, error) -> {
      if (error != null) browser.error = error;
      else if (path != null) {
        try saveFrameProject(host, plan, path) catch (failure:Exception)
          browser.error = '$failure';
      }
      host.invalidateView();
    });
  }

  /** Writes `plan` to `path` and opens it in the active tab when that is empty, otherwise in a new one. */
  public static function saveFrameProject(host:ExtrusionPanelHost, plan:ExtrusionFrameBuilder, path:String):Void {
    if (!path.toLowerCase().endsWith(".mtrg")) throw "Save the generated frame with a .mtrg extension";
    if (host.hasOpenDocumentPath(path))
      throw "That file is open in a tab. Save the new frame under another name.";
    final waiting = host.isSimulationActive() ? EditorStyles.SIMULATION_LOCK_HINT : host.extrusionPendingReason();
    if (waiting != null) throw waiting;
    final bytes = materia.project.SceneArtifact.encode(plan.artifact());
    host.openGeneratedFrameArtifact(bytes, path);
    host.commands.execute("scene.fit-all");
  }

  static function mountPanel(host:ExtrusionPanelHost, context:BuildContext):View {
    final browser = host.extrusionBrowser;
    final scene = host.extrusionScene;
    final tokens = host.themeTokens();
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = Insets(10, 10, 10, 10),
      childGap = 7,
      background = tokens.surface
    };
    final selected = browser.selection();
    final cap = browser.mountExistingId != "" ? browser.accessory().kind == "cap" : selected != null
      && selected.kind == "cap";
    final rows:Array<Keyed> = [
      Keyed("heading", StudioPanel.sectionBar(cap ? "MOUNT TO END" : "MOUNT TO SLOT", tokens))
    ];
    rows.push(Keyed("part", Text(if (browser.mountExistingId != "") browser.accessory().description
      else if (selected == null) "Choose a slot accessory" else ExtrusionBrowser.label(selected))));
    rows.push(Keyed("back", actionButton("Cancel / choose another part", () -> {
      host.cancelExtrusionPick();
      browser.mountEnabled = false;
      browser.mountExistingId = "";
      browser.previewPending = false;
      browser.error = null;
      host.invalidateView();
    })));
    final target = scene.sceneObject(browser.mountTarget);
    final lock = lockReason(host);
    rows.push(Keyed("target", Text(target == null ? "Choose a target profile." : "Target: " + target.label,
      null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    rows.push(Keyed("use-selection", actionButton("Use selected profile", () -> {
      try browser.useTarget(scene,
        scene.selectedId) catch (failure:Exception) browser.error = '$failure';
      host.invalidateView();
    })));
    rows.push(Keyed("pick-slot", guardedButton(if (browser.picking) "Picking… (Esc cancels)" else if (cap)
      "Pick profile end in viewport" else "Pick profile slot in viewport", () -> {
        if (!host.hasViewport() || !host.canEditObjects()) return;
        host.beginExtrusionPick((id, point) -> {
          if (!host.canEditObjects()) return false;
          try {
            browser.pickTarget(host.extrusionScene, id, point);
            host.invalidateView();
            return true;
          } catch (failure:Exception) {
            browser.error = '$failure';
            host.invalidateView();
            return false;
          }
        }, () -> {
          browser.picking = false;
          host.invalidateView();
        });
        browser.picking = true;
        browser.error = null;
        host.invalidateView();
      }, !host.hasViewport() ? "Open the 3D view first." : lock)));
    final filterStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    if (cap) {
      rows.push(Keyed("end", Select<Int>([
        SelectOption<Int>("0", "Start end", 0),
        SelectOption<Int>("1", "Finish end", 1)
      ], browser.mountEnd, value -> {
        browser.mountEnd = value;
        browser.previewPending = false;
        browser.error = null;
        host.invalidateView();
      }, filterStyle, true, "Profile end")));
    } else {
      final faceOptions:Array<SelectOption<Int>> = [];
      final slotOptions:Array<SelectOption<Int>> = [];
      try {
        final profile = scene.extrusionPlacementRef().target(browser.mountTarget).member.section;
        final accessory = browser.accessory();
        final units = accessory.kind == "bracket" ? accessory.units : 1;
        for (face in 0...4) {
          faceOptions.push(SelectOption<Int>('$face',
            ["+X face", "+Y face", "−X face", "−Y face"][face], face,
            profile.isOpen(face) && profile.slotCount(face) >= units));
        }
        final count = profile.slotCount(browser.mountFace) - units + 1;
        for (slot in 0...count) {
          slotOptions.push(SelectOption<Int>('$slot',
            units == 1 ? "Slot " + (slot + 1) : "Slots " + (slot + 1) + " + " + (slot + 2), slot));
        }
      } catch (_:Exception) {
        // No profile to mount to yet: the face and slot lists stay empty.
      }
      rows.push(Keyed("face", Select<Int>(faceOptions, browser.mountFace, value -> {
        browser.mountFace = value;
        browser.mountSlot = 0;
        browser.previewPending = false;
        browser.error = null;
        host.invalidateView();
      }, filterStyle, true, "Profile face")));
      rows.push(Keyed("slot", Select<Int>(slotOptions, browser.mountSlot, value -> {
        browser.mountSlot = value;
        browser.previewPending = false;
        browser.error = null;
        host.invalidateView();
      }, filterStyle, true, "Profile slot")));
      rows.push(Keyed("position-label", Text("Distance from start (mm)", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      rows.push(Keyed("position", inputField(browser.mountDistance, value -> {
        browser.mountDistance = value;
        browser.previewPending = true;
        browser.error = null;
        host.invalidateView();
      }, "Distance from profile start in mm", onSubmit: _ -> {
        browser.applyPreview(scene);
        host.invalidateView();
      })));
    }
    var valid = false;
    try {
      browser.mountSpec(scene);
      final mesh = browser.shownPreview(scene);
      if (mesh != null) rows.push(Keyed("fit:" + browser.selectedId, preview(mesh, "Mount fit preview")));
      rows.push(Keyed("fit-caption", note(browser.previewPending
        ? "The preview shows the previous position. Press Enter in the distance field to update it."
        : "Local section at the mounting position", tokens.textSecondary, 11)));
      valid = true;
    } catch (failure:Exception) {
      rows.push(Keyed("fit-error", note('$failure', tokens.danger)));
    }
    rows.push(Keyed("confirm", guardedButton(cap ? "Confirm fixed end mate" : "Confirm fixed slot mate", () -> {
      host.cancelExtrusionPick();
      perform(host, false);
    }, lock ?? (if (browser.picking) "Finish picking in the 3D view first." else if (!valid)
      "The part does not fit there. See the message above." else null), ButtonVariant.Primary)));
    if (lock != null) rows.push(Keyed("locked", lockView(host, context, lock)));
    rows.push(Keyed("note",
      Text("The accessory follows its profile.\nConfirm adds one undoable assembly mate.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(11)))));
    final error = browser.error;
    if (error != null) {
      rows.push(Keyed("error",
        note(error, tokens.danger)));
    }
    final viewportStyle = EditorStyles.fillStyle();
    viewportStyle.width = LayoutAxis.stretch();
    return ScrollView(Column(rows, style), viewportStyle);
  }

  static function perform(host:ExtrusionPanelHost, repeat:Bool):Void {
    final scene = host.extrusionScene;
    if (!host.canEditObjects() || !scene.canCreate()) return;
    try {
      if (host.extrusionBrowser.insert(scene, repeat)) {
        final inserted = host.extrusionBrowser.last;
        if (inserted == null || inserted.mate == null) host.commands.execute("scene.frame-selected");
        host.log("Inserted extrusion library part");
      }
    } catch (failure:Exception) {
      host.extrusionBrowser.error = '$failure';
      host.log("Could not insert part: " + failure);
    }
    host.invalidateView();
  }

  /** Orthographic shaded projection of the generated tessellation, with no retained CAD handles. */
  static function preview(mesh:materia.cad.Mesh, label:String):View {
    final points:Array<{x:Float, y:Float, depth:Float}> = [];
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (i in 0...mesh.vertexCount) {
      final x = mesh.vertices.getDouble(i * 24);
      final y = mesh.vertices.getDouble(i * 24 + 8);
      final z = mesh.vertices.getDouble(i * 24 + 16);
      final p = {x: 0.866 * (x - y), y: 0.5 * (x + y) - z, depth: x + y + z};
      points.push(p);
      minX = Math.min(minX, p.x);
      maxX = Math.max(maxX, p.x);
      minY = Math.min(minY, p.y);
      maxY = Math.max(maxY, p.y);
    }
    final triangles:Array<{indices:Array<Int>, depth:Float, shade:Float}> = [];
    for (i in 0...(mesh.indexCount / 3).toInt()) {
      final indices = [for (j in 0...3) mesh.indices.getInt32((i * 3 + j) * 4)];
      final shade = 0.55 + 0.3 * Math.abs(mesh.normals.getDouble(indices[0] * 24 + 16));
      triangles.push({
        indices: indices,
        depth: (points[indices[0]].depth + points[indices[1]].depth + points[indices[2]].depth) / 3,
        shade: shade
      });
    }
    triangles.sort((a, b) -> std.Comparison.compare(a.depth, b.depth));
    final style = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(130)};
    return CanvasView((canvas, geometry) -> {
      final scale = Math.min((geometry.width - 16) / Math.max(1e-6, maxX - minX),
        114 / Math.max(1e-6, maxY - minY));
      final dx = (geometry.width - (maxX - minX) * scale) / 2, dy = (130 - (maxY - minY) * scale) / 2;
      for (triangle in triangles) {
        final path = PathBuilder();
        for (j in 0...3) {
          final p = points[triangle.indices[j]];
          final x = dx + (p.x - minX) * scale, y = dy + (p.y - minY) * scale;
          if (j == 0) path.moveTo(x, y);
          else path.lineTo(x, y);
        }
        path.close();
        canvas.fillTransient(path.build(), Color.rgba(triangle.shade * 0.78, triangle.shade * 0.85, triangle.shade, 1));
      }
    }, style, label, false);
  }
}

/** What the extrusion library panel needs of a host. */
class ExtrusionPanelHosts {
  public static final KEY = ExtensionKey<ExtrusionPanelHost>("machine.extrusion-panel-host",
    raw -> raw as? ExtrusionPanelHost);

  /**
   * The capability attached to `owner`, or `owner` itself when it implements the interface, else one made over the
   * tab services of `owner` and kept in its slot; null without them.
   */
  @:borrowed public static function of(owner:Null<WorkbenchHost>):Null<ExtrusionPanelHost> {
    if (owner == null) return null;
    final attached = owner.extensions.get(KEY) ?? (owner as? ExtrusionPanelHost);
    if (attached != null) return attached;
    final tabs = owner.extensions.get(HostServices.TABS);
    if (tabs == null) return null;
    return owner.extensions.getOrCreate(KEY, () -> EditorExtrusionPanelHost(owner, tabs));
  }
}
