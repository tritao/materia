package materia.bim.ui;

import app.core.ui.StudioPanel;
import materia.arch.MaterialLibrary;
import materia.arch.Plan;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import std.Observable;

/** Says beside a field, or an action, what is wrong. */
private struct Problem implements View {
  final message:String;

  public function new(message:String) this.message = message;

  public function build(context:BuildContext):ViewRoot
    return Text(message, null, context.theme.tokens.danger,
      TextStyleOverride.paragraph(TextWrap.Word)).build(context);
}

private typedef MaterialSelection = {
  final items:Array<materia.arch.BuildingStructureInput.MaterialInput>;
  final item:Null<materia.arch.BuildingStructureInput.MaterialInput>;
  final matches:Array<materia.material.MaterialDef>;
  final shared:Null<materia.material.MaterialDef>;
  final id:String;
}

/** A material can be edited globally or chosen for a specific assembly layer. */
class MaterialPanel implements Observable {
  public var open = false;
  var target = "";
  var selected = "";
  var catalog = false;
  var search = "";
  final builtins = materia.material.MaterialLibrary.all();

  public function catalogName(id:String):String {
    if (id == "") return "";
    final item = builtins.find(m -> m.id == id);
    return item?.name ?? "";
  }

  /**
   * The open form. It outlives other edits of the building, Undo, and the panel being closed or replaced, so that only
   * Save, Cancel and an answered question end it.
   */
  var form = false;
  var editing = "";
  var name = "";
  var color = "";
  var density = "";
  /** The values the form opened with. */
  var given:Array<String> = [];
  /** Save was tried, so empty fields are reported too. */
  var tried = false;
  /** What to do once the user agrees to lose the form's changes; non-null while the panel asks. */
  var leaving:Null<() -> Void> = null;

  public function new() {}

  public function show(layer:String, material:String, fromCatalog:Bool = false):Void {
    open = true;
    leave(() -> {
      target = layer;
      selected = material;
      catalog = fromCatalog;
      search = "";
    });
  }

  /** Whether the open form has changes that are not saved. */
  public function unsaved():Bool return form && [name, color, density].join("\n") != given.join("\n");

  /** Ends the form and goes on with `next`, asking first when that loses changes. */
  function leave(next:() -> Void):Void {
    if (unsaved()) {
      leaving = next;
      return;
    }
    close();
    next();
  }

  function close():Void {
    form = false;
    tried = false;
    leaving = null;
  }

  function start(id:String, label:String, hex:String, value:String):Void {
    close();
    form = true;
    editing = id;
    name = label;
    color = hex;
    density = value;
    given = [label, hex, value];
  }

  function nameProblem():Null<String> return name.trim() == "" ? "Enter a material name." : null;

  function colorProblem():Null<String> return switch MaterialLibrary.rgb(color.trim()) {
    case Ok(_): null;
    case Err(problem): problem + ".";
  };

  /** The typed density in kg/m³, or null when it is not a positive decimal number. */
  function typedDensity():Null<Float> {
    final value = density.trim().replace(",", ".");
    if (value == "") return null;
    var dots = 0;
    for (code in value.codePoints()) {
      if (code == ".".code) dots++;
      if (dots > 1 || !(code == ".".code || (code >= "0".code && code <= "9".code))) return null;
    }
    final result = Float.parse(value).unwrapOr(Math.NaN);
    return Math.isFinite(result) && result > 0 ? result : null;
  }

  function save(editor:ArchitectureSession):Void {
    tried = true;
    leaving = null;
    final kg = typedDensity();
    if (kg == null || nameProblem() != null || colorProblem() != null) return;
    // Undo can have removed the material since the form opened: saving then adds it again.
    final id = exists(editor.plan, editing) ? editing : "";
    if (!editor.create(MaterialLibrary.save(editor.plan, id, name, color.trim(), kg))) return;
    if (id == "") {
      catalog = false;
      final items = editor.plan.binding.value.material;
      selected = items[items.length - 1].header.id ?? "";
    }
    close();
  }

  static function exists(plan:Plan, id:String):Bool
    return id != "" && plan.binding.value.material.exists(m -> m.header.id == id);

