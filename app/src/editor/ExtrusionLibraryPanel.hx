package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Length;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.CanvasView;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.extrusion.ExtrusionCatalog;
import materia.project.AtomicWrite;

/** Docked library: filters, actual geometry preview, insertion and repeat. */
@:access(app.Main.ReferenceEditorApp) class ExtrusionLibraryPanel {
  static function stretchStyle():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    return style;
  }

  static function actionButton(label:String,
      onClick:Void->Void,
      enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Primary):Button {
    return new Button(label, stretchStyle(), onClick, enabled, variant);
  }

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    if (browser.motedisEnabled) return MotedisCatalogPanel.build(app, context);
    if (browser.scheduleEnabled) return schedulePanel(app);
    if (browser.frameEnabled) return framePanel(app);
    if (browser.mountEnabled) return mountPanel(app);
    var style = ReferenceEditorApp.fillStyle();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 7;
    style.background = tokens.surface;
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("EXTRUSION LIBRARY"))];
    rows.push(new Keyed("motedis", actionButton("Motedis product catalog…", () -> {
      browser.motedisEnabled = true;
      browser.error = null;
      app.invalidateView();
    })));
    rows.push(new Keyed("frame", actionButton("Build rectangular frame…", () -> {
      var current = app.session.extrusionFrameSettings();
      if (current != null) browser.loadFrame(current);
      browser.frameEnabled = true;
      browser.error = null;
      app.invalidateView();
    })));
    rows.push(new Keyed("schedule", actionButton("Cut list & BOM…", () -> {
      browser.scheduleEnabled = true;
      browser.error = null;
      app.invalidateView();
    })));
    rows.push(new Keyed("search", new SearchField(browser.query, value -> {
      browser.query = value;
      browser.error = null;
      app.invalidateView();
    }, null, "Search parts…")));
    var filterStyle = new LayoutStyle();
    filterStyle.width = LayoutAxis.stretch();
    filterStyle.height = LayoutAxis.fixed(36);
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
    rows.push(new Keyed("count", new Text(found.length + " parts", null, tokens.textSecondary,
      TextStyleOverride.text(Length.px(12)))));
    var results:Array<Keyed> = [];
    for (entry in found) {
      var id = entry.id;
      results.push(new Keyed(id, actionButton(ExtrusionBrowser.label(entry), () -> {
        browser.select(id);
        app.invalidateView();
      }, true, id == browser.selectedId ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    if (results.length == 0) results.push(new Keyed("empty", new Text("No matching parts.")));
    var listStyle = new LayoutStyle();
    listStyle.width = LayoutAxis.stretch();
    listStyle.childGap = 4;
    rows.push(new Keyed("results:" + browser.query + ":" + browser.series + ":" + browser.kind,
      new ScrollView(new Column(results, listStyle), ReferenceEditorApp.fillStyle())));
    var selected = browser.selection();
    var previewError:Null<String> = null;
    if (selected == null) rows.push(new Keyed("selection", new Text("Select a part to preview and insert.")));
    else {
      rows.push(new Keyed("selected", new Text(ExtrusionBrowser.label(selected), null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      try {
        var mesh = browser.preview();
        if (mesh != null) rows.push(new Keyed("preview:" + selected.id, preview(mesh, "Selected component preview")));
      } catch (failure:Exception) {
        previewError = "Could not preview part: " + '$failure';
      }
      if (selected.kind == "profile") {
        rows.push(new Keyed("length-label", new Text("Cut length (mm)", null, tokens.textSecondary,
          TextStyleOverride.text(Length.px(12)))));
        rows.push(new Keyed("length", new TextField(browser.lengthText, value -> {
          browser.lengthText = value;
          browser.error = null;
          app.invalidateView();
        }, stretchStyle(), "Cut length (mm)")));
        if (!browser.canInsert()) rows.push(new Keyed("length-error",
          new Text("Enter a positive cut length in mm.", null, tokens.danger)));
      }
    }
    if (selected != null && (selected.kind == "nut" || selected.kind == "bracket" || selected.kind == "cap")) {
      rows.push(new Keyed("mount-mode",
        actionButton(selected.kind == "cap" ? "Mount to end…" : "Mount to slot…", () -> {
          browser.mountExistingId = "";
          browser.mountEnabled = true;
          browser.error = null;
          try browser.useTarget(app.scene, app.scene.selectedId) catch (_:Exception) {}
          app.invalidateView();
        })));
    }
    var editable = app.canEditObjects() && app.scene.canCreate();
    rows.push(new Keyed("actions", new Column([
      new Keyed("insert", actionButton("Insert part", () -> perform(app, false), editable && browser.canInsert())),
      new Keyed("repeat", actionButton("Repeat last", () -> perform(app, true), editable && browser.last != null,
        ButtonVariant.Secondary))
    ], listStyle)));
    if (!editable) rows.push(new Keyed("locked",
      app.simulation.isActive() ? HierarchyPanel.simulationLockHint(app, context)
      : new Text("Finish the current operation to insert parts.", null, tokens.textSecondary)));
    var sourced = selected != null && selected.kind == "profile"
      && machinekit.extrusion.SupplierExtrusions.has(selected.values.token("profile"));
    rows.push(new Keyed("accuracy", new Text(sourced
      ? "Nominal supplier CAD section.\nSource and verification\nin the Inspector."
      : "Generic geometry.\nDimensions, sections and\nmass are approximate.", null, tokens.textSecondary,
      TextStyleOverride.text(Length.px(11)))));
    var error = previewError != null ? previewError : browser.error;
    if (error != null) rows.push(new Keyed("error",
      new Text(error, null, tokens.danger, TextStyleOverride.text(Length.px(12)))));
    return new Column(rows, style);
  }

  static function schedulePanel(app:ReferenceEditorApp):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 8;
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("CUT LIST & BOM"))];
    rows.push(new Keyed("back", actionButton("Back to library", () -> {
      browser.scheduleEnabled = false;
      browser.error = null;
      app.invalidateView();
    })));
    try {
      var current = new ExtrusionProjectSchedule(app.session), schedule = current.schedule;
      rows.push(new Keyed("totals",
        new Text(schedule.memberCount + " cut profiles · " + schedule.totalLength + " mm total\n"
        + schedule.componentCount + " itemized components")));
      for (line in schedule.cutList()) rows.push(new Keyed(line.profile + ":" + line.length,
        new Text(line.quantity + " × " + line.profile + " · " + line.length + " mm", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      if (current.unitemized > 0) rows.push(new Keyed("unitemized",
        new Text(current.unitemized + " scene objects have no component recipe and are excluded.", null,
        tokens.textSecondary)));
      function exportButton(cuts:Bool):Void {
        var key = cuts ? "cut-list" : "bom";
        rows.push(new Keyed(key, actionButton(cuts ? "Export cut list CSV…" : "Export project BOM CSV…", () -> {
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
        }, schedule.componentCount > 0 && app.files != null && !app.documents.blocked())));
      }
      exportButton(true);
      exportButton(false);
      rows.push(new Keyed("stock-heading", app.sectionHeading("STOCK CUTTING PLAN")));
      function stockInput(key:String, label:String, value:String, change:String->Void):Void {
        rows.push(new Keyed(key + "-label", new Text(label)));
        rows.push(new Keyed(key + "-input", new TextField(value, text -> {
          change(text);
          browser.error = null;
          app.invalidateView();
        }, stretchStyle(), label)));
      }
      stockInput("lengths", "Available bar lengths (mm, comma separated)", browser.stockLengths,
        text -> browser.stockLengths = text);
      stockInput("kerf", "Saw kerf (mm)", browser.sawKerf, text -> browser.sawKerf = text);
      stockInput("minimum", "Minimum reusable offcut (mm)", browser.reusableMinimum,
        text -> browser.reusableMinimum = text);
      stockInput("offcuts", "Offcuts: profile:length:quantity; …", browser.stockOffcuts,
        text -> browser.stockOffcuts = text);
      try {
        var plan = browser.stockPlan(schedule);
        for (purchase in plan.purchases()) rows.push(new Keyed("purchase-" + purchase.profile + ":" + purchase.length,
          new Text("Buy " + purchase.quantity + " × " + purchase.profile + " · " + purchase.length + " mm")));
        rows.push(new Keyed("stock-totals",
          new Text("Purchased: " + plan.purchasedLength + " mm\nKerf: " + plan.kerfLoss + " mm · scrap: "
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
        rows.push(new Keyed("stock-export", actionButton("Export stock cutting plan CSV…", () -> {
          var chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport("Export stock cutting plan", "stock-cutting-plan.csv", (path, error) -> {
            if (error != null) browser.error = error;
            else if (path != null) try {
              var live = browser.stockPlan(new ExtrusionProjectSchedule(app.session).schedule);
              AtomicWrite.text(path, live.csv());
              browser.error = null;
              app.log("Exported stock cutting plan: " + path);
            } catch (failure:Exception) browser.error = '$failure';
            app.invalidateView();
          });
        }, plan.bars.length > 0 && app.files != null && !app.documents.blocked())));
      } catch (failure:Exception) rows.push(new Keyed("stock-error", new Text('$failure', null, tokens.danger)));
      rows.push(new Keyed("stock-method",
        new Text("Greedy plan; not guaranteed optimal. Offcuts are used first. Each cut consumes kerf except an exact remaining length. No end trimming is included. Settings and offcuts are planning inputs; exporting does not consume inventory.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
      rows.push(new Keyed("notes",
        new Text("Cut lengths exclude saw kerf and waste. The BOM includes authored library parts and present generated MachineKit components. Geometry and hardware accuracy follow their source recipes.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(new Keyed("validation", new Text('$failure', null, tokens.danger)));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error", new Text(error, null, tokens.danger)));
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  static function framePanel(app:ReferenceEditorApp):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 8;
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
      rows.push(new Keyed("load", actionButton("Load current frame dimensions", () -> {
        browser.loadFrame(currentFrame);
        app.invalidateView();
      })));
    }
    var options = [for (id in ExtrusionCatalog.seriesIds())
      new SelectOption<String>(id, id + " · fully open single cell", id + "-1x1")];
    options.push(new SelectOption<String>("motedis", "Motedis 20 × 20 · supplier CAD", "MOTEDIS-20x20-I5"));
    var selectStyle = new LayoutStyle();
    selectStyle.width = LayoutAxis.stretch();
    selectStyle.height = LayoutAxis.fixed(36);
    rows.push(new Keyed("profile", new Select<String>(options, browser.frameProfile, value -> {
      browser.frameProfile = value;
      app.invalidateView();
    }, selectStyle, true, "Frame profile")));
    if (current != null) rows.push(new Keyed("proposal", new Text("Proposed dimensions")));
    function dimension(key:String, label:String, value:String, change:String->Void):Void {
      rows.push(new Keyed(key + "-label", new Text(label + " (mm)")));
      rows.push(new Keyed(key, new TextField(value, next -> {
        change(next);
        browser.error = null;
        app.invalidateView();
      }, stretchStyle(), label + " in mm")));
    }
    dimension("width", "Outside width", browser.frameWidth, value -> browser.frameWidth = value);
    dimension("depth", "Outside depth", browser.frameDepth, value -> browser.frameDepth = value);
    dimension("height", "Post height", browser.frameHeight, value -> browser.frameHeight = value);
    var valid = false;
    try {
      browser.frame();
      valid = true;
      rows.push(new Keyed("summary",
        new Text("12 cut profiles · 16 brackets\n32 nuts · 32 screws · 8 caps\nDimensions cover the stock; caps add 2 mm at each post end.",
        null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    } catch (failure:Exception) rows.push(new Keyed("validation", new Text('$failure', null, tokens.danger)));
    if (current != null) {
      var problems:Array<String> = [];
      if (valid) try problems = app.session.extrusionFrameProblems(browser.frame()) catch (failure:Exception)
        problems = ['$failure'];
      if (valid && problems.length == 0) rows.push(new Keyed("attachment-preview",
        new Text("Attachment preview: all mounted accessories remain compatible.")));
      for (i in 0...problems.length) rows.push(new Keyed("attachment-problem-" + i,
        new Text(problems[i], null, tokens.danger)));
      rows.push(new Keyed("apply", actionButton("Apply to current frame", () -> {
        try {
          app.session.resizeExtrusionFrame(browser.frame());
          browser.error = null;
          app.invalidateView();
        } catch (failure:Exception) {
          browser.error = '$failure';
          app.invalidateView();
        }
      }, valid && problems.length == 0 && app.canEditObjects())));
      rows.push(new Keyed("attachment-note",
        new Text("Incompatible attachments must be moved along their slot or detached before applying. Resizing is one undoable edit.")));
    }
    rows.push(new Keyed("create", actionButton("Create new frame project…", () -> {
      var chooser = app.files;
      if (chooser == null) return;
      final fileChooser = chooser;
      var plan = browser.frame();
      app.documents.requestRun(() -> fileChooser.chooseExport("Save generated frame", "Extrusion frame.mtrg",
        (path, error) -> {
          if (error != null) browser.error = error;
          else if (path != null) {
            try {
              if (!path.toLowerCase().endsWith(".mtrg"))
                throw "Save the generated frame with a .mtrg extension";
              var bytes = materia.project.SceneArtifact.encode(plan.artifact());
              var generated = new app.ProjectArtifactLoader().load(bytes);
              AtomicWrite.bytes(path, bytes);
              app.session.openGeneratedProject(generated, path);
              app.documentChanged();
              app.commands.execute("scene.fit-all");
            } catch (failure:Exception) browser.error = '$failure';
          }
          app.invalidateView();
        }));
    }, valid && app.files != null && !app.documents.blocked() && app.canEditObjects())));
    rows.push(new Keyed("note",
      new Text("Creates a fixed-joint assembly with matching hardware. No load capacity is certified.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error", new Text(error, null, tokens.danger)));
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  static function mountPanel(app:ReferenceEditorApp):View {
    var browser = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 7;
    style.background = tokens.surface;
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
      browser.error = null;
      app.invalidateView();
    })));
    var target = app.scene.object(browser.mountTarget);
    rows.push(new Keyed("target", new Text(target == null ? "Choose a target profile." : "Target: " + target.label,
      null, tokens.textSecondary, TextStyleOverride.text(Length.px(12)))));
    rows.push(new Keyed("use-selection", actionButton("Use selected profile", () -> {
      try browser.useTarget(app.scene,
        app.scene.selectedId) catch (failure:Exception) browser.error = '$failure';
      app.invalidateView();
    })));
    rows.push(new Keyed("pick-slot", actionButton(browser.picking ? "Picking… (Esc cancels)"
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
      }, app.perspectiveViewport != null && app.canEditObjects())));
    var filterStyle = new LayoutStyle();
    filterStyle.width = LayoutAxis.stretch();
    filterStyle.height = LayoutAxis.fixed(36);
    if (cap) {
      rows.push(new Keyed("end", new Select<Int>([
        new SelectOption<Int>("0", "Start end", 0),
        new SelectOption<Int>("1", "Finish end", 1)
      ], browser.mountEnd, value -> {
        browser.mountEnd = value;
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
      } catch (_:Exception) {}
      rows.push(new Keyed("face", new Select<Int>(faceOptions, browser.mountFace, value -> {
        browser.mountFace = value;
        browser.mountSlot = 0;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile face")));
      rows.push(new Keyed("slot", new Select<Int>(slotOptions, browser.mountSlot, value -> {
        browser.mountSlot = value;
        browser.error = null;
        app.invalidateView();
      }, filterStyle, true, "Profile slot")));
      rows.push(new Keyed("position-label", new Text("Distance from start (mm)", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12)))));
      rows.push(new Keyed("position", new TextField(browser.mountDistance, value -> {
        browser.mountDistance = value;
        browser.error = null;
        app.invalidateView();
      }, stretchStyle(), "Distance from profile start in mm")));
    }
    var valid = false;
    try {
      browser.mountSpec(app.scene);
      var mesh = browser.preview(app.scene);
      if (mesh != null) rows.push(new Keyed("fit:" + browser.selectedId, preview(mesh, "Mount fit preview")));
      rows.push(new Keyed("fit-caption", new Text("Local section at the mounting position", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(11)))));
      valid = true;
    } catch (failure:Exception) {
      rows.push(new Keyed("fit-error", new Text('$failure', null, tokens.danger,
        TextStyleOverride.text(Length.px(12)))));
    }
    rows.push(new Keyed("confirm", actionButton(cap ? "Confirm fixed end mate" : "Confirm fixed slot mate", () -> {
      var viewport = app.perspectiveViewport;
      if (viewport != null) viewport.cancelExtrusionPick();
      perform(app, false);
    }, valid && !browser.picking && app.canEditObjects() && app.scene.canCreate())));
    rows.push(new Keyed("note",
      new Text("The accessory follows its profile.\nConfirm adds one undoable assembly mate.", null,
      tokens.textSecondary, TextStyleOverride.text(Length.px(11)))));
    var error = browser.error;
    if (error != null) rows.push(new Keyed("error",
      new Text(error, null, tokens.danger, TextStyleOverride.text(Length.px(12)))));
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
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.height = LayoutAxis.fixed(130);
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
