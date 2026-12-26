package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyEditor;
import haxeon.ui.widgets.CanvasView;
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
import machinekit.extrusion.ExtrusionCatalog;
import materia.project.AtomicWrite;

/** Docked library: filters, actual geometry preview, insertion and repeat. */
@:access(app.Main.ReferenceEditorApp) @:access(app.editor.ExtrusionBrowser) class ExtrusionLibraryPanel {
  /** About five results, which scroll inside the panel. */
  static inline final RESULTS_HEIGHT = 200.0;

  static function stretchStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    return style;
  }

  static function actionButton(label:String,
      onClick:Void->Void,
      enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Secondary,
      selected:Bool = false,
      ?accessibilityLabel:String):Button {
    // A narrow dock shortens a long label instead of cutting it off; the accessible name stays whole.
    return new Button(label, stretchStyle(), onClick, enabled, variant, selected, ellipsizeLabel: true,
      accessibilityLabel:);
  }

  /**
   * A full-width action that `reason`, when there is one, keeps off and explains on hover and keyboard focus. Without
   * one, hovering tells the whole name of an action the panel is too narrow for.
   */
  public static function guardedButton(label:String,
      onClick:Void->Void,
      reason:Null<String>,
      variant:ButtonVariant = ButtonVariant.Secondary,
      ?accessibilityLabel:String):View {
    var button = actionButton(label, onClick, reason == null, variant, false, accessibilityLabel);
    return new Tooltip(button, new Text(reason ?? accessibilityLabel ?? label), placement: TooltipPlacement.Below,
      fillAnchor: true, onlyWhenTruncated: reason == null);
  }

  /** "1 part", "2 parts". */
  public static function counted(count:Int, noun:String):String return '$count $noun' + (count == 1 ? "" : "s");

  /**
   * A text field in the inspector's box, which keeps its height while it is empty: a field without a box is as tall as
   * its text, and disappears with it.
   */
  static function inputField(value:String, onChange:String->Void, label:String, ?placeholder:String,
      ?onSubmit:String->Void):TextField
    return new TextField(value, onChange, fieldStyle(), label, placeholder:, classes: [PropertyEditor.InputClass],
      onSubmit:);

  /** Text that wraps at the panel's width. */
  public static function note(text:String, color:Color, size:Float = 12):Text
    return new Text(text, stretchStyle(), color, TextStyleOverride.combine(TextStyleOverride.text(Length.px(size)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));

  /** Fills a narrow dock and stops growing in a wide one. */
  static function fieldStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow(0, 360);
    return style;
  }

  /** Why the kind of document that is open can never take an extrusion, or null for a scene. */
  static function documentLock(app:ReferenceEditorApp):Null<String> {
    if (app.session.architecture != null)
      return "This document is a building. Extrusions can be added to scene documents.";
    if (app.scene.part != null) return "This document is a single part. Extrusions can be added to scene documents.";
    if (app.session.scriptOwnership != null)
      return "A script generates this scene, so parts cannot be added by hand. Extrusions can be added to scene documents.";
    if (app.activeDomain()?.allowsGenericObjectEdits(app.session) == false)
      return "This project's source file defines its parts. Extrusions can be added to scene documents.";
    return null;
  }

  /** Why the scene cannot take a part now, or null when it can. */
  public static function lockReason(app:ReferenceEditorApp):Null<String> {
    if (app.simulation.isActive()) return HierarchyPanel.SIMULATION_LOCK_HINT;
    if (app.kinematicPreview != null) return "A geometry preview is open. Close it to edit the scene.";
    var document = documentLock(app);
    if (document != null) return document;
    var pending = pendingReason(app);
    if (pending != null) return pending;
    if (!app.canEditObjects()) return "Finish the current drag first.";
    return app.scene.canCreate() ? null : "This scene has reached its limit of 10,000 objects.";
  }

  /** What the document is waiting for, or null when it can take an action. */
  static function pendingReason(app:ReferenceEditorApp):Null<String> {
    if (!app.documents.blocked()) return null;
    var busy = app.documents.busy;
    return busy != null && busy() ? "Wait for the project to finish loading." : "Answer the open dialog first.";
  }

  /** Why a file chooser cannot open now, or null when it can. */
  public static function fileReason(app:ReferenceEditorApp):Null<String>
    return app.files == null ? "This needs the desktop app's file chooser." : pendingReason(app);

  static function lockView(app:ReferenceEditorApp, context:BuildContext, reason:String):View {
    if (app.simulation.isActive()) return HierarchyPanel.simulationLockHint(app, context);
    var rows:Array<Keyed> = [new Keyed("reason", note(reason, app.appearance.theme.tokens.textSecondary))];
    if (documentLock(app) != null) rows.push(new Keyed("new-scene",
      guardedButton("New scene", app.requestNewInTab, pendingReason(app))));
    var style = stretchStyle();
    style.childGap = 4;
    return new Column(rows, style);
  }

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    if (browser.motedisEnabled) return MotedisCatalogPanel.build(app, context);
    if (browser.scheduleEnabled) return schedulePanel(app);
    if (browser.frameEnabled) return framePanel(app);
    if (browser.mountEnabled) return mountPanel(app, context);
    var browseStyle = stretchStyle();
    browseStyle.padding = new Insets(10, 10, 10, 10);
    browseStyle.childGap = 7;
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("EXTRUSION LIBRARY"))];
    rows.push(new Keyed("motedis", actionButton("Motedis catalog…", () -> {
      browser.motedisEnabled = true;
      browser.motedisError = null;
      browser.error = null;
      app.invalidateView();
    }, accessibilityLabel: "Motedis product catalog…")));
    rows.push(new Keyed("frame", actionButton("Build frame…", () -> {
      var current = app.session.extrusionFrameSettings();
      if (current != null) browser.loadFrame(current);
      browser.frameEnabled = true;
      browser.error = null;
      app.invalidateView();
    }, accessibilityLabel: "Build rectangular frame…")));
    rows.push(new Keyed("schedule", actionButton("Cut list & BOM…", () -> {
      browser.scheduleEnabled = true;
      browser.error = null;
      app.invalidateView();
    })));
    rows.push(new Keyed("search", new SearchField(browser.query, value -> {
      browser.query = compactDimensions(value);
      browser.error = null;
      app.invalidateView();
    }, null, "Search parts…")));
    var filterStyle = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    var series = [new SelectOption<String>("all", "All series", "")];
    for (id in ExtrusionCatalog.seriesIds()) series.push(new SelectOption<String>(id, id, id));
    rows.push(new Keyed("series", new Select<String>(series, browser.series, value -> {
      browser.series = value;
      browser.error = null;
      app.invalidateView();
    }, filterStyle, true, "Extrusion series")));
    var types = [new SelectOption<String>("all", "All parts", "")];
    for (item in [
      {id: "profile", label: "Profiles"},
      {id: "nut", label: "Slot nuts"},
      {id: "bracket", label: "Angle brackets"},
      {id: "cap", label: "End caps"}
    ]) types.push(new SelectOption<String>(item.id, item.label, item.id));
    rows.push(new Keyed("kind", new Select<String>(types, browser.kind, value -> {
      browser.kind = value;
      browser.error = null;
      app.invalidateView();
    }, filterStyle, true, "Part type")));
    var found = browser.filtered();
    rows.push(new Keyed("count", new Text(counted(found.length, "part"), null, tokens.textSecondary,
      TextStyleOverride.text(Length.px(12)))));
    var results:Array<Keyed> = [];
    for (entry in found) {
      var id = entry.id;
      results.push(new Keyed(id, actionButton(ExtrusionBrowser.label(entry), () -> {
        browser.select(id);
        app.invalidateView();
      }, true, ButtonVariant.Secondary, id == browser.selectedId)));
    }
    var listStyle = stretchStyle();
    listStyle.childGap = 4;
    if (results.length == 0) {
      rows.push(new Keyed("empty", new Text("No matching parts.")));
      if (browser.series != "" || browser.kind != "") rows.push(new Keyed("clear-filters",
        actionButton("Show all series and types", () -> {
          browser.series = "";
          browser.kind = "";
          browser.error = null;
          app.invalidateView();
        })));
    } else {
      var listViewport = stretchStyle();
      listViewport.height = LayoutAxis.fixed(Math.min(RESULTS_HEIGHT, results.length * 40));
      rows.push(new Keyed("results:" + browser.query + ":" + browser.series + ":" + browser.kind,
        new ScrollView(new Column(results, listStyle), listViewport)));
    }

    var selected = browser.selection(), lock = lockReason(app);
    var actions:Array<Keyed> = [];
    var previewError:Null<String> = null;
    if (selected == null) actions.push(new Keyed("selection",
      note("Select a part to preview and insert.", tokens.textSecondary)));
    else {
      try {
        var mesh = browser.shownPreview();
        if (mesh != null) rows.push(new Keyed("preview:" + selected.id, preview(mesh, "Selected component preview")));
      } catch (failure:Exception) previewError = "Could not preview part: " + '$failure';
      actions.push(new Keyed("selected", note(ExtrusionBrowser.label(selected), tokens.textSecondary)));
      if (selected.kind == "profile") {
        actions.push(new Keyed("length-label", note("Cut length (mm, or with a unit such as 1.2 m)",
          tokens.textSecondary)));
        actions.push(new Keyed("length", inputField(browser.lengthText, value -> {
          browser.lengthText = value;
          browser.previewPending = true;
          browser.error = null;
          app.invalidateView();
        }, "Cut length (mm)", onSubmit: _ -> {
          browser.applyPreview();
          app.invalidateView();
        })));
        if (!browser.canInsert()) actions.push(new Keyed("length-error",
          note("Enter a positive cut length in mm.", tokens.danger)));
        else if (browser.previewPending) actions.push(new Keyed("length-pending",
          actionButton("Update preview (Enter)", () -> {
            browser.applyPreview();
            app.invalidateView();
          })));
      }
    }
    if (selected != null && (selected.kind == "nut" || selected.kind == "bracket" || selected.kind == "cap")) {
      actions.push(new Keyed("mount-mode",
        guardedButton(selected.kind == "cap" ? "Mount to end…" : "Mount to slot…", () -> {
          browser.mountExistingId = "";
          browser.mountEnabled = true;
          browser.previewPending = false;
          browser.error = null;
          try browser.useTarget(app.scene, app.scene.selectedId) catch (_:Exception) {
            // The selection is not an extrusion; the panel asks for a target.
          }
          app.invalidateView();
        }, lock)));
    }
    var insertReason = lock != null ? lock
      : selected == null ? "Select a part first."
      : !browser.canInsert() ? "Enter a positive cut length first."
      : previewError != null && !browser.previewPending ? "This part could not be built. See the message below." : null;
    actions.push(new Keyed("insert",
      guardedButton("Insert part", () -> perform(app, false), insertReason, ButtonVariant.Primary)));
    var repeats = browser.lastLabel();
    actions.push(new Keyed("repeat", guardedButton("Repeat last", () -> perform(app, true),
      lock != null ? lock : repeats == null ? "Insert a part first." : null)));
    if (repeats != null) actions.push(new Keyed("repeat-label",
      note("Repeat last inserts: " + repeats, tokens.textSecondary, 11)));
    if (previewError != null) actions.push(new Keyed("preview-error", note(previewError, tokens.danger)));
    var error = browser.error;
    if (error != null) actions.push(new Keyed("error", note(error, tokens.danger)));
    if (lock != null) actions.push(new Keyed("locked", lockView(app, context, lock)));

    var sourced = selected != null && selected.kind == "profile"
      && machinekit.extrusion.SupplierExtrusions.has(selected.values.token("profile"));
    rows.push(new Keyed("accuracy", note(sourced
      ? "Nominal supplier CAD section. Source and verification are in the Inspector."
      : "Generic geometry. Dimensions, sections and mass are approximate.", tokens.textSecondary, 11)));

    // The actions stay below the scrolling part, so a short dock never hides them behind the results.
    var actionStyle = stretchStyle();
    actionStyle.padding = new Insets(10, 6, 10, 10);
    actionStyle.childGap = 5;
    var panelStyle = ReferenceEditorApp.fillStyle();
    panelStyle.background = tokens.surface;
    return new Column([
      new Keyed("browse", new ScrollView(new Column(rows, browseStyle), ReferenceEditorApp.fillStyle())),
      new Keyed("actions", new Column(actions, actionStyle))
    ], panelStyle);
  }

  static function schedulePanel(app:ReferenceEditorApp):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(10, 10, 10, 10), childGap = 8};
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("CUT LIST & BOM"))];
    rows.push(new Keyed("back", actionButton("Back to library", () -> {
      browser.scheduleEnabled = false;
      browser.error = null;
      app.invalidateView();
    })));
    try {
      var current = new ExtrusionProjectSchedule(app.session), schedule = current.schedule;
      rows.push(new Keyed("totals",
        new Text(counted(schedule.memberCount, "cut profile") + " · " + schedule.totalLength + " mm total\n"
        + counted(schedule.componentCount, "itemized component"))));
      for (line in schedule.cutList()) rows.push(new Keyed(line.profile + ":" + line.length,
        new Text(line.quantity + " × " + line.profile + " · " + line.length + " mm", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      if (current.unitemized > 0) rows.push(new Keyed("unitemized",
        new Text(current.unitemized + " scene objects have no component recipe and are excluded.", null,
        tokens.textSecondary)));
      function exportButton(cuts:Bool):Void {
        var key = cuts ? "cut-list" : "bom";
        rows.push(new Keyed(key, guardedButton(cuts ? "Export cut list CSV…" : "Export BOM CSV…", () -> {
          var chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport(cuts ? "Export extrusion cut list" : "Export project BOM", key + ".csv",
            (path, error) -> {
              if (error != null) browser.error = error;
              else if (path != null) {
                try {
                  var live = new ExtrusionProjectSchedule(app.session);
                  AtomicWrite.text(path, cuts ? live.schedule.cutCsv() : live.schedule.bomCsv());
                  app.log("Exported " + key + ": " + path);
                  browser.error = null;
                } catch (failure:Exception) browser.error = '$failure';
              }
              app.invalidateView();
            });
        }, schedule.componentCount == 0 ? "This project has no library parts to list." : fileReason(app),
          cuts ? ButtonVariant.Primary : ButtonVariant.Secondary, cuts ? null : "Export project BOM CSV…")));
      }
      exportButton(true);
      exportButton(false);
      rows.push(new Keyed("stock-heading", app.sectionHeading("STOCK CUTTING PLAN")));
      function stockInput(key:String, label:String, value:String, change:String->Void, ?placeholder:String):Void {
        rows.push(new Keyed(key + "-label", new Text(label)));
        rows.push(new Keyed(key + "-input", inputField(value, text -> {
          change(text);
          browser.error = null;
          app.invalidateView();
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
        var plan = stockPlan(browser, schedule);
        for (purchase in plan.purchases()) rows.push(new Keyed("purchase-" + purchase.profile + ":" + purchase.length,
          new Text("Buy " + purchase.quantity + " × " + purchase.profile + " · " + purchase.length + " mm")));
        rows.push(new Keyed("stock-totals", plan.bars.length == 0
          ? note("There are no profiles to cut. Insert one from the library first.", tokens.textSecondary)
          : new Text("Purchased: " + plan.purchasedLength + " mm\nKerf: " + plan.kerfLoss + " mm · scrap: "
          + plan.scrapLength + " mm\nReusable offcuts: " + plan.reusableLength + " mm")));
        for (i in 0...Math.min(100, plan.bars.length).toInt()) {
          var bar = plan.bars[i];
          rows.push(new Keyed("stock-bar-" + i,
            new Text("Bar " + (i + 1) + " · " + bar.profile + " · " + bar.length + " mm"
            + (bar.reused ? " offcut" : "") + "\n" + bar.cuts.join(" + ") + " mm · remainder " + bar.remaining
            + " mm", null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
        }
        if (plan.bars.length > 100) rows.push(new Keyed("stock-more",
          new Text("Showing the first 100 bars. Export includes every bar.")));
        rows.push(new Keyed("stock-export", guardedButton("Export plan CSV…", () -> {
          var chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport("Export stock cutting plan", "stock-cutting-plan.csv", (path, error) -> {
            if (error != null) browser.error = error;
            else if (path != null) try {
              var live = stockPlan(browser, new ExtrusionProjectSchedule(app.session).schedule);
              AtomicWrite.text(path, live.csv());
              browser.error = null;
              app.log("Exported stock cutting plan: " + path);
            } catch (failure:Exception) browser.error = '$failure';
            app.invalidateView();
          });
        }, plan.bars.length == 0 ? "There are no profiles to cut." : fileReason(app),
          accessibilityLabel: "Export stock cutting plan CSV…")));
      } catch (failure:Exception) rows.push(new Keyed("stock-error", note('$failure', tokens.danger)));
      rows.push(new Keyed("stock-method",
        new Text("Greedy plan; not guaranteed optimal. Offcuts are used first. Each cut consumes kerf except an exact remaining length. No end trimming is included. Settings and offcuts are planning inputs; exporting does not consume inventory.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
      rows.push(new Keyed("notes",
        new Text("Cut lengths exclude saw kerf and waste. The BOM includes authored library parts and present generated MachineKit components. Geometry and hardware accuracy follow their source recipes.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(new Keyed("validation", note('$failure', tokens.danger)));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error", note(error, tokens.danger)));
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  /** The cutting plan for the typed stock; throws one line for each field that holds no usable size. */
  static function stockPlan(browser:ExtrusionBrowser,
      schedule:machinekit.extrusion.ExtrusionSchedule):machinekit.extrusion.ExtrusionStockPlan {
    var problems:Array<String> = [];
    for (text in browser.stockLengths.split(",")) if (!isSize(text, false)) {
      problems.push("Available bar lengths: enter positive lengths in mm, separated by commas");
      break;
    }
    if (!isSize(browser.sawKerf, true)) problems.push("Saw kerf: enter 0 or a positive width in mm");
    if (!isSize(browser.reusableMinimum, true))
      problems.push("Minimum reusable offcut: enter 0 or a positive length in mm");
    for (record in browser.stockOffcuts.split(";")) {
      var fields = record.split(":");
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
    var value = Float.parse(text.trim()).unwrapOr(Math.NaN);
    return Math.isFinite(value) && (value > 0 || allowZero && value == 0);
  }

  /** `query` with sizes such as "20 × 40", "20 X 40" and "20*40" written "20x40", as the catalog's titles have them. */
  static function compactDimensions(query:String):String {
    var result = "", index = 0;
    while (index < query.length) {
      var next = afterDimensionSign(query, index);
      result += next < 0 ? query.charAt(index) : "x";
      index = next < 0 ? index + 1 : next;
    }
    return result;
  }

  /** Where the second number starts when only a multiplication sign and spaces part it from one ending at `start`, or -1. */
  static function afterDimensionSign(text:String, start:Int):Int {
    if (start == 0 || !isDigit(text, start - 1)) return -1;
    var index = start;
    while (index < text.length && text.charAt(index) == " ") index++;
    if (index == text.length || "×xX*".indexOf(text.charAt(index)) < 0) return -1;
    index++;
    while (index < text.length && text.charAt(index) == " ") index++;
    return isDigit(text, index) ? index : -1;
  }

  static function isDigit(text:String, index:Int):Bool
    return index < text.length && "0123456789".indexOf(text.charAt(index)) >= 0;

  static function framePanel(app:ReferenceEditorApp):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(10, 10, 10, 10), childGap = 8};
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("RECTANGULAR FRAME"))];
    rows.push(new Keyed("back", actionButton("Back to library", () -> {
      browser.frameEnabled = false;
      browser.error = null;
      app.invalidateView();
    })));
    var current = app.session.extrusionFrameSettings();
    if (current != null) {
      final currentFrame = current;
      rows.push(new Keyed("current-settings",
        new Text("Current: " + currentFrame.width + " × " + currentFrame.depth + " × " + currentFrame.height
        + " mm · " + currentFrame.profile)));
      rows.push(new Keyed("load", actionButton("Load dimensions", () -> {
        browser.loadFrame(currentFrame);
        app.invalidateView();
      }, accessibilityLabel: "Load current frame dimensions")));
    }
    var options = [for (id in ExtrusionCatalog.seriesIds())
      new SelectOption<String>(id, id + " · fully open single cell", id + "-1x1")];
    options.push(new SelectOption<String>("motedis", "Motedis 20 × 20 · supplier CAD", "MOTEDIS-20x20-I5"));
    var selectStyle = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    rows.push(new Keyed("profile", new Select<String>(options, browser.frameProfile, value -> {
      browser.frameProfile = value;
      app.invalidateView();
    }, selectStyle, true, "Frame profile")));
    if (current != null) rows.push(new Keyed("proposal", new Text("Proposed dimensions")));
    function dimension(key:String, label:String, value:String, change:String->Void):Void {
      rows.push(new Keyed(key + "-label", new Text(label + " (mm)")));
      rows.push(new Keyed(key, inputField(value, next -> {
        change(next);
        browser.error = null;
        app.invalidateView();
      }, label + " in mm")));
    }
    dimension("width", "Outside width", browser.frameWidth, value -> browser.frameWidth = value);
    dimension("depth", "Outside depth", browser.frameDepth, value -> browser.frameDepth = value);
    dimension("height", "Post height", browser.frameHeight, value -> browser.frameHeight = value);
    var valid = false, unchanged = false;
    try {
      var proposed = browser.frame();
      valid = true;
      unchanged = current != null && proposed.profile == current.profile && proposed.width == current.width
        && proposed.depth == current.depth && proposed.height == current.height;
      rows.push(new Keyed("summary",
        new Text("12 cut profiles · 16 brackets\n32 nuts · 32 screws · 8 caps\nDimensions cover the stock; caps add 2 mm at each post end.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(new Keyed("validation", note('$failure', tokens.danger)));
    if (current != null) {
      var problems:Array<String> = [];
      if (valid) try problems = app.session.extrusionFrameProblems(browser.frame()) catch (failure:Exception)
        problems = ['$failure'];
      if (valid && problems.length == 0) rows.push(new Keyed("attachment-preview",
        new Text("Attachment preview: all mounted accessories remain compatible.")));
      for (i in 0...problems.length) rows.push(new Keyed("attachment-problem-" + i,
        note(problems[i], tokens.danger)));
      rows.push(new Keyed("apply", guardedButton("Apply to current frame", () -> {
        try {
          app.session.resizeExtrusionFrame(browser.frame());
          browser.error = null;
          app.invalidateView();
        } catch (failure:Exception) {
          browser.error = '$failure';
          app.invalidateView();
        }
      }, !valid ? "Correct the frame dimensions first."
        : problems.length > 0 ? "Move or detach the attachments listed above first."
        : unchanged ? "The frame already has these dimensions." : lockReason(app),
        ButtonVariant.Primary)));
      rows.push(new Keyed("attachment-note",
        new Text("Incompatible attachments must be moved along their slot or detached before applying. Resizing is one undoable edit.")));
    }
    rows.push(new Keyed("create", guardedButton("Create frame…", () -> createFrameProject(app),
      !valid ? "Correct the frame dimensions first."
      : app.simulation.isActive() ? HierarchyPanel.SIMULATION_LOCK_HINT : fileReason(app),
      current == null ? ButtonVariant.Primary : ButtonVariant.Secondary, "Create new frame project…")));
    if (!app.isEmptyUntitledTab()) rows.push(new Keyed("create-note",
      note("The new project opens in its own tab. " + documentName(app) + " stays open.", tokens.textSecondary)));
    rows.push(new Keyed("note",
      new Text("Creates a fixed-joint assembly with matching hardware. No load capacity is certified.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error", note(error, tokens.danger)));
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  /** The open document's name as its tab shows it; a generated project has only a reference, not a path. */
  static function documentName(app:ReferenceEditorApp):String {
    var project = app.session.projectReference;
    return app.session.path == null && project != null ? std.fs.Path.of(project).name() ?? project
      : app.session.label();
  }

  /** Saves the frame and opens it in the tab New would use, so it never replaces the open document. */
  static function createFrameProject(app:ReferenceEditorApp):Void {
    var browser = app.extrusionBrowser, chooser = app.files;
    if (chooser == null) return;
    browser.error = null;
    var plan = browser.frame();
    chooser.chooseExport("Save generated frame", "Extrusion frame.mtrg", (path, error) -> {
      if (error != null) browser.error = error;
      else if (path != null) try saveFrameProject(app, plan, path) catch (failure:Exception)
        browser.error = '$failure';
      app.invalidateView();
    });
  }

  /** Writes `plan` to `path` and opens it in the active tab when that is empty, otherwise in a new one. */
  static function saveFrameProject(app:ReferenceEditorApp,
      plan:machinekit.extrusion.ExtrusionFrameBuilder, path:String):Void {
    if (!path.toLowerCase().endsWith(".mtrg")) throw "Save the generated frame with a .mtrg extension";
    for (tab in app.openTabs) if (tab.session.path == path || tab.session.projectReference == path)
      throw "That file is open in a tab. Save the new frame under another name.";
    var waiting = app.simulation.isActive() ? HierarchyPanel.SIMULATION_LOCK_HINT : pendingReason(app);
    if (waiting != null) throw waiting;
    var bytes = materia.project.SceneArtifact.encode(plan.artifact());
    var generated = new app.ProjectArtifactLoader().load(bytes);
    AtomicWrite.bytes(path, bytes);
    if (app.isEmptyUntitledTab()) {
      app.session.openGeneratedProject(generated, path);
      app.documentChanged();
    } else app.installInNewTab(target -> target.openGeneratedProject(generated, path));
    app.showDocument();
    app.commands.execute("scene.fit-all");
  }

  static function mountPanel(app:ReferenceEditorApp, context:BuildContext):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = new Insets(10, 10, 10, 10),
      childGap = 7,
      background = tokens.surface
    };
    var selected = browser.selection();
    var cap = browser.mountExistingId != "" ? browser.accessory().kind == "cap" : selected != null
      && selected.kind == "cap";
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading(cap ? "MOUNT TO END" : "MOUNT TO SLOT"))];
    rows.push(new Keyed("part", new Text(browser.mountExistingId != "" ? browser.accessory().description
      : selected == null ? "Choose a slot accessory" : ExtrusionBrowser.label(selected))));
    rows.push(new Keyed("back", actionButton("Cancel / choose another part", () -> {
      var viewport = app.perspectiveViewport;
      if (viewport != null) viewport.cancelExtrusionPick();
      browser.mountEnabled = false;
      browser.mountExistingId = "";
      browser.previewPending = false;
      browser.error = null;
      app.invalidateView();
    })));
    var target = app.scene.object(browser.mountTarget), lock = lockReason(app);
    rows.push(new Keyed("target", new Text(target == null ? "Choose a target profile." : "Target: " + target.label,
      null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    rows.push(new Keyed("use-selection", actionButton("Use selected profile", () -> {
      try browser.useTarget(app.scene,
        app.scene.selectedId) catch (failure:Exception) browser.error = '$failure';
      app.invalidateView();
    })));
    rows.push(new Keyed("pick-slot", guardedButton(browser.picking ? "Picking… (Esc cancels)"
      : cap ? "Pick profile end in viewport" : "Pick profile slot in viewport", () -> {
        var viewport = app.perspectiveViewport;
        if (viewport == null || !app.canEditObjects()) return;
        viewport.beginExtrusionPick((id, point) -> {
          if (!app.canEditObjects()) return false;
          try {
            browser.pickTarget(app.scene, id, point);
            app.invalidateView();
            return true;
          } catch (failure:Exception) {
            browser.error = '$failure';
            app.invalidateView();
            return false;
          }
        }, () -> {
          browser.picking = false;
          app.invalidateView();
        });
        browser.picking = true;
        browser.error = null;
        app.invalidateView();
      }, app.perspectiveViewport == null ? "Open the 3D view first." : lock)));
    var filterStyle = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    if (cap) {
      rows.push(new Keyed("end", new Select<Int>([
        new SelectOption<Int>("0", "Start end", 0),
        new SelectOption<Int>("1", "Finish end", 1)
      ], browser.mountEnd, value -> {
        browser.mountEnd = value;
        browser.previewPending = false;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile end")));
    } else {
      var faceOptions:Array<SelectOption<Int>> = [];
      var slotOptions:Array<SelectOption<Int>> = [];
      try {
        var profile = app.scene.extrusionPlacement.target(browser.mountTarget).member.section;
        var accessory = browser.accessory();
        var units = accessory.kind == "bracket" ? accessory.units : 1;
        for (face in 0...4) faceOptions.push(new SelectOption<Int>('$face',
          ["+X face", "+Y face", "−X face", "−Y face"][face], face,
          profile.isOpen(face) && profile.slotCount(face) >= units));
        var count = profile.slotCount(browser.mountFace) - units + 1;
        for (slot in 0...count) slotOptions.push(new SelectOption<Int>('$slot',
          units == 1 ? "Slot " + (slot + 1) : "Slots " + (slot + 1) + " + " + (slot + 2), slot));
      } catch (_:Exception) {
        // No profile to mount to yet: the face and slot lists stay empty.
      }
      rows.push(new Keyed("face", new Select<Int>(faceOptions, browser.mountFace, value -> {
        browser.mountFace = value;
        browser.mountSlot = 0;
        browser.previewPending = false;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile face")));
      rows.push(new Keyed("slot", new Select<Int>(slotOptions, browser.mountSlot, value -> {
        browser.mountSlot = value;
        browser.previewPending = false;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile slot")));
      rows.push(new Keyed("position-label", new Text("Distance from start (mm)", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      rows.push(new Keyed("position", inputField(browser.mountDistance, value -> {
        browser.mountDistance = value;
        browser.previewPending = true;
        browser.error = null;
        app.invalidateView();
      }, "Distance from profile start in mm", onSubmit: _ -> {
        browser.applyPreview(app.scene);
        app.invalidateView();
      })));
    }
    var valid = false;
    try {
      browser.mountSpec(app.scene);
      var mesh = browser.shownPreview(app.scene);
      if (mesh != null) rows.push(new Keyed("fit:" + browser.selectedId, preview(mesh, "Mount fit preview")));
      rows.push(new Keyed("fit-caption", note(browser.previewPending
        ? "The preview shows the previous position. Press Enter in the distance field to update it."
        : "Local section at the mounting position", tokens.textSecondary, 11)));
      valid = true;
    } catch (failure:Exception) {
      rows.push(new Keyed("fit-error", note('$failure', tokens.danger)));
    }
    rows.push(new Keyed("confirm", guardedButton(cap ? "Confirm fixed end mate" : "Confirm fixed slot mate", () -> {
      var viewport = app.perspectiveViewport;
      if (viewport != null) viewport.cancelExtrusionPick();
      perform(app, false);
    }, lock != null ? lock : browser.picking ? "Finish picking in the 3D view first."
      : !valid ? "The part does not fit there. See the message above." : null, ButtonVariant.Primary)));
    if (lock != null) rows.push(new Keyed("locked", lockView(app, context, lock)));
    rows.push(new Keyed("note",
      new Text("The accessory follows its profile.\nConfirm adds one undoable assembly mate.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(11)))));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error",
      note(error, tokens.danger)));
    var viewportStyle = ReferenceEditorApp.fillStyle();
    viewportStyle.width = LayoutAxis.stretch();
    return new ScrollView(new Column(rows, style), viewportStyle);
  }

  static function perform(app:ReferenceEditorApp, repeat:Bool):Void {
    if (!app.canEditObjects() || !app.scene.canCreate()) return;
    try {
      if (app.extrusionBrowser.insert(app.scene, repeat)) {
        var inserted = app.extrusionBrowser.last;
        if (inserted == null || inserted.mate == null) app.commands.execute("scene.frame-selected");
        app.log("Inserted extrusion library part");
      }
    } catch (failure:Exception) {
      app.extrusionBrowser.error = '$failure';
      app.log("Could not insert part: " + failure);
    }
    app.invalidateView();
  }

  /** Orthographic shaded projection of the generated tessellation, with no retained CAD handles. */
  static function preview(mesh:cadkit.Mesh, label:String):View {
    var points:Array<{x:Float, y:Float, depth:Float}> = [];
    var minX = 1e30, minY = 1e30, maxX = -1e30, maxY = -1e30;
    for (i in 0...mesh.vertexCount) {
      var x = mesh.vertices.getDouble(i * 24);
      var y = mesh.vertices.getDouble(i * 24 + 8);
      var z = mesh.vertices.getDouble(i * 24 + 16);
      var p = {x: 0.866 * (x - y), y: 0.5 * (x + y) - z, depth: x + y + z};
      points.push(p);
      minX = Math.min(minX, p.x);
      maxX = Math.max(maxX, p.x);
      minY = Math.min(minY, p.y);
      maxY = Math.max(maxY, p.y);
    }
    var triangles:Array<{indices:Array<Int>, depth:Float, shade:Float}> = [];
    for (i in 0...(mesh.indexCount / 3).toInt()) {
      var indices = [for (j in 0...3) mesh.indices.getInt32((i * 3 + j) * 4)];
      var shade = 0.55 + 0.3 * Math.abs(mesh.normals.getDouble(indices[0] * 24 + 16));
      triangles.push({
        indices: indices,
        depth: (points[indices[0]].depth + points[indices[1]].depth + points[indices[2]].depth) / 3,
        shade: shade
      });
    }
    triangles.sort((a, b) -> a.depth < b.depth ? -1 : a.depth > b.depth ? 1 : 0);
    var style = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(130)};
    return new CanvasView((canvas, geometry) -> {
      var scale = Math.min((geometry.width - 16) / Math.max(1e-6, maxX - minX),
        114 / Math.max(1e-6, maxY - minY));
      var dx = (geometry.width - (maxX - minX) * scale) / 2, dy = (130 - (maxY - minY) * scale) / 2;
      for (triangle in triangles) {
        var path = new PathBuilder();
        for (j in 0...3) {
          var p = points[triangle.indices[j]];
          var x = dx + (p.x - minX) * scale, y = dy + (p.y - minY) * scale;
          if (j == 0) path.moveTo(x, y);
          else path.lineTo(x, y);
        }
        path.close();
        canvas.fillTransient(path.build(), Color.rgba(triangle.shade * 0.78, triangle.shade * 0.85, triangle.shade, 1));
      }
    }, style, label, false);
  }
}
