package machinekit.recipe.ui;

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
import machinekit.authoring.AssemblyRelations.AssemblyRelation;
import machinekit.authoring.MotorMountEdit;
import machinekit.authoring.OccurrencePattern;
import machinekit.authoring.PatternEdit;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;

/** Fastener, pattern, and relation sections of the mechanical recipe inspector. */
class RecipeInspectorSections {
  static function growField():LayoutStyle {
    final style = LayoutStyle();
    style.width = LayoutAxis.grow();
    return style;
  }

  static function paragraph(rows:Array<Keyed>, key:String, text:String):Void {
    rows.push(Keyed(key, Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
  }

  /** Screw or through bolt placement on the selected motor plate, according to its motor's flange. */
  public static function appendFasteners(rows:Array<Keyed>, session:RecipeSessionSurface, project:RecipeProject,
      blocked:() -> Bool):Void {
    if (!session.canSaveRecipeAssembly()) return;
    final view = project.current;
    final scene = session.recipeScene;
    final selected = scene.selectedId;
    final plate = view.memberOf(selected);
    if (plate == null) return;
    final mounts = view.motorMounts();
    if (!mounts.isPlate(plate)) return;
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && scene.selectedId == selected;
    if (mounts.throughBolted(plate)) {
      appendBolts(rows, session, mounts, plate, available);
      return;
    }
    rows.push(Keyed("screw-heading", Text("Socket head cap screw")));
    final seats = switch mounts.screwSeats(plate) {
      case Ok(value): value;
      case Err(reason):
        paragraph(rows, "screw-unsupported", reason);
        return;
    };
    final free = seats.filter(seat -> seat.occupant == null);
    if (free.length == 0) {
      rows.push(Keyed("screw-full", Text("Every screw seat is occupied")));
      return;
    }
    final seat = free.find(candidate -> candidate.connector == session.screwSeatChoice) ?? free[0];
    final chosen = session.screwLengthChoice;
    final length = chosen != null && seat.lengths.contains(chosen) ? chosen : seat.lengths[0];
    final key = "screw-" + plate + "-";
    rows.push(Keyed(key + "seat",
      Select<String>([for (candidate in free) SelectOption(candidate.connector, "Seat · " + candidate.connector,
      candidate.connector)],
      seat.connector, value -> {
        session.screwSeatChoice = value;
      }, growField(), available(), "Screw seat")));
    rows.push(Keyed(key + "size",
      Select<String>([SelectOption(seat.size, "Size · " + seat.size + " (flange thread)", seat.size)],
      seat.size, _ -> {}, growField(), available(), "Screw size")));
    rows.push(Keyed(key + "length", Select<String>([for (value in seat.lengths) SelectOption("" + value,
      "Length · " + value + " mm", "" + value)],
      "" + length, value -> {
        session.screwLengthChoice = Float.parse(value).unwrapOr(Math.NaN);
      }, growField(), available(), "Screw length")));
    rows.push(Keyed(key + "place", Button("Place screw", null, () -> {
      if (!available()) return;
      switch session.placeScrew(mounts.source, plate, seat.connector, seat.size, length) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.placementError = reason;
      }
    }, available())));
  }

  static function appendBolts(rows:Array<Keyed>, session:RecipeSessionSurface,
      mounts:MotorMountEdit, plate:String, available:() -> Bool):Void {
    rows.push(Keyed("bolt-heading", Text("Through bolt and nut")));
    final seats = switch mounts.boltSeats(plate) {
      case Ok(value): value;
      case Err(reason):
        paragraph(rows, "bolt-unsupported", reason);
        return;
    };
    final free = seats.filter(seat -> seat.occupant == null);
    if (free.length == 0) {
      paragraph(rows, "bolt-full", "Every bolt seat is occupied");
      return;
    }
    final seat = free.find(candidate -> candidate.connector == session.screwSeatChoice) ?? free[0];
    final hardware = seat.hardware;
    final key = "bolt-" + plate + "-";
    rows.push(Keyed(key + "seat",
      Select<String>([for (candidate in free) SelectOption(candidate.connector, "Seat · " + candidate.connector,
      candidate.connector)],
      seat.connector, value -> {
        session.screwSeatChoice = value;
      }, growField(), available(), "Bolt seat")));
    paragraph(rows, key + "hardware",
      '${hardware.size} x ${hardware.length} mm socket head screw, two washers and a nut');
    rows.push(Keyed(key + "place", Button("Place bolt stack", null, () -> {
      if (!available()) return;
      switch session.placeBoltStack(mounts.source, plate, seat.connector) {
        case Ok(_): session.placementError = null;
        case Err(reason): session.placementError = reason;
      }
    }, available())));
  }

  /** Create and edit linked-part patterns from a seed, one of its copies, or the pattern's hierarchy group. */
  public static function appendPatterns(rows:Array<Keyed>, session:RecipeSessionSurface, project:RecipeProject,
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
    final selected = session.recipeScene.selectedId;
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && session.recipeScene.selectedId == selected;
    function open(next:() -> PatternDraft):Void {
      if (!available()) return;
      session.patternDraft = next();
      redraw();
    }
    if (draft != null) {
      appendPatternDraft(rows, session, draft, available, selectTreeKey, redraw);
      return;
    }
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
      rows.push(Keyed("pattern-edit-" + id, Button('Edit pattern $label #$id', null,
        () -> open(() -> PatternDraft.edit(session, id, treeKey)), available())));
    }
    if (owner != null) {
      if (source.document.byId(owner) != null) editButton(owner);
      return;
    }
    if (member == null || source.document.byId(member)?.kind != "linkedPart") return;
    rows.push(Keyed("pattern-heading", Text("Patterns")));
    for (block in PatternEdit.patternsOf(source, member)) editButton(block.id ?? "");
    final refusal = PatternEdit.refusal(source, member);
    if (refusal != null) {
      paragraph(rows, "pattern-refusal", refusal);
      return;
    }
    rows.push(Keyed("pattern-add-linear", Button("Add linear pattern", null,
      () -> open(() -> PatternDraft.create(session, OccurrencePattern.LINEAR, member, treeKey)), available())));
    rows.push(Keyed("pattern-add-circular", Button("Add circular pattern", null,
      () -> open(() -> PatternDraft.create(session, OccurrencePattern.CIRCULAR, member, treeKey)), available())));
  }

