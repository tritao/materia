package app;

import archkit.AssemblyEdit;
import archkit.Plan;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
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
import materia.project.Patterns;
import std.Observable;

/** Drafts belong to one plan snapshot. Undo and document edits dismiss them. */
class AssemblyPanel implements Observable {
  public var open = false;
  final library = new MaterialPanel();
  var active = "";
  var base:Null<Plan>;
  var mode = "";
  var layer = "";
  var name = "";
  var material = "";
  var thickness = "";
  var face = "";

  public function new() {}

  public function show(plan:Plan, selected:String):Void {
    library.open = false;
    open = true;
    base = null;
    active = AssemblyEdit.current(plan, selected.startsWith("hxd:") ? selected.substr(4) : "");
  }

  function start(plan:Plan, action:String, id:String, label:String, mm:String, role:String = ""):Void {
    face = role;
    base = plan;
    mode = action;
    layer = id;
    name = action == "rename" ? label : "";
    material = action == "edit" ? label : "";
    thickness = mm;
  }

  function save(editor:ArchitectureSession, id:String):Void {
    final plan = editor.plan;
    if (base != plan) return;
    final input = thickness.trim().replace(",", ".");
    final mm:Float = face == "" ? PlanCreation.dimension(input)
      : Patterns.compile("[0-9]+([.][0-9]+)?").matchesWhole(input)
      ? Float.parse(input).unwrapOr(Math.NaN) : -1;
    final result = switch mode {
      case "new": AssemblyEdit.create(plan, name, material, (mm).toInt());
      case "rename": AssemblyEdit.rename(plan, id, name);
      case "add": AssemblyEdit.add(plan, id, material, mm, face);
      default: AssemblyEdit.edit(plan, layer, material, mm, face);
    };
    if (editor.create(result)) {
      if (mode == "new") {
        final items = editor.plan.binding.value.assembly;
        active = items[items.length - 1].header.id ?? "";
      }
      base = null;
    }
  }

  /** What a layer's buttons call it: its name, with its number when it has none or shares it with another layer. */
  static function layerName(labels:Array<String>, index:Int):String {
    final label = labels[index].trim();
    if (label == "") return "layer " + (index + 1);
    return labels.filter(other -> other.trim() == label).length > 1 ? label + " (layer " + (index + 1) + ")" : label;
  }

  /** A field up to `width` wide, and narrower in a narrow panel: a fixed one would widen every row past its edge. */
  static function field(width:Int):LayoutStyle {
    final style = new LayoutStyle();
    style.width = LayoutAxis.grow(0, width);
    style.height = LayoutAxis.fixed(30);
    return style;
  }

