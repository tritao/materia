package materia.bim.ui;

import app.core.ui.StudioPanel;
import app.core.ui.SceneSurface;
import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.Patterns;
import std.Observable;

private typedef AssemblyViewContext = {
  final editor:ArchitectureSession;
  final scene:SceneSurface;
  final plan:Plan;
  final rows:Array<Keyed>;
}

private typedef AssemblyTargetState = {
  final target:String;
  final assigned:String;
  final floor:Bool;
  final eligible:Bool;
}

/** Drafts belong to one plan snapshot. Undo and document edits dismiss them. */
class AssemblyPanel implements Observable {
  public var open = false;
  internal final library = MaterialPanel();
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
    final mm:Float = if (face == "") PlanCreation.dimension(input) else if (Patterns.compile("[0-9]+([.][0-9]+)?")
      .matchesWhole(input)) Float.parse(input).unwrapOr(Math.NaN) else -1;
    problem = if (mode == "rename" || mm > 0) "" else if (face == "")
      "Enter the thickness in whole millimetres, above 0." else "Enter a thickness in mm, above 0.";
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
    final style = LayoutStyle {width = LayoutAxis.grow(0, width), height = LayoutAxis.fixed(30)};
    return style;
  }

  static function barStyle():LayoutStyle {
    return LayoutStyle {childGap = 6, rowGap = 6, width = LayoutAxis.grow(), wrapMode = LayoutWrapMode.Wrap};
  }

  static function pushRow(rows:Array<Keyed>, key:String, children:Array<Keyed>):Void {
    rows.push(Keyed(key, Row(children, barStyle())));
  }

  static function pushText(rows:Array<Keyed>, key:String, label:String):Void {
    rows.push(Keyed(key, Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
  }

  function appendEditForm(editor:ArchitectureSession, plan:Plan,
      current:Null<materia.arch.BuildingStructureInput.AssemblyInput>,
      id:String, rows:Array<Keyed>):Void {
    final submit = (_:String) -> save(editor, id);
    rows.push(Keyed("heading", PanelSectionBar(switch mode {
      case "new": "New assembly and first layer";
      case "rename": "Rename assembly";
      case "add": "Add layer";
      default: "Edit layer";
    })));
    if (mode == "new" || mode == "rename") {
      rows.push(Keyed("name",
        TextField(name, s -> name = s, field(255), "Assembly name", placeholder: "Assembly name",
        onSubmit: submit)));
    }
    if (mode != "rename") {
      rows.push(Keyed("material",
        TextField(material, s -> material = s, field(255), "Layer name", placeholder: "Layer name",
        onSubmit: submit)));
      if (face != "") {
        final roles = [for (f in ["interior", "exterior", "cavity", "opening"]) SelectOption<String>(f, f, f)];
        rows.push(Keyed("face",
          Select<String>(roles, face, s -> face = s, field(255), accessibilityLabel: "Layer face")));
      }
      pushRow(rows, "thickness", [
        Keyed("mm", TextField(thickness, s -> thickness = s, field(135), "Thickness in millimetres",
          placeholder: "Thickness", onSubmit: submit)),
        Keyed("unit", Text("mm"))
      ]);
      if (problem != "") pushText(rows, "problem", problem);
    }
    pushRow(rows, "apply", [
      Keyed("save", Button(mode == "new" ? "Create" : "Save", null, () -> save(editor, id))),
      Keyed("cancel", Button("Cancel", null, () -> base = null))
    ]);
    if (mode == "edit" && current != null && current.layer.length > 1) {
      rows.push(Keyed("remove", Button("Remove layer", null, () -> {
        if (editor.create(AssemblyEdit.remove(plan, id, layer))) base = null;
      })));
    }
  }

  function appendAssemblyDetails(ctx:AssemblyViewContext,
      items:Array<materia.arch.BuildingStructureInput.AssemblyInput>,
      current:materia.arch.BuildingStructureInput.AssemblyInput, id:String, sel:AssemblyTargetState):Void {
    final editor = ctx.editor;
    final scene = ctx.scene;
    final plan = ctx.plan;
    final rows = ctx.rows;
    final target = sel.target;
    final assigned = sel.assigned;
    final floor = sel.floor;
    final eligible = sel.eligible;
    final options = [for (a in items) SelectOption<String>(a.header.id ?? "",
      a.header.labels[0] + "  #" + a.header.id, a.header.id ?? "")];
    rows.push(Keyed("library",
      Select<String>(options, id, s -> active = s, field(255), accessibilityLabel: "Assembly")));
    if (current.layer.length == 0) {
      final uses = AssemblyEdit.users(plan, id);
      pushText(rows, "preset", current.steelAssembly + " · " + uses + (uses == 1 ? " use" : " uses"));
      rows.push(Keyed("customize",
        Button("Make layers editable", null, () -> editor.create(AssemblyEdit.customize(plan, id)))));
      return;
    }
    final custom =
      BimCapabilities.fieldPolicies(editor.workbenches).exists(p -> p.isCustomSteelAssembly(current.steelAssembly));
    if (eligible && (!custom || plan.levels.exists(l -> l.walls.exists(w -> w.id == target)))) {
      final label = scene.sceneObject(scene.selectedId)?.label ?? target;
      if (floor) pushText(rows, "scope", "All floor panels on this level share one assembly.");
      pushText(rows, "target", label + (assigned == "" ? " · single thickness" : " · #" + assigned));
      rows.push(Keyed("assign",
        Button(if (assigned == id) "Assigned" else if (floor) "Assign to entire level" else "Assign to selection", null,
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
      Keyed("add",
        Button("Add layer", null, () -> start(plan, "add", "", "", "", custom ? "exterior" : ""))),
      Keyed("rename", Button("Rename", null, () -> start(plan, "rename", "", current.header.labels[0], "")))
    ]);
    var order = "Roofs and floors · bottom to top";
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == target) {
          order = if (wall.independent())(if (wall.vertical) "Wall · east to west" else "Wall · south to north")
            else "Wall · toward the owning room";
        }
      }
    }
    pushText(rows, "order",
      custom ? "Each face runs from the core outwards. Fill and opening liners add no wall thickness." : order);
    final names = [for (part in current.layer) part.header.labels[0] ?? ""];
    for (i in 0...current.layer.length) appendLayerRow(ctx, id, current.layer, i, names, custom);
  }

  function appendLayerRow(ctx:AssemblyViewContext, id:String,
      layers:Array<materia.arch.BuildingStructureInput.LayerInput>,
      i:Int, names:Array<String>, custom:Bool):Void {
    final editor = ctx.editor;
    final plan = ctx.plan;
    final rows = ctx.rows;
    final part = layers[i];
    final key = part.header.id ?? "";
    final label = names[i];
    final spoken = layerName(names, i);
    final mm = '${part.thickness.amount}';
    final ref = materia.arch.MaterialLibrary.reference(plan, part.material);
    final definition = ref.origin == Project ? plan.binding.value.material.find(m -> m.header.id == ref.id) : null;
    final finish = definition == null ? library.catalogName(ref.id) : definition.header.labels[0];
    final title = finish == "" ? label : label + " · " + finish;
    final cells:Array<Keyed> = [];
    pushText(cells, "title-" + key, (i + 1) + ". " + (custom ? part.face + " · " : "") + title + " · " + mm + " mm");
    pushRow(cells, "layer-" + key, [
      Keyed("edit", Button("Edit", null, () -> start(plan, "edit", key, label, mm, part.face),
        accessibilityLabel: "Edit " + spoken)),
      Keyed("link", Button("Material", null, () -> library.show(key, ref.id, ref.origin == Catalog),
        accessibilityLabel: "Material for " + spoken)),
      Keyed("up", Button("Up", null, () -> editor.create(AssemblyEdit.move(plan, id, key, -1)), i > 0,
        accessibilityLabel: "Move " + spoken + " up")),
      Keyed("down", Button("Down", null, () -> editor.create(AssemblyEdit.move(plan, id, key, 1)),
        i + 1 < layers.length, accessibilityLabel: "Move " + spoken + " down"))
    ]);
    rows.push(Keyed("card-" + key, StudioPanel.card(cells)));
  }

  public function build(editor:ArchitectureSession, scene:SceneSurface):View {
    if (library.open) return library.build(editor);
    final plan = editor.plan;
    final rows:Array<Keyed> = [];
    final stack = LayoutStyle {padding = Insets(10, 10, 10, 10), childGap = 8, width = LayoutAxis.grow()};
    final target = scene.selectedId.startsWith("hxon:") ? scene.selectedId.removePrefix("hxon:") : "";
    final assigned = AssemblyEdit.current(plan, target);
    final floor = AssemblyEdit.slabLevel(plan, target) != "";
    final eligible = floor || assigned != "" || plan.building.roofs.exists(r -> r.spec.id == target);
    final items = plan.binding.value.assembly.filter(a -> a.layer.length > 0 || a.steelAssembly != "");
    final current = items.length == 0 ? null : (items.find(a -> a.header.id == active) ?? items[0]);
    final id = current == null ? "" : (current.header.id ?? "");
    final editing = base == plan;
    pushRow(rows, "top", [Keyed("back", Button("Properties", null, () -> {
      open = false;
      base = null;
    })),
      Keyed("new", Button("New assembly", null, () -> start(plan, "new", "", "", ""), !editing))]);
    if (!editing) rows.push(Keyed("materials", Button("Material library", null, () -> library.show("", ""))));
    if (editor.draft != editor.accepted) pushText(rows, "pending", "Apply or revert the HXON draft first.");
    else if (editing) {
      final fields:Array<Keyed> = [];
      appendEditForm(editor, plan, current, id, fields);
      rows.push(Keyed("form-card", StudioPanel.card(fields, childGap: 8.0)));
    }
    else if (current == null) pushText(rows, "empty", "Create an assembly to start adding layers.");
    else appendAssemblyDetails({editor: editor, scene: scene, plan: plan, rows: rows}, items, current, id,
      {target: target, assigned: assigned, floor: floor, eligible: eligible});
    if (editor.message != "") pushText(rows, "status", editor.message);
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    // Escape leaves the form as Cancel does; without one it stays the plan's.
    return RootModifier().on(UiEventKind.KeyDown, event -> {
      if (base != plan || event.defaultPrevented || event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      base = null;
    }).modify(ScrollView(Column(rows, stack), viewport));
  }
}
