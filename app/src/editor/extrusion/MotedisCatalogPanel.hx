package app.editor.extrusion;

import app.Main.ReferenceEditorApp;
import app.core.ui.CatalogBrowser.CatalogBrowserWidgets;
import app.core.ui.CatalogBrowser.CatalogSource;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import machinekit.catalog.MotedisCatalog;
import machinekit.catalog.MotedisCatalog.MotedisDownload;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes.Result as NativeResult;
import std.Observable;

/** Retained filter, selection, and error state for the Motedis supplier catalog source. */
class MotedisCatalogState implements Observable {
  public var query:String = "";
  public var category:String = "";
  public var selected:String = "";
  public var limit:Int = 50;
  /** The failed Motedis catalog action, by its key, and why. */
  public var error:Null<{action:String, message:String}> = null;

  public function new() {}
}

/** First-class `CatalogSource` exposing real Motedis supplier products inside `CatalogBrowser`. */
class MotedisCatalogSource implements CatalogSource {
  public final state = MotedisCatalogState();

  public function new(final app:ReferenceEditorApp) {}

  public function id():String return "motedis";

  public function title():String return "Motedis supplier catalog";

  public function build(context:BuildContext):View return MotedisCatalogPanel.build(app, state, context);
}

/** Real Motedis products; technical downloads are never presented as verified native recipes. */
class MotedisCatalogPanel {
  public static function build(app:ReferenceEditorApp, state:MotedisCatalogState, _context:BuildContext):View {
    final tokens = app.appearance.theme.tokens;
    final style = CatalogBrowserWidgets.panelStyle();
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("MOTEDIS PRODUCTS"))];
    function note(key:String, text:String):Void
      rows.push(Keyed(key, CatalogBrowserWidgets.note(text, tokens.textSecondary)));
    /** An action whose reason for being off is its tooltip, and whose failure shows right below it. */
    function action(key:String, label:String, run:() -> Void, ?reason:String,
        variant:ButtonVariant = ButtonVariant.Secondary, ?accessibilityLabel:String):Void {
      rows.push(Keyed(key, CatalogBrowserWidgets.guardedButton(label, () -> {
        state.error = null;
        run();
        app.invalidateView();
      }, reason, variant, accessibilityLabel)));
      final failed = state.error;
      if (failed != null && failed.action == key) {
        rows.push(Keyed(key + ":error",
          CatalogBrowserWidgets.note(failed.message, tokens.danger)));
      }
    }
    action("back", "Back to library", () -> _ = app.catalogBrowser.select("extrusions"), null,
      ButtonVariant.Secondary, "Back to extrusion library");
    rows.push(Keyed("search", CatalogBrowserWidgets.searchField(state.query, value -> {
      state.query = value;
      state.selected = "";
      state.limit = 50;
      state.error = null;
      app.invalidateView();
    }, "Search products…")));
    final options = [SelectOption<String>("all", "All categories", "")];
    for (category in MotedisCatalog.categories()) options.push(SelectOption<String>(category, category, category));
    rows.push(Keyed("category", CatalogBrowserWidgets.facetSelect(options, state.category, value -> {
      state.category = value;
      state.selected = "";
      state.limit = 50;
      state.error = null;
      app.invalidateView();
    }, "Motedis category")));
    final found = MotedisCatalog.search(state.query, state.category);
    rows.push(Keyed("count", Text(CatalogBrowserWidgets.counted(found.length, "product") + " · checked "
      + MotedisCatalog.checkedDate())));
    if (state.selected == "") {
      final shown = found.slice(0, state.limit);
      if (shown.length == 0) {
        note("empty", state.query.trim() == "" ? "No matching products."
          : "No matching products. Search by name, SKU or article number.");
        if (state.category != "") {
          action("clear-category", "Show all categories", () -> state.category = "");
        }
      }
      for (product in shown) {
        final id = product.id;
        action(id, product.sku + " · " + product.name, () -> state.selected = id);
      }
      if (shown.length < found.length) action("more", "Show 50 more", () -> state.limit += 50);
    } else {
      action("results", "Back to product results", () -> state.selected = "");
      final product = MotedisCatalog.product(state.selected);
      // Some products have no article number of their own.
      rows.push(Keyed("selected", CatalogBrowserWidgets.note(product.name + "\nSKU: " + product.sku
        + (product.articleNumber == "" ? "" : "\nArticle: " + product.articleNumber)
        + (product.mpn == "" ? "" : "\nMPN: " + product.mpn), tokens.textPrimary)));
      for (property in product.properties) {
        note("fact:" + property.name + ":" + property.value,
          property.name + ": " + property.value);
      }
      action("shop", "Open product page", () -> openLink(state, "shop", product.productUrl), null,
        ButtonVariant.Secondary, "Open official product page");
      final names = [for (download in product.downloads) downloadName(download)];
      for (index in 0...names.length) {
        final url = product.downloads[index].url;
        final name = names[index];
        // Files of one kind and size are told apart by their order.
        final alike = [for (other in 0...names.length) if (names[other] == name) other];
        action(url, alike.length == 1 ? name : name + " · " + (alike.indexOf(index) + 1) + " of " + alike.length,
          () -> openLink(state, url, url));
      }
      final editLock = ExtrusionLibraryPanel.lockReason(app);
      final importLock = editLock ?? ExtrusionLibraryPanel.fileReason(app);
      final nativeId = machinekit.extrusion.SupplierExtrusions.geometryPartId(product);
      final verified = machinekit.extrusion.SupplierHardware.supports(product.id);
      if (nativeId != null) {
        final part = nativeId;
        action("native", "Insert verified profile (100 mm)", () -> edit(app, state, "native",
          "Could not insert supplier profile", () -> app.scene.insertExtrusion(part, 100)), editLock,
          ButtonVariant.Primary);
      }
      if (verified) {
        action("verified-hardware", "Import verified mounting CAD…", () -> importFile(app, state, "verified-hardware",
          "Choose the pinned Motedis STEP from its CAD archive", "Could not import verified hardware",
          path -> app.scene.importSupplierHardware(path, product.id)), importLock,
          nativeId == null ? ButtonVariant.Primary : ButtonVariant.Secondary);
        note("verified-source-note", machinekit.extrusion.SupplierHardware.info(product.id).notice);
        note("verified-note",
          "Checks the pinned STEP checksum. After import, use Mount selected extrusion accessory. Nominal solid and mounting references are verified. Physical fit and load capacity remain unverified.");
      }
      action("import", "Import STEP for this product…", () -> importFile(app, state, "import",
        "Choose downloaded Motedis STEP", "Could not import supplier product",
        path -> app.scene.importStep(path, product.id)), importLock,
        nativeId == null && !verified ? ButtonVariant.Primary : ButtonVariant.Secondary);
      if (importLock != null) note("locked", importLock);
      note("geometry-note",
        "Imported STEP retains this product identity. Its correspondence and mounting interfaces need review; generic substitutes are not supplier CAD.");
    }
    note("scope",
      "Official CAD/technical catalog snapshot. Shop products without a technical listing are outside this snapshot. Prices and stock are checked on Motedis.");
    return ScrollView(Column(rows, style), ReferenceEditorApp.fillStyle());
  }

  static function downloadName(download:MotedisDownload):String {
    final format = if (download.format == "application/zip") "CAD (ZIP)" else if (download.format == "application/pdf")
      "Drawing (PDF)" else if (download.format.startsWith("image/")) "Image" else "Technical download";
    return format + " · " + download.size;
  }

  static function openLink(state:MotedisCatalogState, key:String, url:String):Void {
    if (NativeKit.nk_shell_open_url(url) != NativeResult.Ok)
      state.error = {action: key, message: "Could not open a browser for " + url};
  }

  /** Runs a scene edit, and repeats a failure beside its button: the status bar is far from it. */
  static function edit(app:ReferenceEditorApp, state:MotedisCatalogState, key:String, label:String,
      change:() -> Bool):Void {
    app.runSceneEdit(label, change);
    final failure = app.lastFailure;
    state.error = failure == null ? null : {action: key, message: failure};
  }

  static function importFile(app:ReferenceEditorApp, state:MotedisCatalogState, key:String, title:String,
      label:String, load:(String) -> Bool):Void {
    final chooser = app.files;
    if (chooser == null) return;
    chooser.chooseImport(title, (path, error) -> {
      if (error != null) state.error = {action: key, message: error};
      else if (path != null) {
        // The document can have changed while the chooser was open.
        final chosen = path;
        final lock = ExtrusionLibraryPanel.lockReason(app);
        if (lock != null) state.error = {action: key, message: lock};
        else edit(app, state, key, label, () -> load(chosen));
      }
      app.invalidateView();
    });
  }
}
