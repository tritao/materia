package app.editor.cad;

import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.cad.PatternDraft;
import app.project.ProjectDocumentSession;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.authoring.OccurrencePattern;
import machinekit.authoring.PatternEdit;

/** Create and edit linked-part patterns from a seed, one of its copies, or the pattern's hierarchy group. */
class PatternInspector {
  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, project:RecipeProject,
      treeKey:String, selectTreeKey:(String) -> Void, blocked:() -> Bool, redraw:() -> Void):Void {
    var draft = session.patternDraft;
    if (draft != null && (!draft.live(session) || draft.treeKey != treeKey)) {
      draft.cancel();
      draft = null;
      redraw();
    }
    if (!session.canSaveAssembly()) return;
    final view = project.current;
    final source = view.source;
    final selected = session.scene.selectedId;
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && session.scene.selectedId == selected;
    function message(key:String, text:String):Void rows.push(new Keyed(key,
      new Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    function open(next:() -> PatternDraft):Void {
      if (!available()) return;
      session.patternDraft = next();
      redraw();
    }
    if (draft != null) {
      appendDraft(rows, session, draft, message, available, selectTreeKey, redraw);
      return;
    }

    // The pattern group, or the pattern that generated the selected copy.
    var owner:Null<String> = null;
    if (treeKey.startsWith("recipe-pattern:")) owner = treeKey.removePrefix("recipe-pattern:");
    final member = view.memberOf(selected);
    if (member != null && member.contains("/")) {
      final first = member.split("/")[0];
      final block = source.document.byId(first);
      if (block != null && OccurrencePattern.isPattern(block.kind)) owner = first;
    }
    function editButton(id:String):Void {
      final block = source.document.byId(id);
      final label = block == null ? id : block.labels[0];
      rows.push(new Keyed("pattern-edit-" + id, new Button('Edit pattern $label #$id', null,
        () -> open(() -> PatternDraft.edit(session, id, treeKey)), available())));
    }
    if (owner != null) {
      if (source.document.byId(owner) != null) editButton(owner);
      return;
    }
    if (member == null || source.document.byId(member)?.kind != "linkedPart") return;
    rows.push(new Keyed("pattern-heading", new Text("Patterns")));
    for (block in PatternEdit.patternsOf(source, member)) editButton(block.id ?? "");
    final refusal = PatternEdit.refusal(source, member);
    if (refusal != null) {
      message("pattern-refusal", refusal);
      return;
    }
    rows.push(new Keyed("pattern-add-linear", new Button("Add linear pattern", null,
      () -> open(() -> PatternDraft.create(session, OccurrencePattern.LINEAR, member, treeKey)), available())));
    rows.push(new Keyed("pattern-add-circular", new Button("Add circular pattern", null,
      () -> open(() -> PatternDraft.create(session, OccurrencePattern.CIRCULAR, member, treeKey)), available())));
  }

  static function appendDraft(rows:Array<Keyed>, session:ProjectDocumentSession, draft:PatternDraft,
      message:(String, String) -> Void, available:() -> Bool, selectTreeKey:(String) -> Void,
      redraw:() -> Void):Void {
    final spec = draft.spec;
    final id = spec.id;
    final block = id == null ? null : draft.base.document.byId(id);
    final label = block == null ? null : block.labels[0];
    final word = spec.kind == OccurrencePattern.LINEAR ? "linear" : "circular";
    final prefix = "pattern-" + (id ?? "new-" + word + "-" + spec.seed) + "-";
    function current():Bool return available() && draft.live(session);
    message(prefix + "heading", (id == null ? 'New $word pattern' : 'Edit $label #$id') + ' · seed #${spec.seed}');
    function change(edit:() -> Void):Void {
      if (!current()) return;
      edit();
      redraw();
    }
    function fill():LayoutStyle {
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      return style;
    }
    for (key in PatternEdit.keys(spec.kind)) {
      final title = switch key {
        case "space": "Pattern space";
        case "count": "Count, including the seed";
        case "dx": "Step X (mm)";
        case "dy": "Step Y (mm)";
        case "dz": "Step Z (mm)";
        case "angle": "Angle per copy (°)";
        case "axis": "Axis";
        case "centerX": "Centre X (mm)";
        case "centerY": "Centre Y (mm)";
        default: "Centre Z (mm)";
      };
      final driven = draft.locked.get(key);
      if (driven != null) {
        message(prefix + key, '$title: $driven · Driven by HXON');
        continue;
      }
      message(prefix + key + "-title", title);
      if (key == "axis" || key == "space") {
        final options:Array<SelectOption<String>> = [];
        if (key == "axis") {
          for (axis in ["x", "y", "z"]) options.push(new SelectOption(axis, "Axis · " + axis.toUpperCase(), axis));
        } else {
          options.push(new SelectOption("world", "World axes", "world"));
          options.push(new SelectOption("seed", "Seed axes · moves with seed", "seed"));
        }
        rows.push(new Keyed(prefix + key, new Select<String>(options, spec.fields.get(key) ?? options[0].value,
          value -> change(() -> draft.set(key, value)), fill(), current(), title)));
      } else {
        final input = fill();
        input.height = LayoutAxis.fixed(32);
        rows.push(new Keyed(prefix + key, new TextField(spec.fields.get(key) ?? "",
          text -> change(() -> draft.set(key, text)), input, title, enabled: current())));
      }
    }

    switch draft.preview {
      case Ok(pattern): message(prefix + "preview", 'Preview: ${pattern.slots.length} copies, outlined in orange');
      case Err(reason): message(prefix + "invalid", reason);
    }
    final failure = draft.error;
    if (failure != null) message(prefix + "error", failure);
    rows.push(new Keyed(prefix + "apply", new Button("Apply pattern", null, () -> {
      if (!current()) return;
      final selected = session.scene.selectedId;
      if (draft.apply(session)) {
        session.patternDraft = null;
        // A suppressed or removed slot takes its selection with it. Fall back to the seed.
        if (draft.treeKey.startsWith("recipe-pattern:")) selectTreeKey(draft.treeKey);
        else selectTreeKey(session.scene.object(selected) != null ? selected : RecipeScene.objectId(spec.seed));
      }
      redraw();
    }, current() && draft.preview.match(Ok(_)))));
    rows.push(new Keyed(prefix + "cancel", new Button("Cancel pattern", null, () -> {
      if (!current()) return;
      session.patternDraft = null;
      redraw();
    }, current())));

    final suppressed = spec.suppressed;
    if (suppressed == null) {
      message(prefix + "suppressed", "Suppressed slots are driven by HXON");
    }
    else {
      final countText = spec.fields.get("count") ?? draft.locked.get("count") ?? "";
      final count = Math.trunc(Math.min(OccurrencePattern.MAX_COUNT, Float.parse(countText).unwrapOr(0.0)));
      for (slot in 1...count) {
        final off = suppressed.contains(slot);
        rows.push(new Keyed(prefix + "slot-" + slot, new Button(off ? 'Restore slot $slot' : 'Suppress slot $slot',
          null, () -> change(() -> draft.toggle(slot)), current())));
      }
    }
  }
}
