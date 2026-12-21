package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import machinekit.catalog.MotedisCatalog;
import nativekit.ffi.NativeKit;

/** Real Motedis products; technical downloads are never presented as verified native recipes. */
@:access(app.Main.ReferenceEditorApp) class MotedisCatalogPanel {
  static function actionButton(label:String, onClick:Void->Void, enabled:Bool = true):Button {
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    return new Button(label, style, onClick, enabled);
  }

  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var state = app.extrusionBrowser;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(10, 10, 10, 10);
    style.childGap = 7;
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("MOTEDIS PRODUCTS"))];
    rows.push(new Keyed("back", actionButton("Back to extrusion library", () -> {
      state.motedisEnabled = false;
      app.invalidateView();
    })));
    rows.push(new Keyed("search", new SearchField(state.motedisQuery, value -> {
      state.motedisQuery = value;
      state.motedisSelected = "";
      state.motedisLimit = 50;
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
      app.invalidateView();
    }, selectStyle, true, "Motedis category")));
    var found = MotedisCatalog.search(state.motedisQuery, state.motedisCategory);
    rows.push(new Keyed("count", new Text(found.length + " products · checked " + MotedisCatalog.checkedDate())));
    var shown = found.slice(0, state.motedisLimit);
    if (state.motedisSelected == "") {
      for (product in shown) {
        var selected = product;
        rows.push(new Keyed(product.id, actionButton(product.sku + " · " + product.name, () -> {
          state.motedisSelected = selected.id;
          app.invalidateView();
        })));
      }
      if (shown.length < found.length) rows.push(new Keyed("more", actionButton("Show 50 more", () -> {
        state.motedisLimit += 50;
        app.invalidateView();
      })));
    }
    if (state.motedisSelected != "") {
      rows.push(new Keyed("results", actionButton("Back to product results", () -> {
        state.motedisSelected = "";
        app.invalidateView();
      })));
      var product = MotedisCatalog.product(state.motedisSelected);
      rows.push(new Keyed("selected",
        new Text(product.name + "\nSKU: " + product.sku + "\nArticle: " + product.articleNumber + "\nMPN: "
        + product.mpn)));
      for (property in product.properties) rows.push(new Keyed("fact:" + property.name + ":" + property.value,
        new Text(property.name + ": " + property.value)));
      rows.push(new Keyed("shop", actionButton("Open official product page",
        () -> NativeKit.nk_shell_open_url(product.productUrl))));
      for (download in product.downloads) {
        var asset = download;
        var format = download.format == "application/zip" ? "CAD archive (ZIP)" : download.format == "application/pdf"
          ? "Drawing (PDF)" : "Technical download";
        rows.push(new Keyed(download.url, actionButton(format + " · " + download.size,
          () -> NativeKit.nk_shell_open_url(asset.url))));
      }
      var nativeId = MotedisCatalog.geometryPartId(product);
      if (nativeId != null) {
        var part = nativeId;
        rows.push(new Keyed("native", actionButton("Insert verified profile (100 mm)", () -> {
          app.runSceneEdit("Could not insert supplier profile", () -> app.scene.insertExtrusion(part, 100));
        }, app.canEditObjects() && app.scene.canCreate())));
      }
      if (machinekit.extrusion.SupplierHardware.supports(product.id)) {
        rows.push(new Keyed("verified-hardware", actionButton("Import verified mounting CAD…", () -> {
          var chooser = app.files;
          if (chooser == null) return;
          chooser.chooseImport("Choose the pinned Motedis STEP from its CAD archive", (path, error) -> {
            if (error != null) state.error = error;
            else if (path != null) {
              var selectedPath = path;
              app.runSceneEdit("Could not import verified hardware",
                () -> app.scene.importSupplierHardware(selectedPath, product.id));
            }
            app.invalidateView();
          });
        }, app.files != null && app.canEditObjects() && app.scene.canCreate())));
        rows.push(new Keyed("verified-source-note",
          new Text(machinekit.extrusion.SupplierHardware.info(product.id).notice)));
        rows.push(new Keyed("verified-note",
          new Text("Checks the pinned STEP checksum. After import, use Mount selected extrusion accessory. Nominal solid and mounting references are verified. Physical fit and load capacity remain unverified.")));
      }
      rows.push(new Keyed("import", actionButton("Import STEP for this product…", () -> {
        var chooser = app.files;
        if (chooser == null) return;
        chooser.chooseImport("Choose downloaded Motedis STEP", (path, error) -> {
          if (error != null) state.error = error;
          else if (path != null) {
            var selectedPath = path;
            app.runSceneEdit("Could not import supplier product",
              () -> app.scene.importStep(selectedPath, product.id));
          }
          app.invalidateView();
        });
      }, app.files != null && app.canEditObjects() && app.scene.canCreate())));
      rows.push(new Keyed("geometry-note",
        new Text("Imported STEP retains this product identity. Its correspondence and mounting interfaces need review; generic substitutes are not supplier CAD.")));
    }
    rows.push(new Keyed("scope",
      new Text("Official CAD/technical catalog snapshot. Shop products without a technical listing are outside this snapshot. Prices and stock are checked on Motedis.")));
    var error = state.error;
    if (error != null) rows.push(new Keyed("error", new Text(error)));
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle());
  }
}