  /** Fills a narrow dock and stops growing in a wide one. */
  static function field():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(0, 320), height = LayoutAxis.fixed(30)};
    return style;
  }

  static function barStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
  }

  static function pushRow(rows:Array<Keyed>, key:String, children:Array<Keyed>):Void {
    rows.push(Keyed(key, Row(children, barStyle())));
  }

  static function pushText(rows:Array<Keyed>, key:String, label:String):Void {
    rows.push(Keyed(key, Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
  }

  static function pushSwatch(rows:Array<Keyed>, hex:String):Void {
    if (MaterialLibrary.rgb(hex) is Ok(rgb)) {
      final paint = field();
      paint.background = Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, 1);
      rows.push(Keyed("swatch", Row([], paint)));
    }
  }

  function appendMaterialForm(editor:ArchitectureSession, plan:Plan, asked:Null<() -> Void>, rows:Array<Keyed>):Void {
    final missing = editing != "" && !exists(plan, editing);
    final submit = (_:String) -> save(editor);
    function problem(key:String, message:Null<String>, typed:Bool):Void
      if (message != null && (tried || typed)) rows.push(Keyed(key, Problem(message)));
    rows.push(Keyed("heading",
      StudioPanel.sectionBar(editing == "" ? "New material" : "Edit shared material  #" + editing)));
    if (missing) pushText(rows, "missing", "This material is no longer in the project. Saving adds it again.");
    pushText(rows, "nameLabel", "Material name");
    rows.push(Keyed("name", TextField(name, s -> name = s, field(), "Material name", onSubmit: submit)));
    problem("nameProblem", nameProblem(), given[0] != "");
    pushText(rows, "colorLabel", "Color · #RRGGBB");
    rows.push(Keyed("color", TextField(color, s -> color = s, field(), "Color", onSubmit: submit)));
    problem("colorProblem", colorProblem(), color != given[1]);
    pushSwatch(rows, color.trim());
    pushText(rows, "densityLabel", "Density · kg/m³");
    rows.push(Keyed("density", TextField(density, s -> density = s, field(), "Density", onSubmit: submit)));
    problem("densityProblem", typedDensity() == null ? "Enter a positive density, such as 1800." : null,
      density != given[2]);
    pushRow(rows, "apply", [
      Keyed("save", Button(editing == "" || missing ? "Create" : "Save", null, () -> save(editor),
        variant: asked == null ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      Keyed("cancel", Button("Cancel", null, close))
    ]);
    pushText(rows, "keys", "Enter saves. Escape cancels.");
  }

  function appendMaterialDetails(editor:ArchitectureSession, plan:Plan, sel:MaterialSelection,
      rows:Array<Keyed>):Void {
    final items = sel.items;
    final item = sel.item;
    final matches = sel.matches;
    final shared = sel.shared;
    final id = sel.id;
    final reference = materia.material.MaterialRef(catalog ? Catalog : Project, id).key();
    final count = MaterialLibrary.users(plan, reference);
    if (shared != null) {
      final options = [for (m in matches) SelectOption<String>(m.id, m.name, m.id)];
      rows.push(Keyed("catalogList",
        Select<String>(options, id, s -> selected = s, field(), accessibilityLabel: "Catalog material")));
      pushSwatch(rows, "#" + std.text.Format.hex(materia.material.MaterialProperties.rgb(shared), 6));
      pushText(rows, "details", shared.id + " · " + shared.physical.density + " kg/m³");
      pushText(rows, "spec", shared.physical.spec + " · read-only");
    } else if (item != null) {
      final options = [for (m in items) SelectOption<String>(m.header.id ?? "",
        m.header.labels[0] + "  #" + m.header.id, m.header.id ?? "")];
      rows.push(Keyed("library",
        Select<String>(options, id, s -> selected = s, field(), accessibilityLabel: "Material")));
      pushSwatch(rows, item.color);
      pushText(rows, "details", item.color + " · " + item.density + " kg/m³");
      final remove = Button("Delete", null, () -> editor.create(MaterialLibrary.remove(plan, id)), count == 0);
      final inUse = "To delete this material, unlink it everywhere it is used first.";
      pushRow(rows, "manage", [
        Keyed("edit", Button("Edit material", null,
          () -> start(id, item.header.labels[0], item.color, '${item.density}'))),
        Keyed("delete",
          count == 0 ? remove : Tooltip(remove, Text(inUse), placement: TooltipPlacement.Below))
      ]);
      if (count > 0) pushText(rows, "inUse", inUse);
    }
    pushText(rows, "uses", "Used in " + count + (count == 1 ? " place" : " places"));
    if (target == "") pushText(rows, "help", "Choose Material on an assembly layer to link it here.");
    for (a in plan.binding.value.assembly) {
      for (part in a.layer) {
        final linked = part.material != "" && MaterialLibrary.reference(plan, part.material).key() == reference;
        final title = a.header.labels[0] + " / " + part.header.labels[0];
        if (part.header.id == target) {
          pushText(rows, "target", "Selected layer · " + title);
          pushRow(rows, "assign", [Keyed("link", Button(linked ? "Linked" : "Link material", null, () -> {
            if (editor.create(MaterialLibrary.assign(plan, target, reference))) open = false;
          }, !linked)),
            Keyed("unlink", Button("Unlink", null, () -> {
            if (editor.create(MaterialLibrary.assign(plan, target, ""))) open = false;
          }, part.material != ""))]);
        }
        if (linked) pushText(rows, "use-" + part.header.id, title);
      }
    }
  }

  public function build(editor:ArchitectureSession):View {
    final plan = editor.plan;
    final rows:Array<Keyed> = [];
    final stack = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 8};
    final items = plan.binding.value.material;
    final item = items.length == 0 ? null : (items.find(m -> m.header.id == selected) ?? items[0]);
    final query = search.trim().toLowerCase();
    final matches = catalog ? builtins.filter(m -> query == "" || m.name.toLowerCase().contains(query)
      || m.id.contains(query) || m.physical.spec.toLowerCase().contains(query)) : [];
    final shared = matches.length == 0 ? null : (matches.find(m -> m.id == selected) ?? matches[0]);
    final id = if (shared != null) shared.id else if (item == null) "" else (item.header.id ?? "");
    final pending = editor.draft != editor.accepted;
    pushRow(rows, "top", [
      Keyed("back", Button("Assemblies", null, () -> leave(() -> open = false))),
      Keyed("new", Button("New material", null, () -> start("", "", "#", ""), !pending && !form))
    ]);
    if (!pending && !form) {
      pushRow(rows, "source", [Keyed("local", Button("Project", null, () -> catalog = false, catalog)),
        Keyed("catalog", Button("Shared catalog", null, () -> {
          catalog = true;
          search = "";
        }, !catalog))]);
      if (catalog) {
        rows.push(Keyed("search", TextField(search, s -> search = s, field(),
          "Search catalog", placeholder: "Search name, ID or specification")));
      }
    }
    final asked = leaving;
    if (form && asked != null) {
      pushText(rows, "leave", 'Discard the unsaved changes to ${name.trim() == "" ? "this material" : name.trim()}?');
      pushRow(rows, "leave-actions",
        [Keyed("keep", Button("Keep editing", null, () -> leaving = null, variant: ButtonVariant.Primary)),
        Keyed("discard", Button("Discard changes", null, () -> {
          close();
          asked();
        }))]);
    }
    if (pending) {
      pushText(rows, "pending", form ? "Apply or revert the HXON draft first. The material form is kept."
        : "Apply or revert the HXON draft first.");
    }
    else if (form) {
      final fields:Array<Keyed> = [];
      appendMaterialForm(editor, plan, asked, fields);
      rows.push(Keyed("form-card", StudioPanel.card(fields, childGap: 8.0)));
    }
    else if (catalog && shared == null) pushText(rows, "empty", "No matching materials.");
    else if (!catalog && item == null)
      pushText(rows, "empty", "Create a project material or choose from the shared catalog.");
    else appendMaterialDetails(editor, plan, {items: items, item: item, matches: matches, shared: shared, id: id},
      rows);
    if (editor.message != "") pushText(rows, "status", editor.message);
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return RootModifier().on(UiEventKind.KeyDown, event -> {
      if (!form || event.defaultPrevented || event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      // A second Escape answers the question the safe way.
      if (leaving != null) leaving = null;
      else leave(() -> {});
    }).modify(ScrollView(Column(rows, stack), viewport));
  }
}