  static function appendPatternDraft(rows:Array<Keyed>, session:RecipeSessionSurface, draft:PatternDraft,
      available:() -> Bool, selectTreeKey:(String) -> Void, redraw:() -> Void):Void {
    final spec = draft.spec;
    final id = spec.id;
    final block = id == null ? null : draft.base.document.byId(id);
    final label = block == null ? null : block.labels[0];
    final word = spec.kind == OccurrencePattern.LINEAR ? "linear" : "circular";
    final prefix = "pattern-" + (id ?? "new-" + word + "-" + spec.seed) + "-";
    function current():Bool return available() && draft.live(session);
    paragraph(rows, prefix + "heading",
      (id == null ? 'New $word pattern' : 'Edit $label #$id') + ' · seed #${spec.seed}');
    function change(edit:() -> Void):Void {
      if (!current()) return;
      edit();
      redraw();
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
        paragraph(rows, prefix + key, '$title: $driven · Driven by HXON');
        continue;
      }
      paragraph(rows, prefix + key + "-title", title);
      if (key == "axis" || key == "space") {
        final options:Array<SelectOption<String>> = [];
        if (key == "axis") {
          for (axis in ["x", "y", "z"]) options.push(SelectOption(axis, "Axis · " + axis.toUpperCase(), axis));
        } else {
          options.push(SelectOption("world", "World axes", "world"));
          options.push(SelectOption("seed", "Seed axes · moves with seed", "seed"));
        }
        rows.push(Keyed(prefix + key, Select<String>(options, spec.fields.get(key) ?? options[0].value,
          value -> change(() -> draft.set(key, value)), growField(), current(), title)));
      } else {
        final input = growField();
        input.height = LayoutAxis.fixed(32);
        rows.push(Keyed(prefix + key, TextField(spec.fields.get(key) ?? "",
          text -> change(() -> draft.set(key, text)), input, title, enabled: current())));
      }
    }

