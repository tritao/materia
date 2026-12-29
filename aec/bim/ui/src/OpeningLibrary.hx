package materia.bim.ui;

import app.core.ui.SceneSurface;
import materia.arch.OpeningFields;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import materia.arch.TypeLibrary.TypeEntry;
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

/** The editor owns the undo step. Drafts are valid only on their starting snapshot. */
class OpeningLibrary implements std.Observable {
  public var open = false;
  var active = "";
  internal var base:Null<Plan>;
  var action = "";
  var draft:Null<OpeningDraft>;
  var group = "Size";
  var axon = false;
  var revision = 0;
  var error = "";

  public function new() {}

  public function show(plan:Plan, selected:String):Void {
    open = true;
    base = null;
    error = "";
    final block = plan.binding.document.byId(selected.startsWith("hxon:") ? selected.removePrefix("hxon:") : "");
    active = block == null ? "" : OpeningTypes.typeId(block);
  }

  function start(plan:Plan, mode:String, family:String, ?item:TypeEntry):Void {
    error = "";
    action = mode;
    group = "Size";
    draft = null;
    if (mode == "new") {
      final door = family == "door";
      switch OpeningTypes.define(plan, family, "New " + family, door ? 900 : 1500, door ? 2100 : 1200, door ? 0 : 900) {
        case Err(reason): error = reason;
          return;
        case Ok(seed):
          for (entry in OpeningTypes.library(seed).entries) {
            if (plan.binding.document.byId(entry.id) == null) draft = OpeningDraft(seed, entry.id);
          }
      }
    } else if (mode == "edit" && item != null) draft = OpeningDraft(plan, item.id);
    base = plan;
  }

  function commit(editor:ArchitectureSession, plan:Plan, change:Result<Plan, String>, insert:Bool):Void {
    if (editor.plan != plan) return;
    if (!editor.create(change)) {
      error = editor.message;
      return;
    }
    error = "";
    base = null;
    if (insert) {
      for (item in OpeningTypes.library(editor.plan).entries) {
        if (plan.binding.document.byId(item.id) == null) active = item.id;
      }
    }
  }

