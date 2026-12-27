package app.editor.sketch;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchNumbers;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.sketch.edit.SketchEditor;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** The Sketch dock panel, viewport corner controls and tool strip on keyless Haxeon UI. */
class SketchPanel {
  /** The tools the strip over the viewport offers; the Sketch panel has them all. */
  static final STRIP_TOOLS:Array<String> = [
    "select", "line", "rectangle", "circle", "arc", "slot", "polygon",
    "fillet", "trim", "offset", "project-edge", "dimension"
  ];

  /** The corner of the viewport while sketching: where the sketch stands, and how to finish it (apply) or leave it (cancel). */
  public static function corner(app:ReferenceEditorApp):Null<View> {
    final scene = app.scene;
    final editor = scene.sketchEditor();
    if (editor == null) return null;
    // The editor changes in place; its revision is what says so.
    final _ = scene.sketchRevision();
    final tool = scene.sketchToolName();
    var label = "Sketch · " + (tool ?? "");
    if (tool == "project-face") label = scene.sketchMessage() == "" ? "Pick a solid face" : scene.sketchMessage();
    if (tool == "project-edge") label = scene.sketchMessage() == "" ? "Pick a solid edge" : scene.sketchMessage();
    final apply = CommandButton("scene.apply-sketch", app.commands, variant: ButtonVariant.Primary,
      displayLabel: scene.part == null ? "Finish" : "Apply", leadingIcon: IconName.Save);
    final cancel = CommandButton("scene.cancel-sketch", app.commands, displayLabel: "Cancel",
      leadingIcon: IconName.Close);
    final style = ReferenceEditorApp.actionRowStyle();
    style.width = LayoutAxis.fit(0.0, Math.max(200.0, app.viewportWidth * 0.5));
    style.childGap = 10.0;
    style.childAlignY = LayoutAlignmentY.Center;
    style.padding = Insets(10.0, 4.0, 10.0, 4.0);
    final tokens = app.appearance.theme.tokens;
    style.background = tokens.surfaceRaised;
    style.radius = haxeon.ui.CornerRadii.all(8.0);
    final conflict = inConflict(editor);
    final items = [
      Keyed("label", Text(label, null, tokens.textPrimary)),
      Keyed("divider",
        SizedBox(Divider(true, 1.0, tokens.borderStrong), LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0))),
      Keyed("status", Text(statusText(editor), null, conflict ? tokens.danger : tokens.textSecondary)),
      Keyed("apply", apply),
      Keyed("cancel", cancel)
    ];
    // A refused command answers here too: the Sketch panel may be scrolled, or behind another.
    final refusal = scene.sketchController.refused ? scene.sketchMessage() : "";
    final problem = refusal == "" ? scene.part?.sketchMessage ?? "" : refusal;
    if (problem != "")
      items.push(Keyed("problem", Text(problem, null, tokens.danger)));
    // Last, so that a hint changing with the pointer does not move the buttons; in its own scope, so that only it is rebuilt.
    items.push(Keyed("hint", ReadScope("sketch-hint", _ -> hint(app))));
    return Row(items, style);
  }

  /** What the active tool asks for next ("click the opposite corner"). */
  static function hint(app:ReferenceEditorApp):View {
    final scene = app.scene;
    final _ = scene.sketchRevision() + scene.sketchPreviewRevision();
    return Text(scene.sketchPreview()?.hint ?? "", null, app.appearance.theme.tokens.textSecondary);
  }

  static function inConflict(editor:SketchEditor):Bool {
    final status = editor.diagnostic()?.status;
    return status == "conflicting" || status == "nonconvergent";
  }

  /** Where the solver stands, in words. */
  static function statusText(editor:SketchEditor):String {
    if (editor.peek().viewPoints().length == 0) return "Empty";
    final diagnostic = editor.diagnostic();
    if (diagnostic == null) return "Not solved";
    final freedom = diagnostic.degreesOfFreedom;
    return switch diagnostic.status {
      case "fully-constrained": "Fully defined";
      case "under-constrained": freedom + (freedom == 1 ? " degree of freedom" : " degrees of freedom");
      case "conflicting": "Conflict";
      case "nonconvergent": "Could not solve";
      case "redundant": "Redundant constraints";
      default: diagnostic.status;
    };
  }

  /** A tool's button, with its name and key on hover. */
  static function toolButton(app:ReferenceEditorApp, name:String, label:String):View {
    final command = "sketch.tool." + name;
    return Tooltip(CommandButton(command, app.commands, displayLabel: label),
      Text(label + app.shortcutHint(command)), placement: TooltipPlacement.Below);
  }

  /** The sketch dock panel's rows, in sections that can be folded away (folded state is the app's, per section name). */
  static function rows(app:ReferenceEditorApp):Array<Keyed> {
    final scene = app.scene;
    final editor = scene.sketchEditor();
    final result:Array<Keyed> = [];
    if (editor == null) return result;
    // Read reactive revisions so DockPanelContent.observing rebuilds when sketch state or folded sections change.
    final _ = scene.sketchRevision() + scene.selectionRevision + app.sketchPanelRevision;
    final rowStyle = () -> {
      final style = ReferenceEditorApp.actionRowStyle();
      style.childGap = 4.0;
      style.rowGap = 4.0;
      return style;
    };
    final button = (key:String, command:String, text:String) -> Keyed(key,
      CommandButton(command, app.commands, displayLabel: text));
    final related = cadkit.sketch.edit.SketchPatternActions.related(editor);
    for (pattern in editor.peek().patterns()) {
      final id = pattern.id;
      final link = pattern.first(editor.peek());
      final circular = link.kind == "rotated";
      final title = circular ? "Circular" : "Linear";
      final suffix = related.contains(pattern) ? " · selected" : "";
      result.push(sectionHeader(app, "pattern-" + id, '$title pattern · $id$suffix'));
      function action(label:String, command:String):Keyed {
        return Keyed(command + "-" + id, Button(label, null, () -> {
          scene.sketchCommand(command, id);
          app.invalidateView();
        }, true, accessibilityLabel: label + " · " + id));
      }
      result.push(Keyed("pattern-actions-" + id, Row([
        action("Select all", "pattern-select"), action("Dissolve", "pattern-dissolve"),
        action("Delete pattern", "pattern-delete")
      ], rowStyle())));
      final issues = cadkit.sketch.edit.SketchPatternActions.blockers(editor.peek(), pattern);
      if (issues.length > 0) {
        result.push(Keyed("blocked-" + id, Text("References blocking removal")));
        for (index in 0...issues.length) {
          final issue = issues[index];
          result.push(Keyed('dependency-$id-$index', Button(issue.describe(), null, () -> {
            scene.sketchCommand("pattern-inspect", issue.id);
            app.invalidateView();
          }, true)));
        }
      }
      function field(label:String, value:String, command:String, key:String):Void {
        final fill = LayoutStyle {width = LayoutAxis.stretch()};
        // A sketch may have several patterns, so the name says which one a field is of.
        final input = TextField(value, text -> scene.previewPattern(id, command, key, text), fill, label + " · " + id,
          onSubmit: (text:String) -> {
            scene.sketchCommand(command, key + "=" + text);
            app.invalidateView();
          }, onDiagnostics: state -> {
          if (!state.focused) scene.previewPattern(id, command, key, null);
        });
        result.push(Keyed("pattern-" + id + label, Text(label)));
        result.push(Keyed("pattern-" + id + label + value, input));
      }
      field("Total", "" + pattern.count, "pattern-count", id);
      if (circular) {
        field("Step (deg)", "" + SketchNumbers.toPlaces(link.value * 180 / Math.PI, 6), "pattern-angle", id);
        result.push(Keyed("pattern-center-" + id, Button("Use selected point as center", null, () -> {
          scene.sketchCommand("pattern-center", id);
          app.invalidateView();
        }, editor.selection.points().length == 1, accessibilityLabel: "Use selected point as center · " + id)));
      } else {
        final vector = editor.peek().viewEntities().find(e -> e.id == link.third);
        if (vector != null) {
          for (c in editor.peek().viewConstraints()) {
            if (!c.reference && c.first == vector.first && c.second == vector.second
              && (c.kind == "horizontalDistance" || c.kind == "verticalDistance")) {
              field((c.kind == "horizontalDistance" ? "X" : "Y") + " step (" + editor.peek().units + ")",
                formatValue(c), "dimension", c.id);
            }
          }
        }
      }
    }
    final groups = ["create" => "DRAW", "modify" => "MODIFY", "constrain" => "DIMENSION"];
    for (group in ["create", "modify", "constrain"]) {
      final title = groups.get(group);

      final buttons:Array<Keyed> = [];
      for (tool in SketchCommands.tools()) {
        if (tool[2] == group && scene.sketchSupportsTool(tool[0])) {
          buttons.push(Keyed("sketch-tool-"
            + tool[0], toolButton(app, tool[0], tool[1])));
        }
      }
      if (buttons.length == 0) continue;
      result.push(sectionHeader(app, group, title ?? group));
      pack(result, "sketch-" + group, buttons, rowStyle);
    }
    if (scene.sketchToolName() == "move") {
      result.push(Keyed("move-hint",
        Text("Shift-drag to move fixed anchors")));
    }
    if (scene.sketchRemoval() != null)
      result.push(button("confirm-contour", "sketch.enter", "Confirm removal"));
    result.push(sectionHeader(app, "constraints", "CONSTRAINTS"));
    final constraintButtons:Array<Keyed> =
      [for (kind in SketchConstrainer.kinds()) if (scene.sketchSupportsCommand("constrain", kind))
      button("sketch-constrain-" + kind, "sketch.constrain." + kind,
      kind == "" ? "" : {final next = kind.indexAfter(kind.startIndex());
    kind.slice(kind.startIndex(), next).toUpperCase() + kind.slice(next);
    })];
    pack(result, "sketch-constraints", constraintButtons, rowStyle);
    result.push(sectionHeader(app, "solver", "SOLVER"));
    final diagnostic = editor.diagnostic();
    result.push(Keyed("sketch-status", Text(statusText(editor), null,
      inConflict(editor) ? app.appearance.theme.tokens.danger : null)));
    var message = scene.sketchMessage();
    if (message == "") message = scene.part?.sketchMessage ?? "";
    if (message != "") {
      result.push(Keyed("sketch-message", Text(message, null,
        scene.sketchController.refused || scene.part?.sketchMessage == message ? app.appearance.theme.tokens.danger
        : null)));
    }
    final repairs:Array<Keyed> = [];
    if (scene.sketchSupportsCommand("fully-define"))
      repairs.push(button("sketch-fully-define", "sketch.fully-define", "Fully define"));
    if (diagnostic != null
      && (diagnostic.status == "conflicting" || diagnostic.status == "redundant"
      || diagnostic.status == "nonconvergent")) {
      repairs.push(button("sketch-show-conflict", "sketch.select-culprits", "Show"));
      repairs.push(button("sketch-resolve", "sketch.resolve", "Resolve"));
      if (diagnostic.status == "redundant")
        repairs.push(button("sketch-remove-redundant", "sketch.remove-redundant", "Remove redundant"));
    }
    repairs.push(button("sketch-undo", "sketch.undo", "Undo"));
    repairs.push(button("sketch-redo", "sketch.redo", "Redo"));
    repairs.push(button("sketch-construction", "sketch.construction", "Construction"));
    repairs.push(button("sketch-copy", "sketch.copy", "Copy"));
    repairs.push(button("sketch-paste", "sketch.paste", "Paste"));
    repairs.push(button("sketch-delete", "sketch.delete", "Delete"));
    repairs.push(button("sketch-look-at", "sketch.look-at", "Look at"));
    repairs.push(button("sketch-slice", "sketch.slice", "Slice"));
    pack(result, "sketch-repairs", repairs, rowStyle);
    // The constraint list: pick one to select it; a selected dimension has a field for its value, above the rows so a long list cannot hide it.
    final constraints = [for (constraint in editor.peek().viewConstraints()) if (!constraint.id.startsWith("ext."))
      constraint];
    if (constraints.length > 0) {
      final names = authoredNames(app);
      result.push(sectionHeader(app, "list", "CONSTRAINT LIST (" + constraints.length + ")"));
      final picked = editor.selection.constraints();
      for (constraint in constraints) {
        if (picked.length == 1 && constraint.id == picked[0] && canType(app, constraint)) {
          final id = constraint.id;
          final fieldStyle = LayoutStyle();
          fieldStyle.width = LayoutAxis.stretch();
          final field = TextField(formatValue(constraint), null, fieldStyle,
            kindLabel(constraint.kind) + " " + (names.get(id) ?? id), onSubmit: (text:String) -> {
              scene.sketchCommand("dimension", id + "=" + text);
              app.invalidateView();
            });
          result.push(Keyed("sketch-dimension-field:" + id + ":" + constraint.value, field));
        }
      }
      for (constraint in constraints) {
        final id = constraint.id;
        final row = Button(describe(constraint, editor, names.get(id)), null, () -> {
          scene.sketchSelectConstraint(id);
          app.invalidateView();
        }, true, null, editor.selection.hasConstraint(id));
        result.push(Keyed("sketch-constraint-" + id, row));
      }
    }
    return result;
  }

  /** The names the part's source gives its sketch's constraints ("Reach"), by constraint id. A block without one is labelled by its id or kind. */
  static function authoredNames(app:ReferenceEditorApp):Map<String, String> {
    final names = Map<String, String>();
    final part = app.scene.part;
    final sketch = part?.activeSketch?.id;
    if (part != null && sketch != null) {
      for (node in part.current.sceneTree()) {
        if (node.parentId == sketch && node.label != "" && node.label != node.id && node.label != node.kind)
          names.set(node.id, node.label);
      }
    }
    return names;
  }

  /** Whether a constraint's value can be typed over: a driving dimension, and in a part one the source gives as a number, not a formula. */
  static function canType(app:ReferenceEditorApp, constraint:SketchConstraint):Bool {
    if (constraint.reference || !SketchConstraint.isDimension(constraint.kind)) return false;
    final part = app.scene.part;
    if (part == null) return true;
    final node = part.current.sceneNode(constraint.id);
    // A constraint added in this draft is not in the source yet.
    if (node == null) return true;
    final field = cadkit.parametric.HxonSketch.dimensionField(node.kind);
    return field != null && part.current.inspectorRow(node.id, field)?.isEditableLiteral == true;
  }

  /** A constraint's kind in words: "horizontal distance" for "horizontalDistance". */
  static function kindLabel(kind:String):String {
    var words = "";
    for (idx in kind.indices()) {
      final letter = kind.slice(idx, kind.indexAfter(idx));
      final small = letter.toLowerCase();
      words += letter == small ? letter : " " + small;
    }
    return words;
  }

  static function describe(constraint:SketchConstraint, editor:SketchEditor, name:Null<String>):String {
    final pose = editor.solution();
    final value = if (constraint.reference
      && pose != null) " = " + cadkit.sketch.edit.SketchAnnotations.valueText(constraint,
      pose) else if (SketchConstraint.isDimension(constraint.kind)) " = " + formatValue(constraint) else "";
    final kind = kindLabel(constraint.kind);
    return (name == null ? kind + " · " + constraint.id : name + " · " + kind) + value
      + (constraint.reference ? " (ref)" : "") + (constraint.inactive ? " (off)" : "");
  }

  static function formatValue(constraint:SketchConstraint):String
    return ("" + (SketchNumbers.toPlaces(constraint.kind == "angle" ? constraint.value * 180 / Math.PI
      : constraint.value, 4))) + (constraint.kind == "angle" ? " deg" : "");

  /** Lays a group's buttons out in one row that wraps where the panel ends, so a narrow one leaves no gaps in it. */
  static function pack(result:Array<Keyed>, prefix:String, buttons:Array<Keyed>, rowStyle:() -> LayoutStyle):Void
    if (buttons.length > 0) result.push(Keyed(prefix + "-row", Row(buttons, rowStyle())));

  /** A flat heading, set as the other panels' are, that folds the rows under it away; what is folded is kept on the app by section name. */
  static function sectionHeader(app:ReferenceEditorApp, name:String, title:String):Keyed {
    final folded = app.sketchFolded.exists(name);
    final label = (folded ? "+ " : "- ") + title;
    final style = LayoutStyle();
    style.width = LayoutAxis.stretch();
    final header = Button(label, style, () -> {
      if (app.sketchFolded.exists(name)) app.sketchFolded.remove(name);
      else app.sketchFolded.set(name, true);
      app.sketchPanelRevision++;
      app.invalidateView();
    }, true, ButtonVariant.Navigation, classes: [EditorStyles.ToolbarButton],
      labelView: app.sectionHeading(label));
    return Keyed("sketch-section-" + name, header);
  }

  /** Drops the rows of folded sections: a section runs from its header to the next one. */
  static function foldedAway(app:ReferenceEditorApp, all:Array<Keyed>):Array<Keyed> {
    final result:Array<Keyed> = [];
    var hiding = false;
    for (row in all) {
      final key = row.key.rawValue;
      if (key.startsWith("sketch-section-")) {
        hiding = app.sketchFolded.exists(key.removePrefix("sketch-section-"));
        result.push(row);
      } else if (!hiding) {
        result.push(row);
      }
    }
    return result;
  }

  /** The Sketch dock panel: a scrolling column of foldable sections. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final _ = context;
    final content = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 6.0,
      rowGap = 6.0
    };
    final scroll = ReferenceEditorApp.fillStyle();
    scroll.background = app.appearance.theme.tokens.surface;
    final items = app.scene.hasActiveSketchEdit() ? foldedAway(app, SketchPanel.rows(app)) : [
      Keyed("sketch-idle", Text("Not sketching. Create a sketch to see its tools here."))
    ];
    return ScrollView(Column(items, content), scroll);
  }

  /** The tools most used while drawing, as a strip along the top of the viewport. */
  public static function strip(app:ReferenceEditorApp):Null<View> {
    if (!app.scene.hasActiveSketchEdit()) return null;
    final style = ReferenceEditorApp.actionRowStyle();
    style.wrapMode = LayoutWrapMode.Wrap;
    style.childGap = 4.0;
    style.rowGap = 4.0;
    style.width = LayoutAxis.stretch();
    final buttons:Array<Keyed> = [];
    for (name in STRIP_TOOLS) {
      for (tool in SketchCommands.tools()) {
        if (tool[0] == name && app.scene.sketchSupportsTool(name))
          buttons.push(Keyed("sketch-strip-" + name, toolButton(app, name, tool[1])));
      }
    }
    buttons.push(Keyed("sketch-strip-construction",
      Tooltip(CommandButton("sketch.construction", app.commands, displayLabel: "Construction"),
      Text("Construction" + app.shortcutHint("sketch.construction")), placement: TooltipPlacement.Below)));
    buttons.push(Keyed("sketch-strip-slice",
      Tooltip(CommandButton("sketch.slice", app.commands, displayLabel: "Slice"),
      Text("Slice model at sketch plane"), placement: TooltipPlacement.Below)));
    return Row(buttons, style);
  }
}
