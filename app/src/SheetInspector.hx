package app;

import archkit.SheetEdit;
import archkit.SheetExport;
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

class SheetInspector {
  static function exportPdf(editor:ArchitectureSession, files:Null<SceneFileDialogs>, all:Bool):Void {
    editor.sheets.exported = "";
    if (files == null) {
      editor.reportSheetStatus("PDF export requires the desktop file chooser");
      return;
    }
    final id = all ? null : editor.sheets.active;
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXD draft before exporting");
      return;
    }
    // The file must show what the form shows.
    if (!editor.sheets.settle(editor)) return;
    final plan = editor.plan;
    files.chooseExport("Export PDF", all ? "Drawing set.pdf" : "Sheet.pdf", (path, error) -> {
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        if (editor.plan != plan || editor.sheets.edited(plan)) {
          editor.reportSheetStatus("The drawing changed. Start export again.");
          return;
        }
        switch SheetExport.pdf(plan, id, path) {
          case Ok():
            editor.reportSheetStatus("");
            editor.sheets.exported = "Saved " + path;
          case Err(reason): editor.reportSheetStatus(reason);
        }
      }
    });
  }

  /** Fills a narrow dock and stops growing at `widest`. Fields side by side start from nothing, so they share evenly. */
  static function field(widest:Float):LayoutStyle {
    final s = new LayoutStyle();
    s.width = LayoutAxis.grow(0, widest, 1, 0);
    s.height = LayoutAxis.fixed(30);
    return s;
  }

  public static function build(editor:ArchitectureSession, files:Null<SceneFileDialogs>):View {
    final settings = editor.sheets;
    final plan = editor.plan;
    final sheet = settings.current(plan);
    final rows:Array<Keyed> = [];
    // The card on an empty sheet has a button with the same text, so this one names its place.
    final set = new Button("Create drawing set", null, () -> settings.addSet(editor),
      accessibilityLabel: "Create drawing set from the Inspector");
    final stack = new LayoutStyle();
    stack.width = LayoutAxis.stretch();
    stack.padding = new Insets(10, 10, 10, 10);
    stack.childGap = 9;
    final bar = new LayoutStyle();
    bar.width = LayoutAxis.grow();
    bar.childGap = 6;
    bar.rowGap = 6;
    bar.wrapMode = LayoutWrapMode.Wrap;
    function row(key:String, children:Array<Keyed>):Void rows.push(new Keyed(key, new Row(children, bar)));
    if (sheet == null) {
      row("start", [
        new Keyed("new", new Button("New sheet", null, () -> settings.add(editor, false))),
        new Keyed("set", set)
      ]);
      if (editor.message != "") rows.push(new Keyed("message",
        new Text(editor.message, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
      return new Column(rows, stack);
    }
    // Two fields that stay on one line, however narrow the dock.
    final pair = new LayoutStyle();
    pair.width = LayoutAxis.grow(0, 260);
    pair.childGap = 6;
    final edited = settings.edited(plan);
    final submit = (_:String) -> {
      _ = settings.settle(editor);
    };
    final wide = field(260);
    final half = field(127);
    rows.push(new Keyed("heading", new Text("Drawing sheet")));
    rows.push(new Keyed("title",
      new TextField(settings.title, s -> settings.title = s, wide, "Sheet title", placeholder: "Title",
      onSubmit: submit)));
    rows.push(new Keyed("paper", new Row([
      new Keyed("number",
        new TextField(settings.number, s -> settings.number = s, half, "Sheet number", placeholder: "Number",
        onSubmit: submit)),
      new Keyed("size",
        new Select<String>([for (p in ["A0", "A1", "A2", "A3", "A4"]) new SelectOption<String>(p, p, p)],
        settings.paper, s -> settings.paper = s, half, accessibilityLabel: "Paper size"))
    ], pair)));
    row("orientation", [new Keyed("turn",
      new Button(settings.portrait ? "Portrait" : "Landscape", null, () -> settings.portrait = !settings.portrait)),
      new Keyed("apply", new Button("Apply", null, () -> {
        _ = settings.settle(editor);
      }, enabled: edited)),
        new Keyed("revert", new Button("Revert", null, () -> settings.revert(editor), enabled: edited))]);
    if (edited) rows.push(new Keyed("pending",
      new Text("Not applied yet. Switching sheets or exporting a PDF applies these changes.", null, null,
      TextStyleOverride.paragraph(TextWrap.Word))));
    row("manage", [
      new Keyed("set", set),
      new Keyed("duplicate", new Button("Duplicate", null, () -> settings.add(editor, true),
        accessibilityLabel: "Duplicate sheet")),
      new Keyed("delete",
        new Button("Delete sheet", null, () -> editor.create(SheetEdit.remove(plan, settings.active))))
    ]);
    rows.push(new Keyed("viewHeading", new Text("Place a view")));
    final options = [for (l in plan.levels) new SelectOption<String>(l.id, "Plan / " + l.label, l.id)];
    for (s in archkit.NamedSection.list(plan)) options.push(new SelectOption<String>(s.id, "Section / " + s.name,
      s.id));
    for (v in archkit.NamedElevation.list(plan)) options.push(new SelectOption<String>(v.id, "Elevation / " + v.name,
      v.id));
    for (s in plan.binding.value.schedule) {
      final id = s.header.id ?? "";
      options.push(new SelectOption<String>(id, "Schedule / " + s.header.labels[0], id));
    }
    final target = options.exists(o -> o.value == settings.target) ? settings.target : plan.levels[0].id;
    rows.push(new Keyed("source",
      new Select<String>(options, target, key -> settings.target = key, wide, accessibilityLabel: "View to place")));
    if (archkit.Schedules.find(plan, target) != null)
      rows.push(new Keyed("placeTable", new Button("Place schedule", null, () -> settings.size(editor, true, target))));
    else row("scale", [
      new Keyed("ratio", new Text("1 /")),
      new Keyed("scale", new TextField(settings.scale, s -> settings.scale = s, field(82), "Scale denominator")),
      new Keyed("place", new Button("Place", null, () -> settings.size(editor, true, target)))
    ]);
    if (sheet.viewport.length > 0) {
      rows.push(new Keyed("viewportHeading", new Text("Selected viewport")));
      final items = [new SelectOption<String>("none", "Select a viewport", "")];
      var tableSelected = false;
      for (v in sheet.viewport) {
        final schedule = archkit.Schedules.find(plan, v.view);
        if (v.header.id == settings.selected) tableSelected = schedule != null;
        final label = schedule == null
          ? v.header.labels[0] + "   1:" + v.scale : "Schedule / " + schedule.header.labels[0];
        items.push(new SelectOption<String>(v.header.id ?? "", label, v.header.id ?? ""));
      }
      rows.push(new Keyed("viewports", new Select<String>(items, settings.selected,
        key -> settings.select(plan, key), wide, accessibilityLabel: "Viewport on sheet")));
      if (tableSelected) rows.push(new Keyed("removeTable", new Button("Remove schedule", null,
        () -> editor.create(SheetEdit.remove(plan, settings.selected)))));
      else if (settings.selected != "") row("edit", [
        new Keyed("rescale", new Button("Set scale", null, () -> settings.size(editor, false, target))),
        new Keyed("remove",
          new Button("Remove view", null, () -> editor.create(SheetEdit.remove(plan, settings.selected))))
      ]);
      final selected = sheet.viewport.find(v -> v.header.id == settings.selected);
      if (selected != null && plan.levels.exists(l -> l.id == selected.view)) {
        rows.push(new Keyed("dimensions",
          new Button(selected.dimensions ? "Hide dimension chains" : "Show dimension chains",
          null, () -> editor.create(SheetEdit.dimensions(plan, settings.selected, !selected.dimensions)))));
      }
      rows.push(new Keyed("snap",
        new Button(settings.snap ? "Snap on" : "Snap off", null, () -> settings.snap = !settings.snap)));
    }
    row("pdf", [
      new Keyed("single", new Button("Sheet PDF", null, () -> exportPdf(editor, files, false))),
      new Keyed("all", new Button("Set PDF", null, () -> exportPdf(editor, files, true)))
    ]);
    final status = editor.message != "" ? editor.message : settings.exported;
    if (status != "") rows.push(new Keyed("message",
      new Text(status, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
    final viewport = new LayoutStyle();
    viewport.width = LayoutAxis.grow();
    viewport.height = LayoutAxis.grow();
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