  /** A field up to `width` wide, and narrower in a narrow panel: a fixed one would widen every row past its edge. */
  static function field(width:Int):LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(0, width), height = LayoutAxis.fixed(30)};
    return style;
  }

  public function build(editor:ArchitectureSession, scene:SceneSurface):View {
    final version = revision;
    final plan = editor.plan;
    final currentDraft = draft;
    final library = OpeningTypes.library(plan);
    final items = library.entries;
    final selected = library.find(active);
    final item = selected ?? (if (items.length == 0) null else items[0]);
    final pending = editor.draft != editor.accepted;
    final rows:Array<Keyed> = [];
    final stack = LayoutStyle {padding = Insets(10, 10, 10, 10), childGap = 8, width = LayoutAxis.grow()};
    final bar = LayoutStyle {childGap = 6, rowGap = 6, width = LayoutAxis.grow(), wrapMode = LayoutWrapMode.Wrap};
    function row(key:String, children:Array<Keyed>):Void rows.push(Keyed(key, Row(children, bar)));
    function text(key:String, label:String):Void
      rows.push(Keyed(key, Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
    function button(key:String, label:String, click:() -> Void, enabled:Bool = true, ?name:String):Keyed
      return Keyed(key, Button(label, null, click, enabled, accessibilityLabel: name));
    row("back", [button("properties", "Properties", () -> {
      open = false;
      base = null;
    }, true, "Back to properties"),
      Keyed("title", Text("Opening types")), button("view", axon ? "2D" : "3D", () -> axon = !axon, true,
      axon ? "Preview type in 2D" : "Preview type in 3D")]);
    if (pending) text("pending", "Apply or revert the HXON draft first.");
    else if (base == plan && action == "delete" && item != null) {
      final target = item.id;
      text("question", "Delete " + item.name + " #" + item.id + " from the building?");
      row("confirm", [button("confirm", "Delete type", () -> commit(editor, plan, library.remove(target), false)),
        button("cancel", "Cancel", () -> {
          base = null;
          error = "";
        }, true, "Cancel deleting type")]);
    } else if (base == plan && currentDraft != null) {
      final form:OpeningDraft = currentDraft;
      final create = action == "new";
      text("heading", create ? "New " + form.kind + " type" : "Edit shared " + form.kind + " type #" + form.id);
      rows.push(Keyed("preview", OpeningPreview(form.preview, axon)));
      rows.push(Keyed("name", TextField(form.name, v -> {
        form.name = v;
        form.refresh();
        revision = version + 1;
      }, field(255), "Type name", placeholder: "Type name")));
      final groups = [for (g in ["Size", "Operation", "Frame", "Casing", "Threshold", "Lintel and sill", "Materials"])
        if (form.keys.exists(k -> OpeningFields.group(k) == g)) SelectOption<String>(g, g, g)];
      rows.push(Keyed("group",
        Select<String>(groups, group, g -> group = g, field(255), accessibilityLabel: "Property group")));
      for (key in form.keys) {
        if (OpeningFields.group(key) != group) continue;
        final label = OpeningFields.label(key);
        final current = form.read(key);
        if (form.formula(key)) {
          text(key, label + "  " + current + " (expression)");
          continue;
        }
        final choices = [for (s in OpeningFields.choices(form.kind, key)) SelectOption<String>(s,
          OpeningFields.label(s), s)];
        if (key.endsWith("Material")) {
          choices.push(SelectOption<String>("none", "Default", ""));
          for (m in plan.binding.value.material) {
            choices.push(SelectOption<String>("project:" + m.header.id, m.header.labels[0],
              "project:" + m.header.id));
          }
          for (m in materia.material.MaterialLibrary.all())
            choices.push(SelectOption<String>("catalog:" + m.id, m.name + " · Catalog", "catalog:" + m.id));
        }
        function change(v:String):Void {
          form.write(key, v);
          revision = version + 1;
        }
        if (choices.length > 0) {
          final value = (key.endsWith("Material")
            && current != "") ? materia.arch.MaterialLibrary.reference(plan, current).key() : current;
          row(key, [
            Keyed("select", Select<String>(choices, value, change, field(145), accessibilityLabel: label)),
            Keyed("label", Text(label))
          ]);
        } else {
          final unit = key == "mullions" || key == "transoms" ? "" : " (mm)";
          row(key, [
            Keyed("input", TextField(current, change, field(85), label + unit)),
            Keyed("label", Text(label + unit))
          ]);
        }
      }
      if (form.problem != "") text("invalid", form.problem + " Showing last valid preview.");
      else if (!create) {
        text("impact",
          form.affected.length + " of " + form.users.length + " openings change" + (form.affected.length == 0
          ? "" : " · " + [for (id in form.affected) plan.openingTag(id) + " #" + id].join(", ")));
      }
      final next = form.candidate;
      row("save", [button("apply", create ? "Create" : "Apply", () -> {
        final proposal = form.candidate;
        if (proposal == null || proposal != next || draft != form || base != plan
          || editor.draft != editor.accepted) {
          return;
        }
        commit(editor, plan, Ok(proposal), create);
      }, next != null && next != plan, create ? "Create type" : "Apply type changes"),
        button("cancel", "Cancel", () -> {
        base = null;
        error = "";
      }, true, create ? "Cancel new type" : "Cancel type changes")]);
    } else {
      row("new", [
        button("door", "New door type", () -> start(plan, "new", "door")),
        button("window", "New window type", () -> start(plan, "new", "window"))
      ]);
      if (item == null) {
        text("empty", "Create a shared specification here or from a selected opening.");
      }
      else {
        final choices = [for (entry in items) SelectOption<String>(entry.id,
          (entry.kind == "door" ? "Door" : "Window") + " · " + entry.name + " #" + entry.id + " (" + entry.users.length
          + ")", entry.id)];
        rows.push(Keyed("types", Select<String>(choices, item.id, id -> {
          active = id;
          error = "";
        },
          field(280), accessibilityLabel: "Opening type")));
        final model = switch OpeningTypes.prototype(plan, item.id) {
          case Ok(opening): opening;
          case Err(reason): throw Exception('Could not build opening type #${item.id}: $reason');
        };
        rows.push(Keyed("preview", OpeningPreview(model, axon)));
        text("size", model.width + " × " + model.height + " mm · " + model.operation
          + (item.kind == "window" ? " · Sill " + model.sill + " mm" : ""));
        final family = item.kind;
        final target = item.id;
        final title = item.name + " #" + item.id;
        row("manage", [
          button("edit", "Edit", () -> start(plan, "edit", family, item), true, "Edit " + title),
          button("duplicate", "Duplicate", () -> commit(editor, plan, library.duplicate(target), true), true,
            "Duplicate " + title),
          button("delete", "Delete", () -> start(plan, "delete", family, item), item.users.length == 0,
            "Delete " + title)
        ]);
        text("usage",
          item.users.length == 0 ? "No assigned openings" : "Assigned openings (" + item.users.length
          + "). Give them another type to delete this one.");
        for (user in item.users) {
          final id = user.id ?? "";
          final overrides =
            [for (key in OpeningTypes.properties(item.kind)) if (user.field(key) != null) OpeningFields.label(key)];
          rows.push(button("instance:" + id, user.labels[0] + " " + plan.openingTag(id) + " #" + id, () -> {
            if (scene.select("hxon:" + id)) {
              open = false;
              editor.setTool("Select");
              editor.followSelection("hxon:" + id);
            }
          }));
          text("overrides:" + id,
            overrides.length == 0 ? "Inherits all settings" : "Overrides " + overrides.join(", "));
        }
      }
    }
    if (error != "") text("error", error);
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return ScrollView(Column(rows, stack), viewport);
  }
}
