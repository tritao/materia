package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import machinekit.catalog.MotedisCatalog;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes.Result as NativeResult;

/** Real Motedis products; technical downloads are never presented as verified native recipes. */
@:access(app.Main.ReferenceEditorApp) class MotedisCatalogPanel {
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var state = app.extrusionBrowser, tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 7;
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("MOTEDIS PRODUCTS"))];
    function note(key:String, text:String):Void
      rows.push(new Keyed(key, ExtrusionLibraryPanel.note(text, tokens.textSecondary)));
    /** An action whose reason for being off is its tooltip, and whose failure shows right below it. */
    function action(key:String, label:String, run:Void->Void, ?reason:String,
        variant:ButtonVariant = ButtonVariant.Secondary):Void {
      rows.push(new Keyed(key, ExtrusionLibraryPanel.guardedButton(label, () -> {
        state.motedisError = null;
        run();
        app.invalidateView();
      }, reason, variant)));
      var failed = state.motedisError;
      if (failed != null && failed.action == key) rows.push(new Keyed(key + ":error",
        ExtrusionLibraryPanel.note(failed.message, tokens.danger)));
    }
    action("back", "Back to extrusion library", () -> state.motedisEnabled = false);
    rows.push(new Keyed("search", new SearchField(state.motedisQuery, value -> {
      state.motedisQuery = value;
      state.motedisSelected = "";
      state.motedisLimit = 50;
      state.motedisError = null;
      app.invalidateView();
    }, null, "Name, SKU, article number…")));
    var options = [new SelectOption<String>("all", "All categories", "")];
    for (category in MotedisCatalog.categories()) options.push(new SelectOption<String>(category, category, category));
    var selectStyle = new LayoutStyle();
    selectStyle.width = LayoutAxis.stretch();
    selectStyle.height = LayoutAxis.fixed(36);
    rows.push(new Keyed("category", new Select<String>(options, state.motedisCategory, value -> {
      state.motedisCategory = value;
      state.motedisSelected = "";
      state.motedisLimit = 50;
      state.motedisError = null;
      app.invalidateView();
    }, selectStyle, true, "Motedis category")));
    var found = MotedisCatalog.search(state.motedisQuery, state.motedisCategory);
    rows.push(new Keyed("count", new Text(found.length + " products · checked " + MotedisCatalog.checkedDate())));
    if (state.motedisSelected == "") {
      var shown = found.slice(0, state.motedisLimit);
      if (shown.length == 0) note("empty", "No matching products.");
      for (product in shown) {
        var id = product.id;
        action(id, product.sku + " · " + product.name, () -> state.motedisSelected = id);
      }
      if (shown.length < found.length) action("more", "Show 50 more", () -> state.motedisLimit += 50);
    } else {
      action("results", "Back to product results", () -> state.motedisSelected = "");
      var product = MotedisCatalog.product(state.motedisSelected);
      rows.push(new Keyed("selected", ExtrusionLibraryPanel.note(product.name + "\nSKU: " + product.sku + "\nArticle: "
        + product.articleNumber + "\nMPN: " + product.mpn, tokens.textPrimary)));
      for (property in product.properties) note("fact:" + property.name + ":" + property.value,
        property.name + ": " + property.value);
      action("shop", "Open official product page", () -> openLink(app, "shop", product.productUrl));
      for (download in product.downloads) {
        var url = download.url;
        var format = download.format == "application/zip" ? "CAD archive (ZIP)" : download.format == "application/pdf"
          ? "Drawing (PDF)" : "Technical download";
        action(url, format + " · " + download.size, () -> openLink(app, url, url));
      }
      var editLock = ExtrusionLibraryPanel.lockReason(app);
      var importLock = editLock != null ? editLock : ExtrusionLibraryPanel.fileReason(app);
      var nativeId = MotedisCatalog.geometryPartId(product);
      var verified = machinekit.extrusion.SupplierHardware.supports(product.id);
      if (nativeId != null) {
        var part = nativeId;
        action("native", "Insert verified profile (100 mm)", () -> edit(app, "native",
          "Could not insert supplier profile", () -> app.scene.insertExtrusion(part, 100)), editLock,
          ButtonVariant.Primary);
      }
      if (verified) {
        action("verified-hardware", "Import verified mounting CAD…", () -> importFile(app, "verified-hardware",
          "Choose the pinned Motedis STEP from its CAD archive", "Could not import verified hardware",
          path -> app.scene.importSupplierHardware(path, product.id)), importLock,
          nativeId == null ? ButtonVariant.Primary : ButtonVariant.Secondary);
        note("verified-source-note", machinekit.extrusion.SupplierHardware.info(product.id).notice);
        note("verified-note",
          "Checks the pinned STEP checksum. After import, use Mount selected extrusion accessory. Nominal solid and mounting references are verified. Physical fit and load capacity remain unverified.");
      }
      action("import", "Import STEP for this product…", () -> importFile(app, "import",
        "Choose downloaded Motedis STEP", "Could not import supplier product",
        path -> app.scene.importStep(path, product.id)), importLock,
        nativeId == null && !verified ? ButtonVariant.Primary : ButtonVariant.Secondary);
      if (importLock != null) note("locked", importLock);
      note("geometry-note",
        "Imported STEP retains this product identity. Its correspondence and mounting interfaces need review; generic substitutes are not supplier CAD.");
    }
    note("scope",
      "Official CAD/technical catalog snapshot. Shop products without a technical listing are outside this snapshot. Prices and stock are checked on Motedis.");
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  static function openLink(app:ReferenceEditorApp, key:String, url:String):Void {
    if (NativeKit.nk_shell_open_url(url) != NativeResult.Ok)
      app.extrusionBrowser.motedisError = {action: key, message: "Could not open a browser for " + url};
  }

  /** Runs a scene edit, and repeats a failure beside its button: the status bar is far from it. */
  static function edit(app:ReferenceEditorApp, key:String, label:String, change:Void->Bool):Void {
    app.runSceneEdit(label, change);
    var failure = app.lastFailure;
    app.extrusionBrowser.motedisError = failure == null ? null : {action: key, message: failure};
  }

  static function importFile(app:ReferenceEditorApp, key:String, title:String, label:String,
      load:String->Bool):Void {
    var chooser = app.files;
    if (chooser == null) return;
    chooser.chooseImport(title, (path, error) -> {
      if (error != null) app.extrusionBrowser.motedisError = {action: key, message: error};
      else if (path != null) {
        // The document can have changed while the chooser was open.
        final chosen = path;
        var lock = ExtrusionLibraryPanel.lockReason(app);
        if (lock != null) app.extrusionBrowser.motedisError = {action: key, message: lock};
        else edit(app, key, label, () -> load(chosen));
      }
      app.invalidateView();
    });
  }
}
