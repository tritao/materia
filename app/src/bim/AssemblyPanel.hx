package app.bim;

import app.ui.EditorScene;
import archkit.AssemblyEdit;
import archkit.Plan;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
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
  internal final library = new MaterialPanel();
  var active = "";
  internal var base:Null<Plan>;
  var mode = "";
  var layer = "";
  var name = "";
  var material = "";
  var thickness = "";
  var face = "";
  /** Why the typed thickness cannot be used; empty when it can. */
  var problem = "";

  public function new() {}

  public function show(plan:Plan, selected:String):Void {
    library.open = false;
    open = true;
    base = null;
    active = AssemblyEdit.current(plan, selected.startsWith("hxon:") ? selected.removePrefix("hxon:") : "");
  }

  function start(plan:Plan, action:String, id:String, label:String, mm:String, role:String = ""):Void {
    face = role;
    problem = "";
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
    problem = mode == "rename" || mm > 0 ? "" : face == "" ? "Enter the thickness in whole millimetres, above 0."
      : "Enter a thickness in mm, above 0.";
    if (problem != "") return;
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
    return labels.count(other -> other.trim() == label) > 1 ? label + " (layer " + (index + 1) + ")" : label;
  }

  /** A field up to `width` wide, and narrower in a narrow panel: a fixed one would widen every row past its edge. */
  static function field(width:Int):LayoutStyle {
    final style = new LayoutStyle {width = LayoutAxis.grow(0, width), height = LayoutAxis.fixed(30)};
    return style;
  }

  static function barStyle():LayoutStyle {
    return new LayoutStyle {childGap = 6, rowGap = 6, width = LayoutAxis.grow(), wrapMode = LayoutWrapMode.Wrap};
  }

  static function pushRow(rows:Array<Keyed>, key:String, children:Array<Keyed>):Void {
    rows.push(new Keyed(key, new Row(children, barStyle())));
  }

  static function pushText(rows:Array<Keyed>, key:String, label:String):Void {
    rows.push(new Keyed(key, new Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
  }

  function appendEditForm(editor:ArchitectureSession, plan:Plan, current:Null<archkit.BuildingInput.AssemblyInput>,
      id:String, rows:Array<Keyed>):Void {
    final submit = (_:String) -> save(editor, id);
    pushText(rows, "heading", switch mode {
      case "new": "New assembly and first layer";
      case "rename": "Rename assembly";
      case "add": "Add layer";
      default: "Edit layer";
    });
    if (mode == "new" || mode == "rename") {
      rows.push(new Keyed("name",
        new TextField(name, s -> name = s, field(255), "Assembly name", placeholder: "Assembly name",
        onSubmit: submit)));
    }
    if (mode != "rename") {
      rows.push(new Keyed("material",
        new TextField(material, s -> material = s, field(255), "Layer name", placeholder: "Layer name",
        onSubmit: submit)));
      if (face != "") {
        final roles = [for (f in ["interior", "exterior", "cavity", "opening"]) new SelectOption<String>(f, f, f)];
        rows.push(new Keyed("face",
          new Select<String>(roles, face, s -> face = s, field(255), accessibilityLabel: "Layer face")));
      }
      pushRow(rows, "thickness", [
        new Keyed("mm", new TextField(thickness, s -> thickness = s, field(135), "Thickness in millimetres",
          placeholder: "Thickness", onSubmit: submit)),
        new Keyed("unit", new Text("mm"))
      ]);
      if (problem != "") pushText(rows, "problem", problem);
    }
    pushRow(rows, "apply", [
      new Keyed("save", new Button(mode == "new" ? "Create" : "Save", null, () -> save(editor, id))),
      new Keyed("cancel", new Button("Cancel", null, () -> base = null))
    ]);
    if (mode == "edit" && current != null && current.layer.length > 1) {
      rows.push(new Keyed("remove", new Button("Remove layer", null, () -> {
        if (editor.create(AssemblyEdit.remove(plan, id, layer))) base = null;
      })));
    }
  }

  function appendAssemblyDetails(editor:ArchitectureSession, scene:EditorScene, plan:Plan,
      items:Array<archkit.BuildingInput.AssemblyInput>, current:archkit.BuildingInput.AssemblyInput, id:String,
      target:String, assigned:String, floor:Bool, eligible:Bool, rows:Array<Keyed>):Void {
    final options = [for (a in items) new SelectOption<String>(a.header.id ?? "",
      a.header.labels[0] + "  #" + a.header.id, a.header.id ?? "")];
    rows.push(new Keyed("library",
      new Select<String>(options, id, s -> active = s, field(255), accessibilityLabel: "Assembly")));
    if (current.layer.length == 0) {
      final uses = AssemblyEdit.users(plan, id);
      pushText(rows, "preset", current.steelAssembly + " · " + uses + (uses == 1 ? " use" : " uses"));
      rows.push(new Keyed("customize",
        new Button("Make layers editable", null, () -> editor.create(AssemblyEdit.customize(plan, id)))));
      return;
    }
    final custom = current.steelAssembly == framingkit.SteelAssembly.CUSTOM;
    if (eligible && (!custom || plan.levels.exists(l -> l.walls.exists(w -> w.id == target)))) {
      final label = scene.object(scene.selectedId)?.label ?? target;
      if (floor) pushText(rows, "scope", "All floor panels on this level share one assembly.");
      pushText(rows, "target", label + (assigned == "" ? " · single thickness" : " · #" + assigned));
      rows.push(new Keyed("assign",
        new Button(assigned == id ? "Assigned" : floor ? "Assign to entire level" : "Assign to selection", null,
        () -> editor.create(AssemblyEdit.assign(plan, target, id)), assigned != id)));
    } else {
      pushText(rows, "target",
        custom ? "Select a wall to assign this assembly." : "Select a wall, roof or floor to assign this assembly.");
    }
    var total = custom ? current.steelCore.amount : 0.0;
    for (part in current.layer) {
      if (part.face != "opening" && part.face != "cavity") total += part.thickness.amount;
    }
    final count = AssemblyEdit.users(plan, id);
    pushText(rows, "summary", total + " mm total · " + count + (count == 1 ? " use" : " uses"));
    pushRow(rows, "manage", [
      new Keyed("add",
        new Button("Add layer", null, () -> start(plan, "add", "", "", "", custom ? "exterior" : ""))),
      new Keyed("rename", new Button("Rename", null, () -> start(plan, "rename", "", current.header.labels[0], "")))
    ]);
    var order = "Roofs and floors · bottom to top";
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == target) {
          order = wall.independent() ? (wall.vertical ? "Wall · east to west" : "Wall · south to north")
            : "Wall · toward the owning room";
        }
      }
    }
    pushText(rows, "order",
      custom ? "Each face runs from the core outwards. Fill and opening liners add no wall thickness." : order);
    final names = [for (part in current.layer) part.header.labels[0] ?? ""];
    for (i in 0...current.layer.length) appendLayerRow(editor, plan, id, current.layer, i, names, custom, rows);
  }

  function appendLayerRow(editor:ArchitectureSession, plan:Plan, id:String,
      layers:Array<archkit.BuildingInput.LayerInput>, i:Int, names:Array<String>, custom:Bool,
      rows:Array<Keyed>):Void {
    final part = layers[i];
    final key = part.header.id ?? "";
    final label = names[i];
    final spoken = layerName(names, i);
    final mm = '${part.thickness.amount}';
    final ref = archkit.MaterialLibrary.reference(plan, part.material);
    final definition = ref.origin == Project ? plan.binding.value.material.find(m -> m.header.id == ref.id) : null;
    final finish = definition == null ? library.catalogName(ref.id) : definition.header.labels[0];
    final title = finish == "" ? label : label + " · " + finish;
    pushText(rows, "title-" + key, (i + 1) + ". " + (custom ? part.face + " · " : "") + title + " · " + mm + " mm");
    pushRow(rows, "layer-" + key, [
      new Keyed("edit", new Button("Edit", null, () -> start(plan, "edit", key, label, mm, part.face),
        accessibilityLabel: "Edit " + spoken)),
      new Keyed("link", new Button("Material", null, () -> library.show(key, ref.id, ref.origin == Catalog),
        accessibilityLabel: "Material for " + spoken)),
      new Keyed("up", new Button("Up", null, () -> editor.create(AssemblyEdit.move(plan, id, key, -1)), i > 0,
        accessibilityLabel: "Move " + spoken + " up")),
      new Keyed("down", new Button("Down", null, () -> editor.create(AssemblyEdit.move(plan, id, key, 1)),
        i + 1 < layers.length, accessibilityLabel: "Move " + spoken + " down"))
    ]);
  }

  public function build(editor:ArchitectureSession, scene:EditorScene):View {
    if (library.open) return library.build(editor);
    final plan = editor.plan;
    final rows:Array<Keyed> = [];
    final stack = new LayoutStyle {padding = new Insets(10, 10, 10, 10), childGap = 8, width = LayoutAxis.grow()};
    final target = scene.selectedId.startsWith("hxon:") ? scene.selectedId.removePrefix("hxon:") : "";
    final assigned = AssemblyEdit.current(plan, target);
    final floor = AssemblyEdit.slabLevel(plan, target) != "";
    final eligible = floor || assigned != "" || plan.building.roofs.exists(r -> r.spec.id == target);
    final items = plan.binding.value.assembly.filter(a -> a.layer.length > 0 || a.steelAssembly != "");
    final current = items.length == 0 ? null : (items.find(a -> a.header.id == active) ?? items[0]);
    final id = current == null ? "" : (current.header.id ?? "");
    final editing = base == plan;
    pushRow(rows, "top", [new Keyed("back", new Button("Properties", null, () -> {
      open = false;
      base = null;
    })),
      new Keyed("new", new Button("New assembly", null, () -> start(plan, "new", "", "", ""), !editing))]);
    if (!editing) rows.push(new Keyed("materials", new Button("Material library", null, () -> library.show("", ""))));
    if (editor.draft != editor.accepted) pushText(rows, "pending", "Apply or revert the HXON draft first.");
    else if (editing) appendEditForm(editor, plan, current, id, rows);
    else if (current == null) pushText(rows, "empty", "Create an assembly to start adding layers.");
    else appendAssemblyDetails(editor, scene, plan, items, current, id, target, assigned, floor, eligible, rows);
    if (editor.message != "") pushText(rows, "status", editor.message);
    final viewport = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    // Escape leaves the form as Cancel does; without one it stays the plan's.
    return new RootModifier().on(UiEventKind.KeyDown, event -> {
      if (base != plan || event.defaultPrevented || event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      base = null;
    }).modify(new ScrollView(new Column(rows, stack), viewport));
  }
}