    switch draft.preview {
      case Ok(pattern):
        paragraph(rows, prefix + "preview", 'Preview: ${pattern.slots.length} copies, outlined in orange');
      case Err(reason):
        paragraph(rows, prefix + "invalid", reason);
    }
    final failure = draft.error;
    if (failure != null) paragraph(rows, prefix + "error", failure);
    rows.push(Keyed(prefix + "apply", Button("Apply pattern", null, () -> {
      if (!current()) return;
      final selected = session.recipeScene.selectedId;
      if (draft.apply(session)) {
        session.patternDraft = null;
        if (draft.treeKey.startsWith("recipe-pattern:")) selectTreeKey(draft.treeKey);
        else selectTreeKey(session.recipeScene.sceneObject(selected) != null
          ? selected : RecipeScene.objectId(spec.seed));
      }
      redraw();
    }, current() && draft.preview.match(Ok(_)))));
    rows.push(Keyed(prefix + "cancel", Button("Cancel pattern", null, () -> {
      if (!current()) return;
      session.patternDraft = null;
      redraw();
    }, current())));

    final suppressed = spec.suppressed;
    if (suppressed == null) {
      paragraph(rows, prefix + "suppressed", "Suppressed slots are driven by HXON");
    } else {
      final countText = spec.fields.get("count") ?? draft.locked.get("count") ?? "";
      final count = Math.trunc(Math.min(OccurrencePattern.MAX_COUNT, Float.parse(countText).unwrapOr(0.0)));
      for (slot in 1...count) {
        final off = suppressed.contains(slot);
        rows.push(Keyed(prefix + "slot-" + slot, Button(off ? 'Restore slot $slot' : 'Suppress slot $slot',
          null, () -> change(() -> draft.toggle(slot)), current())));
      }
    }
  }

  /** Navigation within the current accepted recipe. Selecting a counterpart never edits the recipe. */
  public static function appendRelations(rows:Array<Keyed>, session:RecipeSessionSurface, project:RecipeProject,
      select:(String) -> Void, blocked:() -> Bool):Void {
    final view = project.current;
    final assembly = view.assembly;
    final selected = session.recipeScene.selectedId;
    final path = view.memberOf(selected);
    if (assembly == null || path == null) return;
    final relations = assembly.relations;
    final incoming = relations.dependsOn(path);
    final outgoing = relations.usedBy(path);
    if (incoming.length == 0 && outgoing.length == 0) return;
    function available():Bool return !blocked() && session.mechanical == project && project.current == view
      && session.recipeScene.selectedId == selected && session.patternDraft == null;
    function link(key:String, target:String, label:String):Void {
      rows.push(Keyed("relations-go-" + key, Button(label, null, () -> {
        if (available()) select(target);
      }, available())));
    }
    function occurrence(key:String, other:String):Void {
      final target = RecipeScene.objectId(other);
      final label = session.recipeScene.sceneObject(target)?.label ?? other;
      link(key, target, '$label · #$other');
    }
    paragraph(rows, "relations-heading", "Relations");
    for (rule in incoming) {
      paragraph(rows, "relations-in-" + rule.id, "Depends on · " + describeRelation(rule));
      occurrence("in-" + rule.id, rule.parent);
    }
    for (rule in outgoing) {
      final key = "out-" + rule.id;
      paragraph(rows, "relations-" + key, "Used by · " + describeRelation(rule));
      if (rule.children.length == 0) paragraph(rows, "relations-" + key + "-empty", "No active copies");
      else if (rule.children.length == 1) occurrence(key, rule.children[0]);
      else link(key, "recipe-pattern:" + rule.id, 'Show ${rule.children.length} copies · #${rule.id}');
    }
    final impact = relations.impact(path);
    final direct = impact.direct.length;
    final additional = impact.transitive.length;
    if (direct > 0) {
      paragraph(rows, "relations-reach",
        'May affect $direct directly' + (additional > 0 ? ' · $additional more indirectly' : ""));
    }
  }

  static function describeRelation(rule:AssemblyRelation):String {
    final id = "#" + rule.id;
    return switch rule.kind {
      case Fixed: 'Fixed mate $id';
      case Face(axis): 'Face mate $id · ' + axis.toUpperCase();
      case Pattern: 'Pattern $id';
      case Concentric(axes, joint):
        final motion = joint == null ? "" : ' · ${joint.type} #${joint.id}';
        'Concentric $id · ' + axes.join("").toUpperCase() + motion;
    };
  }
}
