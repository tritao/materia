package app.editor.extrusion;

import app.Main.ReferenceEditorApp;
import app.project.ProjectArtifactLoader;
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
class ExtrusionLibraryPanel {
  /** About five results, which scroll inside the panel. */
  static inline final RESULTS_HEIGHT = 200.0;

  static function stretchStyle():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.stretch();
    return style;
  }

  static function actionButton(label:String,
      onClick:() -> Void,
      enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Secondary,
      selected:Bool = false,
      ?accessibilityLabel:String):Button {
    // A narrow dock shortens a long label instead of cutting it off; the accessible name stays whole.
    return Button(label, stretchStyle(), onClick, enabled, variant, selected, ellipsizeLabel: true,
      accessibilityLabel:);
  }

  /**
   * A full-width action that `reason`, when there is one, keeps off and explains on hover and keyboard focus. Without
   * one, hovering tells the whole name of an action the panel is too narrow for.
   */
  public static function guardedButton(label:String,
      onClick:() -> Void,
      reason:Null<String>,
      variant:ButtonVariant = ButtonVariant.Secondary,
      ?accessibilityLabel:String):View {
    final button = actionButton(label, onClick, reason == null, variant, false, accessibilityLabel);
    return Tooltip(button, Text(reason ?? accessibilityLabel ?? label), placement: TooltipPlacement.Below,
      fillAnchor: true, onlyWhenTruncated: reason == null);
  }

  /** "1 part", "2 parts". */
  public static function counted(count:Int, noun:String):String return '$count $noun' + (count == 1 ? "" : "s");

  /**
   * A text field in the inspector's box, which keeps its height while it is empty: a field without a box is as tall as
   * its text, and disappears with it.
   */
  static function inputField(value:String, onChange:(String) -> Void, label:String, ?placeholder:String,
      ?onSubmit:(String) -> Void):TextField
    return TextField(value, onChange, fieldStyle(), label, placeholder:, classes: [PropertyEditor.InputClass],
      onSubmit:);

  /** Text that wraps at the panel's width. */
  public static function note(text:String, color:Color, size:Float = 12):Text
    return Text(text, stretchStyle(), color, TextStyleOverride.combine(TextStyleOverride.text(Length.px(size)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));

  /** Fills a narrow dock and stops growing in a wide one. */
  static function fieldStyle():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.grow(0, 360);
    return style;
  }

  /** Why the kind of document that is open can never take an extrusion, or null for a scene. */
  static function documentLock(app:ReferenceEditorApp):Null<String> {
    if (app.scene.part != null) return "This document is a single part. Extrusions can be added to scene documents.";
    if (app.session.scriptOwnership != null)
      return "A script generates this scene, so parts cannot be added by hand. Extrusions can be added to scene documents.";
    return app.activeDomain()?.genericObjectEditLockReason(app.session);
  }

  /** Why the scene cannot take a part now, or null when it can. */
  public static function lockReason(app:ReferenceEditorApp):Null<String> {
    if (app.simulation.isActive()) return HierarchyPanel.SIMULATION_LOCK_HINT;
    if (app.kinematicPreview != null) return "A geometry preview is open. Close it to edit the scene.";
    final document = documentLock(app);
    if (document != null) return document;
    final pending = pendingReason(app);
    if (pending != null) return pending;
    if (!app.canEditObjects()) return "Finish the current drag first.";
    return app.scene.canCreate() ? null : "This scene has reached its limit of 10,000 objects.";
  }

  /** What the document is waiting for, or null when it can take an action. */
  static function pendingReason(app:ReferenceEditorApp):Null<String> {
    if (!app.documents.blocked()) return null;
    final busy = app.documents.busy;
    return busy != null && busy() ? "Wait for the project to finish loading." : "Answer the open dialog first.";
  }

  /** Why a file chooser cannot open now, or null when it can. */
  public static function fileReason(app:ReferenceEditorApp):Null<String>
    return app.files == null ? "This needs the desktop app's file chooser." : pendingReason(app);

  static function lockView(app:ReferenceEditorApp, context:BuildContext, reason:String):View {
    if (app.simulation.isActive()) return HierarchyPanel.simulationLockHint(app, context);
    final rows:Array<Keyed> = [Keyed("reason", note(reason, app.appearance.theme.tokens.textSecondary))];
    if (documentLock(app) != null) {
      rows.push(Keyed("new-scene",
        guardedButton("New scene", () -> app.project.TabSessionController.requestNewInTab(app), pendingReason(app))));
    }
    final style = stretchStyle();
    style.childGap = 4;
    return Column(rows, style);
  }

  static function buildBrowseRows(app:ReferenceEditorApp, browser:ExtrusionBrowser,
      tokens:haxeon.ui.theme.ThemeTokens):Array<Keyed> {
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("EXTRUSION LIBRARY")),
      Keyed("motedis", actionButton("Motedis catalog…", () -> {
        browser.motedisEnabled = true;
        browser.motedisError = null;
        browser.error = null;
        app.invalidateView();
      }, accessibilityLabel: "Motedis product catalog…")),
        Keyed("frame", actionButton("Build frame…", () -> {
      final current = app.session.extrusionFrameSettings();
      if (current != null) browser.loadFrame(current);
      browser.frameEnabled = true;
      browser.error = null;
      app.invalidateView();
    }, accessibilityLabel: "Build rectangular frame…")),
      Keyed("schedule", actionButton("Cut list & BOM…", () -> {
      browser.scheduleEnabled = true;
      browser.error = null;
      app.invalidateView();
    })),
      Keyed("search", SearchField(browser.query, value -> {
      browser.query = value;
      browser.error = null;
      app.invalidateView();
    }, null, "Search parts…"))];
    final filterStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    final series = [SelectOption<String>("all", "All series", "")];
    for (id in ExtrusionCatalog.seriesIds()) series.push(SelectOption<String>(id, id, id));
    rows.push(Keyed("series", Select<String>(series, browser.series, value -> {
      browser.series = value;
      browser.error = null;
      app.invalidateView();
    }, filterStyle, true, "Extrusion series")));
    final types = [SelectOption<String>("all", "All parts", "")];
    for (item in [
      {id: "profile", label: "Profiles"},
      {id: "nut", label: "Slot nuts"},
      {id: "bracket", label: "Angle brackets"},
      {id: "cap", label: "End caps"}
    ]) {
      types.push(SelectOption<String>(item.id, item.label, item.id));
    }
    rows.push(Keyed("kind", Select<String>(types, browser.kind, value -> {
      browser.kind = value;
      browser.error = null;
      app.invalidateView();
    }, filterStyle, true, "Part type")));
    final found = browser.filtered();
    rows.push(Keyed("count", Text(counted(found.length, "part"), null, tokens.textSecondary,
      TextStyleOverride.text(Length.px(12)))));
    final results:Array<Keyed> = [];
    for (entry in found) {
      final id = entry.id;
      results.push(Keyed(id, actionButton(ExtrusionBrowser.label(entry), () -> {
        browser.select(id);
        app.invalidateView();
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
            app.invalidateView();
          })));
      }
    } else {
      final listStyle = stretchStyle();
      listStyle.childGap = 4;
      final listViewport = stretchStyle();
      listViewport.height = LayoutAxis.fixed(Math.min(RESULTS_HEIGHT, results.length * 40));
      rows.push(Keyed("results:" + browser.query + ":" + browser.series + ":" + browser.kind,
        ScrollView(Column(results, listStyle), listViewport)));
    }
    return rows;
  }

  static function buildActionRows(app:ReferenceEditorApp, context:BuildContext, browser:ExtrusionBrowser,
      selected:Null<machinekit.extrusion.ExtrusionLibrary.ExtrusionLibraryEntry>, previewError:Null<String>,
      tokens:haxeon.ui.theme.ThemeTokens):Array<Keyed> {
    final lock = lockReason(app);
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
          app.invalidateView();
        }, "Cut length (mm)", onSubmit: _ -> {
          browser.applyPreview();
          app.invalidateView();
        })));
        if (!browser.canInsert()) {
          actions.push(Keyed("length-error",
            note("Enter a positive cut length in mm.", tokens.danger)));
        }
        else if (browser.previewPending) {
          actions.push(Keyed("length-pending",
            actionButton("Update preview (Enter)", () -> {
              browser.applyPreview();
              app.invalidateView();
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
          try browser.useTarget(app.scene, app.scene.selectedId) catch (_:Exception) {
            // The selection is not an extrusion; the panel asks for a target.
          }
          app.invalidateView();
        }, lock)));
    }
    final insertReason = lock ?? (selected == null ? "Select a part first."
      : !browser.canInsert() ? "Enter a positive cut length first."
      : previewError != null && !browser.previewPending
      ? "This part could not be built. See the message below." : null);
    actions.push(Keyed("insert",
      guardedButton("Insert part", () -> perform(app, false), insertReason, ButtonVariant.Primary)));
    final repeats = browser.lastLabel();
    actions.push(Keyed("repeat", guardedButton("Repeat last", () -> perform(app, true),
      lock ?? (repeats == null ? "Insert a part first." : null))));
    if (repeats != null) {
      actions.push(Keyed("repeat-label",
        note("Repeat last inserts: " + repeats, tokens.textSecondary, 11)));
    }
    if (previewError != null) actions.push(Keyed("preview-error", note(previewError, tokens.danger)));
    if (browser.error != null) actions.push(Keyed("error", note(browser.error, tokens.danger)));
    if (lock != null) actions.push(Keyed("locked", lockView(app, context, lock)));
    return actions;
  }

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final browser = app.extrusionBrowser;
    final tokens = app.appearance.theme.tokens;
    if (browser.motedisEnabled) return MotedisCatalogPanel.build(app, context);
    if (browser.scheduleEnabled) return schedulePanel(app);
    if (browser.frameEnabled) return framePanel(app);
    if (browser.mountEnabled) return mountPanel(app, context);
    final rows = buildBrowseRows(app, browser, tokens);
    final selected = browser.selection();
    var previewError:Null<String> = null;
    if (selected != null) {
      try {
        final mesh = browser.shownPreview();
        if (mesh != null) rows.push(Keyed("preview:" + selected.id, preview(mesh, "Selected component preview")));
      } catch (failure:Exception) previewError = "Could not preview part: " + '$failure';
    }
    final sourced = selected != null && selected.kind == "profile"
      && machinekit.extrusion.SupplierExtrusions.has(selected.values.token("profile"));
    rows.push(Keyed("accuracy", note(sourced
      ? "Nominal supplier CAD section. Source and verification are in the Inspector."
      : "Generic geometry. Dimensions, sections and mass are approximate.", tokens.textSecondary, 11)));
    final actions = buildActionRows(app, context, browser, selected, previewError, tokens);

    final browseStyle = stretchStyle();
    browseStyle.padding = Insets(10, 10, 10, 10);
    browseStyle.childGap = 7;
    // The actions stay below the scrolling part, so a short dock never hides them behind the results.
    final actionStyle = stretchStyle();
    actionStyle.padding = Insets(10, 6, 10, 10);
    actionStyle.childGap = 5;
    final panelStyle = ReferenceEditorApp.fillStyle();
    panelStyle.background = tokens.surface;
    return Column([
      Keyed("browse", ScrollView(Column(rows, browseStyle), ReferenceEditorApp.fillStyle())),
      Keyed("actions", Column(actions, actionStyle))
    ], panelStyle);
  }

  static function schedulePanel(app:ReferenceEditorApp):View {
    final browser = app.extrusionBrowser;
    final tokens = app.appearance.theme.tokens;
    final style = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 8};
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("CUT LIST & BOM"))];
    rows.push(Keyed("back", actionButton("Back to library", () -> {
      browser.scheduleEnabled = false;
      browser.error = null;
      app.invalidateView();
    })));
    try {
      final current = ExtrusionProjectSchedule(app.session);
      final schedule = current.schedule;
      rows.push(Keyed("totals",
        Text(counted(schedule.memberCount, "cut profile") + " · " + schedule.totalLength + " mm total\n"
        + counted(schedule.componentCount, "itemized component"))));
      for (line in schedule.cutList()) {
        rows.push(Keyed(line.profile + ":" + line.length,
          Text(line.quantity + " × " + line.profile + " · " + line.length + " mm", null, tokens.textSecondary,
          TextStyleOverride.text(Length.px(12)))));
      }
      if (current.unitemized > 0) {
        rows.push(Keyed("unitemized",
          Text(current.unitemized + " scene objects have no component recipe and are excluded.", null,
          tokens.textSecondary)));
      }
      function exportButton(cuts:Bool):Void {
        final key = cuts ? "cut-list" : "bom";
        rows.push(Keyed(key, guardedButton(cuts ? "Export cut list CSV…" : "Export BOM CSV…", () -> {
          final chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport(cuts ? "Export extrusion cut list" : "Export project BOM", key + ".csv",
            (path, error) -> {
              if (error != null) browser.error = error;
              else if (path != null) {
                try {
                  final live = ExtrusionProjectSchedule(app.session);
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
      rows.push(Keyed("stock-heading", app.sectionHeading("STOCK CUTTING PLAN")));
      function stockInput(key:String, label:String, value:String, change:(String) -> Void, ?placeholder:String):Void {
        rows.push(Keyed(key + "-label", Text(label)));
        rows.push(Keyed(key + "-input", inputField(value, text -> {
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
        final plan = stockPlan(browser, schedule);
        for (purchase in plan.purchases()) {
          rows.push(Keyed("purchase-" + purchase.profile + ":" + purchase.length,
            Text("Buy " + purchase.quantity + " × " + purchase.profile + " · " + purchase.length + " mm")));
        }
        rows.push(Keyed("stock-totals", plan.bars.length == 0
          ? note("There are no profiles to cut. Insert one from the library first.", tokens.textSecondary)
          : Text("Purchased: " + plan.purchasedLength + " mm\nKerf: " + plan.kerfLoss + " mm · scrap: "
          + plan.scrapLength + " mm\nReusable offcuts: " + plan.reusableLength + " mm")));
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
          final chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport("Export stock cutting plan", "stock-cutting-plan.csv", (path, error) -> {
            if (error != null) browser.error = error;
            else if (path != null) {
              try {
                final live = stockPlan(browser, ExtrusionProjectSchedule(app.session).schedule);
                AtomicWrite.text(path, live.csv());
                browser.error = null;
                app.log("Exported stock cutting plan: " + path);
              } catch (failure:Exception) browser.error = '$failure';
            }
            app.invalidateView();
          });
        }, plan.bars.length == 0 ? "There are no profiles to cut." : fileReason(app),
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
    return ScrollView(Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  /** The cutting plan for the typed stock; throws one line for each field that holds no usable size. */
  static function stockPlan(browser:ExtrusionBrowser,
      schedule:machinekit.extrusion.ExtrusionSchedule):machinekit.extrusion.ExtrusionStockPlan {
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

  static function framePanel(app:ReferenceEditorApp):View {
    final browser = app.extrusionBrowser;
    final tokens = app.appearance.theme.tokens;
    final style = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 8};
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("RECTANGULAR FRAME"))];
    rows.push(Keyed("back", actionButton("Back to library", () -> {
      browser.frameEnabled = false;
      browser.error = null;
      app.invalidateView();
    })));
    final current = app.session.extrusionFrameSettings();
    if (current != null) {
      final currentFrame = current;
      rows.push(Keyed("current-settings",
        Text("Current: " + currentFrame.width + " × " + currentFrame.depth + " × " + currentFrame.height
        + " mm · " + currentFrame.profile)));
      rows.push(Keyed("load", actionButton("Load dimensions", () -> {
        browser.loadFrame(currentFrame);
        app.invalidateView();
      }, accessibilityLabel: "Load current frame dimensions")));
    }
    final options = [for (id in ExtrusionCatalog.seriesIds())
      SelectOption<String>(id, id + " · fully open single cell", id + "-1x1")];
    options.push(SelectOption<String>("motedis", "Motedis 20 × 20 · supplier CAD", "MOTEDIS-20x20-I5"));
    final selectStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    rows.push(Keyed("profile", Select<String>(options, browser.frameProfile, value -> {
      browser.frameProfile = value;
      app.invalidateView();
    }, selectStyle, true, "Frame profile")));
    if (current != null) rows.push(Keyed("proposal", Text("Proposed dimensions")));
    function dimension(key:String, label:String, value:String, change:(String) -> Void):Void {
      rows.push(Keyed(key + "-label", Text(label + " (mm)")));
      rows.push(Keyed(key, inputField(value, next -> {
        change(next);
        browser.error = null;
        app.invalidateView();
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
        try problems = app.session.extrusionFrameProblems(browser.frame()) catch (failure:Exception)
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
      rows.push(Keyed("attachment-note",
        Text("Incompatible attachments must be moved along their slot or detached before applying. Resizing is one undoable edit.")));
    }
    rows.push(Keyed("create", guardedButton("Create frame…", () -> createFrameProject(app),
      !valid ? "Correct the frame dimensions first."
      : app.simulation.isActive() ? HierarchyPanel.SIMULATION_LOCK_HINT : fileReason(app),
      current == null ? ButtonVariant.Primary : ButtonVariant.Secondary, "Create new frame project…")));
    if (!app.project.TabSessionController.isEmptyUntitledTab(app)) {
      rows.push(Keyed("create-note",
        note("The new project opens in its own tab. " + documentName(app) + " stays open.", tokens.textSecondary)));
    }
    rows.push(Keyed("note",
      Text("Creates a fixed-joint assembly with matching hardware. No load capacity is certified.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    final error = browser.error;
    if (error != null) rows.push(Keyed("error", note(error, tokens.danger)));
    return ScrollView(Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  /** The open document's name as its tab shows it; a generated project has only a reference, not a path. */
  static function documentName(app:ReferenceEditorApp):String {
    final project = app.session.projectReference;
    return app.session.path == null && project != null ? std.fs.Path.of(project).name() ?? project
      : app.session.label();
  }

  /** Saves the frame and opens it in the tab New would use, so it never replaces the open document. */
  static function createFrameProject(app:ReferenceEditorApp):Void {
    final browser = app.extrusionBrowser;
    final chooser = app.files;
    if (chooser == null) return;
    browser.error = null;
    final plan = browser.frame();
    chooser.chooseExport("Save generated frame", "Extrusion frame.mtrg", (path, error) -> {
      if (error != null) browser.error = error;
      else if (path != null) {
        try saveFrameProject(app, plan, path) catch (failure:Exception)
          browser.error = '$failure';
      }
      app.invalidateView();
    });
  }

  /** Writes `plan` to `path` and opens it in the active tab when that is empty, otherwise in a new one. */
  static function saveFrameProject(app:ReferenceEditorApp,
      plan:machinekit.extrusion.ExtrusionFrameBuilder, path:String):Void {
    if (!path.toLowerCase().endsWith(".mtrg")) throw "Save the generated frame with a .mtrg extension";
    for (tab in app.openTabs) {
      if (tab.session.path == path || tab.session.projectReference == path)
        throw "That file is open in a tab. Save the new frame under another name.";
    }
    final waiting = app.simulation.isActive() ? HierarchyPanel.SIMULATION_LOCK_HINT : pendingReason(app);
    if (waiting != null) throw waiting;
    final bytes = materia.project.SceneArtifact.encode(plan.artifact());
    final generated = ProjectArtifactLoader().load(bytes);
    AtomicWrite.bytes(path, bytes);
    if (app.project.TabSessionController.isEmptyUntitledTab(app)) {
      app.session.openGeneratedProject(generated, path);
      app.documentChanged();
    } else {
      app.project.TabSessionController.installInNewTab(app, target -> target.openGeneratedProject(generated, path));
    }
    app.project.TabSessionController.showDocument(app);
    app.commands.execute("scene.fit-all");
  }

  static function mountPanel(app:ReferenceEditorApp, context:BuildContext):View {
    final browser = app.extrusionBrowser;
    final tokens = app.appearance.theme.tokens;
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = Insets(10, 10, 10, 10),
      childGap = 7,
      background = tokens.surface
    };
    final selected = browser.selection();
    final cap = browser.mountExistingId != "" ? browser.accessory().kind == "cap" : selected != null
      && selected.kind == "cap";
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading(cap ? "MOUNT TO END" : "MOUNT TO SLOT"))];
    rows.push(Keyed("part", Text(browser.mountExistingId != "" ? browser.accessory().description
      : selected == null ? "Choose a slot accessory" : ExtrusionBrowser.label(selected))));
    rows.push(Keyed("back", actionButton("Cancel / choose another part", () -> {
      final viewport = app.perspectiveViewport;
      viewport?.cancelExtrusionPick();
      browser.mountEnabled = false;
      browser.mountExistingId = "";
      browser.previewPending = false;
      browser.error = null;
      app.invalidateView();
    })));
    final target = app.scene.object(browser.mountTarget);
    final lock = lockReason(app);
    rows.push(Keyed("target", Text(target == null ? "Choose a target profile." : "Target: " + target.label,
      null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    rows.push(Keyed("use-selection", actionButton("Use selected profile", () -> {
      try browser.useTarget(app.scene,
        app.scene.selectedId) catch (failure:Exception) browser.error = '$failure';
      app.invalidateView();
    })));
    rows.push(Keyed("pick-slot", guardedButton(browser.picking ? "Picking… (Esc cancels)"
      : cap ? "Pick profile end in viewport" : "Pick profile slot in viewport", () -> {
        final viewport = app.perspectiveViewport;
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
    final filterStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(36)};
    if (cap) {
      rows.push(Keyed("end", Select<Int>([
        SelectOption<Int>("0", "Start end", 0),
        SelectOption<Int>("1", "Finish end", 1)
      ], browser.mountEnd, value -> {
        browser.mountEnd = value;
        browser.previewPending = false;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile end")));
    } else {
      final faceOptions:Array<SelectOption<Int>> = [];
      final slotOptions:Array<SelectOption<Int>> = [];
      try {
        final profile = app.scene.extrusionPlacement.target(browser.mountTarget).member.section;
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
        app.invalidateView();
      }, filterStyle, true, "Profile face")));
      rows.push(Keyed("slot", Select<Int>(slotOptions, browser.mountSlot, value -> {
        browser.mountSlot = value;
        browser.previewPending = false;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile slot")));
      rows.push(Keyed("position-label", Text("Distance from start (mm)", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      rows.push(Keyed("position", inputField(browser.mountDistance, value -> {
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
      final mesh = browser.shownPreview(app.scene);
      if (mesh != null) rows.push(Keyed("fit:" + browser.selectedId, preview(mesh, "Mount fit preview")));
      rows.push(Keyed("fit-caption", note(browser.previewPending
        ? "The preview shows the previous position. Press Enter in the distance field to update it."
        : "Local section at the mounting position", tokens.textSecondary, 11)));
      valid = true;
    } catch (failure:Exception) {
      rows.push(Keyed("fit-error", note('$failure', tokens.danger)));
    }
    rows.push(Keyed("confirm", guardedButton(cap ? "Confirm fixed end mate" : "Confirm fixed slot mate", () -> {
      final viewport = app.perspectiveViewport;
      viewport?.cancelExtrusionPick();
      perform(app, false);
    }, lock ?? (browser.picking ? "Finish picking in the 3D view first."
      : !valid ? "The part does not fit there. See the message above." : null), ButtonVariant.Primary)));
    if (lock != null) rows.push(Keyed("locked", lockView(app, context, lock)));
    rows.push(Keyed("note",
      Text("The accessory follows its profile.\nConfirm adds one undoable assembly mate.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(11)))));
    final error = browser.error;
    if (error != null) {
      rows.push(Keyed("error",
        note(error, tokens.danger)));
    }
    final viewportStyle = ReferenceEditorApp.fillStyle();
    viewportStyle.width = LayoutAxis.stretch();
    return ScrollView(Column(rows, style), viewportStyle);
  }

  static function perform(app:ReferenceEditorApp, repeat:Bool):Void {
    if (!app.canEditObjects() || !app.scene.canCreate()) return;
    try {
      if (app.extrusionBrowser.insert(app.scene, repeat)) {
        final inserted = app.extrusionBrowser.last;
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