  public function build(editor:ArchitectureSession, scene:EditorScene):View {
    if (library.open) return library.build(editor);
    final plan = editor.plan;
    final rows:Array<Keyed> = [];
    final stack = new LayoutStyle();
    stack.padding = new Insets(10, 10, 10, 10);
    stack.childGap = 8;
    stack.width = LayoutAxis.grow();
    final bar = new LayoutStyle();
    bar.childGap = 6;
    bar.rowGap = 6;
    bar.width = LayoutAxis.grow();
    bar.wrapMode = LayoutWrapMode.Wrap;
    function row(key:String, children:Array<Keyed>):Void rows.push(new Keyed(key, new Row(children, bar)));
    function text(key:String, label:String):Void
      rows.push(new Keyed(key, new Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
    final target = scene.selectedId.startsWith("hxd:") ? scene.selectedId.substr(4) : "";
    final assigned = AssemblyEdit.current(plan, target);
    final floor = AssemblyEdit.slabLevel(plan, target) != "";
    final eligible = floor || assigned != "" || plan.building.roofs.exists(r -> r.spec.id == target);
    final items = plan.binding.value.assembly.filter(a -> a.layer.length > 0 || a.steelAssembly != "");
    final current = items.length == 0 ? null : (items.find(a -> a.header.id == active) ?? items[0]);
    final id = current == null ? "" : (current.header.id ?? "");
    final editing = base == plan;
    row("top", [new Keyed("back", new Button("Properties", null, () -> {
      open = false;
      base = null;
    })),
      new Keyed("new", new Button("New assembly", null, () -> start(plan, "new", "", "", ""), !editing))]);
    if (!editing) rows.push(new Keyed("materials", new Button("Material library", null, () -> library.show("", ""))));
    if (editor.draft != editor.accepted) text("pending", "Apply or revert the HXD draft first.");
    else if (editing) {
      text("heading", switch mode {
        case "new": "New assembly and first layer";
        case "rename": "Rename assembly";
        case "add": "Add layer";
        default: "Edit layer";
      });
      if (mode == "new" || mode == "rename")
        rows.push(new Keyed("name",
          new TextField(name, s -> name = s, field(255), "Assembly name", placeholder: "Assembly name")));
      if (mode != "rename") {
        rows.push(new Keyed("material",
          new TextField(material, s -> material = s, field(255), "Layer name", placeholder: "Layer name")));
        if (face != "") {
          final roles = [for (f in ["interior", "exterior", "cavity", "opening"]) new SelectOption<String>(f, f, f)];
          rows.push(new Keyed("face",
            new Select<String>(roles, face, s -> face = s, field(255), accessibilityLabel: "Layer face")));
        }
        row("thickness", [
          new Keyed("mm", new TextField(thickness, s -> thickness = s, field(135), "Thickness in millimetres",
            placeholder: "Thickness")),
          new Keyed("unit", new Text("mm"))
        ]);
      }
      row("apply", [
        new Keyed("save", new Button(mode == "new" ? "Create" : "Save", null, () -> save(editor, id))),
        new Keyed("cancel", new Button("Cancel", null, () -> base = null))
      ]);
      if (mode == "edit" && current != null && current.layer.length > 1)
        rows.push(new Keyed("remove", new Button("Remove layer", null, () -> {
          if (editor.create(AssemblyEdit.remove(plan, id, layer))) base = null;
        })));
    } else if (current == null) text("empty", "Create an assembly to start adding layers.");
    else {
      final options = [for (a in items) new SelectOption<String>(a.header.id ?? "",
        a.header.labels[0] + "  #" + a.header.id, a.header.id ?? "")];
      rows.push(new Keyed("library",
        new Select<String>(options, id, s -> active = s, field(255), accessibilityLabel: "Assembly")));
      if (current.layer.length == 0) {
        text("preset", current.steelAssembly + " · " + AssemblyEdit.users(plan, id) + " uses");
        rows.push(new Keyed("customize",
          new Button("Make layers editable", null, () -> editor.create(AssemblyEdit.customize(plan, id)))));
      } else {
        final custom = current.steelAssembly == framingkit.SteelAssembly.CUSTOM;
        if (eligible && (!custom || plan.levels.exists(l -> l.walls.exists(w -> w.id == target)))) {
          final label = scene.object(scene.selectedId)?.label ?? target;
          if (floor) text("scope", "All floor panels on this level share one assembly.");
          text("target", label + (assigned == "" ? " · single thickness" : " · #" + assigned));
          rows.push(new Keyed("assign",
            new Button(assigned == id ? "Assigned" : floor ? "Assign to entire level" : "Assign to selection", null,
            () -> editor.create(AssemblyEdit.assign(plan, target, id)), assigned != id)));
        } else text("target",
          custom ? "Select a wall to assign this assembly." : "Select a wall, roof or floor to assign this assembly.");
        var total = custom ? current.steelCore.amount : 0.0;
        for (part in current.layer) if (part.face != "opening" && part.face != "cavity") total += part.thickness.amount;
        final count = AssemblyEdit.users(plan, id);
        text("summary", total + " mm total · " + count + (count == 1 ? " use" : " uses"));
        row("manage", [
          new Keyed("add",
            new Button("Add layer", null, () -> start(plan, "add", "", "", "", custom ? "exterior" : ""))),
          new Keyed("rename", new Button("Rename", null, () -> start(plan, "rename", "", current.header.labels[0], "")))
        ]);
        var order = "Roofs and floors · bottom to top";
        for (level in plan.levels) for (wall in level.walls) if (wall.id == target)
          order = wall.independent() ? (wall.vertical ? "Wall · east to west" : "Wall · south to north")
          : "Wall · toward the owning room";
        text("order",
          custom ? "Each face runs from the core outwards. Fill and opening liners add no wall thickness." : order);
        final names = [for (part in current.layer) part.header.labels[0] ?? ""];
        for (i in 0...current.layer.length) {
          final part = current.layer[i];
          final key = part.header.id ?? "";
          final label = names[i];
          final spoken = layerName(names, i);
          final mm = '${part.thickness.amount}';
          final linked = part.material;
          final ref = archkit.MaterialLibrary.reference(plan, linked);
          final definition = ref.origin == Project
            ? plan.binding.value.material.find(m -> m.header.id == ref.id) : null;
          final finish = definition == null ? library.catalogName(ref.id) : definition.header.labels[0];
          final title = finish == "" ? label : label + " · " + finish;
          text("title-" + key, (i + 1) + ". " + (custom ? part.face + " · " : "") + title + " · " + mm + " mm");
          row("layer-" + key, [
            new Keyed("edit", new Button("Edit", null, () -> start(plan, "edit", key, label, mm, part.face),
              accessibilityLabel: "Edit " + spoken)),
            new Keyed("link", new Button("Material", null, () -> library.show(key, ref.id, ref.origin == Catalog),
              accessibilityLabel: "Material for " + spoken)),
            new Keyed("up", new Button("Up", null, () -> editor.create(AssemblyEdit.move(plan, id, key, -1)), i > 0,
              accessibilityLabel: "Move " + spoken + " up")),
            new Keyed("down", new Button("Down", null, () -> editor.create(AssemblyEdit.move(plan, id, key, 1)),
              i + 1 < current.layer.length, accessibilityLabel: "Move " + spoken + " down"))
          ]);
        }
      }
    }
    if (editor.message != "") text("status", editor.message);
    final viewport = new LayoutStyle();
    viewport.width = LayoutAxis.grow();
    viewport.height = LayoutAxis.grow();
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
