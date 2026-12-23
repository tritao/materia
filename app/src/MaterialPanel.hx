package app;

import archkit.MaterialLibrary;
import archkit.Plan;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import std.Observable;

/** A material can be edited globally or chosen for a specific assembly layer. */
class MaterialPanel implements Observable {
  public var open = false;
  var target = "";
  var selected = "";
  var catalog = false;
  var search = "";
  final builtins = materialkit.MaterialLibrary.all();

  public function catalogName(id:String):String {
    if (id == "") return "";
    final item = builtins.find(m -> m.id == id);
    return item == null ? "" : item.name;
  }
  var base:Null<Plan>;
  var editing = "";
  var name = "";
  var color = "";
  var density = "";

  public function new() {}

  public function show(layer:String, material:String, fromCatalog:Bool = false):Void {
    open = true;
    base = null;
    target = layer;
    selected = material;
    catalog = fromCatalog;
    search = "";
  }

  function start(plan:Plan, id:String, label:String, hex:String, value:String):Void {
    base = plan;
    editing = id;
    name = label;
    color = hex;
    density = value;
  }

  function save(editor:ArchitectureSession):Void {
    if (editor.plan != base) return;
    final value = density.trim();
    var dots = 0;
    for (i in 0...value.length) {
      final ch = value.charAt(i);
      if (ch == ".") dots++;
      if (dots > 1 || "0123456789.".indexOf(ch) < 0) {
        editor.create(Err("Enter a decimal density in kg/m³"));
        return;
      }
    }
    if (!editor.create(MaterialLibrary.save(editor.plan, editing, name, color.trim(),
      Float.parse(value).unwrapOr(Math.NaN)))) return;
    if (editing == "") {
      catalog = false;
      final items = editor.plan.binding.value.material;
      selected = items[items.length - 1].header.id ?? "";
    }
    base = null;
  }

  static function field(width:Int):LayoutStyle {
    final style = new LayoutStyle();
    style.width = LayoutAxis.fixed(width);
    style.height = LayoutAxis.fixed(30);
    return style;
  }

  public function build(editor:ArchitectureSession):View {
    final plan = editor.plan;
    final rows:Array<Keyed> = [];
    final stack = new LayoutStyle();
    stack.padding = new Insets(10, 10, 10, 10);
    stack.childGap = 8;
    final bar = new LayoutStyle();
    bar.childGap = 6;
    function row(key:String, children:Array<Keyed>):Void rows.push(new Keyed(key, new Row(children, bar)));
    function text(key:String, label:String):Void
      rows.push(new Keyed(key, new Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
    function swatch(hex:String):Void {
      switch MaterialLibrary.rgb(hex) {
        case Ok(rgb):
          final paint = field(255);
          paint.background = Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, 1);
          rows.push(new Keyed("swatch", new Row([], paint)));
        case Err(_):
      }
    }
    final items = plan.binding.value.material;
    final item = items.length == 0 ? null : (items.find(m -> m.header.id == selected) ?? items[0]);
    final query = search.trim().toLowerCase();
    final matches = catalog ? builtins.filter(m -> query == "" || m.name.toLowerCase().contains(query)
      || m.id.contains(query) || m.physical.spec.toLowerCase().contains(query)) : [];
    final shared = matches.length == 0 ? null : (matches.find(m -> m.id == selected) ?? matches[0]);
    final id = shared != null ? shared.id : item == null ? "" : (item.header.id ?? "");
    final pending = editor.draft != editor.accepted;
    row("top", [new Keyed("back", new Button("Assemblies", null, () -> {
      open = false;
      base = null;
    })),
      new Keyed("new",
      new Button("New material", null, () -> start(plan, "", "", "#", ""), !pending && base != plan))]);
    if (!pending && base != plan) {
      row("source", [new Keyed("local", new Button("Project", null, () -> catalog = false, catalog)),
        new Keyed("catalog", new Button("Shared catalog", null, () -> {
          catalog = true;
          search = "";
        }, !catalog))]);
      if (catalog) rows.push(new Keyed("search", new TextField(search, s -> search = s, field(255),
        "Search catalog", placeholder: "Search name, ID or specification")));
    }
    if (pending) text("pending", "Apply or revert the HXD draft first.");
    else if (base == plan) {
      text("heading", editing == "" ? "New material" : "Edit shared material  #" + editing);
      text("nameLabel", "Material name");
      rows.push(new Keyed("name", new TextField(name, s -> name = s, field(255), "Material name")));
      text("colorLabel", "Color · #RRGGBB");
      rows.push(new Keyed("color", new TextField(color, s -> color = s, field(180), "Color")));
      swatch(color);
      text("densityLabel", "Density · kg/m³");
      rows.push(new Keyed("density", new TextField(density, s -> density = s, field(180), "Density")));
      row("apply", [
        new Keyed("save", new Button(editing == "" ? "Create" : "Save", null, () -> save(editor))),
        new Keyed("cancel", new Button("Cancel", null, () -> base = null))
      ]);
    } else if (catalog && shared == null) text("empty", "No matching materials.");
    else if (!catalog && item == null) text("empty", "Create a project material or choose from the shared catalog.");
    else {
      final reference = new materialkit.MaterialRef(catalog ? Catalog : Project, id).key();
      final count = MaterialLibrary.users(plan, reference);
      if (shared != null) {
        final options = [for (m in matches) new SelectOption<String>(m.id, m.name, m.id)];
        rows.push(new Keyed("catalogList",
          new Select<String>(options, id, s -> selected = s, field(255), accessibilityLabel: "Catalog material")));
        swatch("#" + std.text.Format.hex(materialkit.MaterialProperties.rgb(shared), 6));
        text("details", shared.id + " · " + shared.physical.density + " kg/m³");
        text("spec", shared.physical.spec + " · read-only");
      } else if (item != null) {
        final options = [for (m in items) new SelectOption<String>(m.header.id ?? "",
          m.header.labels[0] + "  #" + m.header.id, m.header.id ?? "")];
        rows.push(new Keyed("library",
          new Select<String>(options, id, s -> selected = s, field(255), accessibilityLabel: "Material")));
        swatch(item.color);
        text("details", item.color + " · " + item.density + " kg/m³");
        row("manage", [
          new Keyed("edit", new Button("Edit material", null,
            () -> start(plan, id, item.header.labels[0], item.color, '${item.density}'))),
          new Keyed("delete",
            new Button("Delete", null, () -> editor.create(MaterialLibrary.remove(plan, id)), count == 0))
        ]);
      }
      text("uses", "Used by " + count + (count == 1 ? " layer" : " layers"));
      if (target == "") text("help", "Choose Material on an assembly layer to link it here.");
      for (a in plan.binding.value.assembly) for (part in a.layer) {
        final linked = part.material != "" && MaterialLibrary.reference(plan, part.material).key() == reference;
        final title = a.header.labels[0] + " / " + part.header.labels[0];
        if (part.header.id == target) {
          text("target", "Selected layer · " + title);
          row("assign", [new Keyed("link", new Button(linked ? "Linked" : "Link material", null, () -> {
            if (editor.create(MaterialLibrary.assign(plan, target, reference))) open = false;
          }, !linked)),
            new Keyed("unlink", new Button("Unlink", null, () -> {
            if (editor.create(MaterialLibrary.assign(plan, target, ""))) open = false;
          }, part.material != ""))]);
        }
        if (linked) text("use-" + part.header.id, title);
      }
    }
    if (editor.message != "") text("status", editor.message);
    final viewport = new LayoutStyle();
    viewport.width = LayoutAxis.grow();
    viewport.height = LayoutAxis.grow();
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
