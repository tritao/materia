package materia.cad.ui;

import app.core.ui.EditorStyles;
import haxeon.ui.component.ReadScope;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchNumbers;
import materia.cad.sketch.edit.SketchConstrainer;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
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
import std.collections.ReadonlyArray;

/** The Sketch dock panel, viewport corner controls and tool strip on keyless Haxeon UI. */
class SketchPanel {
  /** The tools the strip over the viewport offers; the Sketch panel has them all. */
  static final STRIP_TOOLS:ReadonlyArray<String> = [
    "select", "line", "rectangle", "circle", "arc", "ellipse", "slot", "polygon",
    "fillet", "trim", "offset", "mirror", "linear-pattern", "circular-pattern",
    "project-edge", "dimension"
  ];

  /** The corner of the viewport while sketching: where the sketch stands, and how to finish it (apply) or leave it (cancel). */
  public static function corner(host:WorkbenchHost, scene:CadPartSceneSurface):Null<View> {
    final controller = scene.sketchControllerRef();
    final editor = controller.editor();
    if (editor == null) return null;
    // The editor changes in place; its revision is what says so.
    final _ = scene.sketchRevision();
    final tool = controller.toolName();
    var label = "Sketch · " + (tool ?? "");
    if (tool == "project-face") label = controller.message == "" ? "Pick a solid face" : controller.message;
    if (tool == "project-edge") label = controller.message == "" ? "Pick a solid edge" : controller.message;
    final part = scene.activePart();
    final apply = CommandButton("scene.apply-sketch", host.commands, variant: ButtonVariant.Primary,
      displayLabel: part == null ? "Finish" : "Apply", leadingIcon: IconName.Save);
    final cancel = CommandButton("scene.cancel-sketch", host.commands, displayLabel: "Cancel",
      leadingIcon: IconName.Close);
    final style = EditorStyles.actionRowStyle();
    style.width = LayoutAxis.fit(0.0, Math.max(200.0, host.viewportWidthPx() * 0.5));
    style.childGap = 10.0;
    style.childAlignY = LayoutAlignmentY.Center;
    style.padding = Insets(10.0, 4.0, 10.0, 4.0);
    final tokens = host.themeTokens();
    style.background = tokens.surfaceRaised;
    style.radius = haxeon.ui.CornerRadii.all(8.0);
    final dark = tokens.surface.red < 0.5;
    final empty = editor.peek().viewPoints().length == 0;
    final conflict = !empty && inConflict(editor);
    final redundant = !empty && isRedundant(editor);
    final constrained = !empty && editor.diagnostic()?.status == "fully-constrained";
    final under = !empty && editor.diagnostic()?.status == "under-constrained";
    final statusBg = if (conflict) haxeon.ui.Color.rgba(0.84, 0.22, 0.22, dark ? 0.24 : 0.16)
      else if (redundant) haxeon.ui.Color.rgba(0.96, 0.68, 0.14, dark ? 0.24 : 0.18)
      else if (constrained) haxeon.ui.Color.rgba(0.18, 0.74, 0.42, dark ? 0.22 : 0.16)
      else if (under) haxeon.ui.Color.rgba(0.26, 0.58, 0.96, dark ? 0.22 : 0.14)
      else null;
    final statusColor = if (conflict) tokens.danger
      else if (redundant) (dark ? haxeon.ui.Color.rgba(0.98, 0.76, 0.24, 1.0) : haxeon.ui.Color.rgba(0.52, 0.27, 0.01, 1.0))
      else if (constrained) (dark ? haxeon.ui.Color.rgba(0.36, 0.88, 0.56, 1.0) : haxeon.ui.Color.rgba(0.04, 0.38, 0.18, 1.0))
      else if (under) tokens.accent
      else tokens.textSecondary;
    final statusBadge:View = if (statusBg == null) {
      Text(statusText(editor), null, statusColor);
    } else {
      final statusPillStyle = LayoutStyle {
        padding = Insets(8.0, 2.0, 8.0, 2.0),
        background = statusBg,
        radius = haxeon.ui.CornerRadii.all(999.0)
      };
      Row([Keyed("text", Text(statusText(editor), null, statusColor))], statusPillStyle);
    };
    final items = [
      Keyed("label", Text(label, null, tokens.textPrimary)),
      Keyed("divider",
        SizedBox(Divider(true, 1.0, tokens.borderStrong), LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0))),
      Keyed("status", statusBadge),
      Keyed("apply", apply),
      Keyed("cancel", cancel)
    ];
    // A refused command answers here too: the Sketch panel may be scrolled, or behind another.
    final refusal = controller.refused ? controller.message : "";
    final problem = refusal == "" ? part?.sketchMessage ?? "" : refusal;
    if (problem != "")
      items.push(Keyed("problem", Text(problem, null, tokens.danger)));
    // Last, so that a hint changing with the pointer does not move the buttons; in its own scope, so that only it is rebuilt.
    items.push(Keyed("hint", ReadScope("sketch-hint", _ -> hint(host, scene))));
    return Row(items, style);
  }

  /** What the active tool asks for next ("click the opposite corner"). */
  static function hint(host:WorkbenchHost, scene:CadPartSceneSurface):View {
    final controller = scene.sketchControllerRef();
    final _ = scene.sketchRevision() + controller.previewRevision;
    return Text(controller.preview()?.hint ?? "", null, host.themeTokens().textSecondary);
  }

  static function inConflict(editor:SketchEditor):Bool {
    final status = editor.diagnostic()?.status;
    return status == "conflicting" || status == "nonconvergent";
  }

  static function isRedundant(editor:SketchEditor):Bool {
    return editor.diagnostic()?.status == "redundant";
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
  static function toolButton(host:WorkbenchHost, name:String, label:String, compact:Bool = false):View {
    final command = "sketch.tool." + name;
    final button = compact
      ? CommandButton(command, host.commands, style: LayoutStyle {padding = Insets(6.0, 3.0, 6.0, 3.0)},
        displayLabel: label, classes: [EditorStyles.ToolbarButton])
      : CommandButton(command, host.commands, displayLabel: label);
    return Tooltip(button,
      Text(label + host.shortcutHint(command)), placement: TooltipPlacement.Below);
  }

  /** The sketch dock panel's rows, in sections that can be folded away (folded state is the host's, per section name). */
  static function rows(host:WorkbenchHost, scene:CadPartSceneSurface, tools:Array<Array<String>>,
      folded:Map<String, Bool>, foldedRevision:Int, onToggleFold:(String) -> Void):Array<Keyed> {
    final controller = scene.sketchControllerRef();
    final editor = controller.editor();
    final result:Array<Keyed> = [];
    if (editor == null) return result;
    // Read reactive revisions so DockPanelContent.observing rebuilds when sketch state or folded sections change.
    final _ = scene.sketchRevision() + scene.selectionRevisionValue() + foldedRevision;
    final rowStyle = () -> {
      final style = EditorStyles.actionRowStyle();
      style.childGap = 4.0;
      style.rowGap = 4.0;
      return style;
    };
    final button = (key:String, command:String, text:String) -> Keyed(key,
      CommandButton(command, host.commands, displayLabel: text));
    final related = materia.cad.sketch.edit.SketchPatternActions.related(editor);
    for (pattern in editor.peek().patterns()) {
      final id = pattern.id;
      final link = pattern.first(editor.peek());
      final circular = link.kind == "rotated";
      final title = circular ? "Circular" : "Linear";
      final suffix = related.contains(pattern) ? " · selected" : "";
      result.push(sectionHeader(host, folded, onToggleFold, "pattern-" + id, '$title pattern · $id$suffix'));
      function action(label:String, command:String):Keyed {
        return Keyed(command + "-" + id, Button(label, null, () -> {
          scene.sketchCommand(command, id);
          host.invalidateView();
        }, true, accessibilityLabel: label + " · " + id));
      }
      result.push(Keyed("pattern-actions-" + id, Row([
        action("Select all", "pattern-select"), action("Dissolve", "pattern-dissolve"),
        action("Delete pattern", "pattern-delete")
      ], rowStyle())));
      final issues = materia.cad.sketch.edit.SketchPatternActions.blockers(editor.peek(), pattern);
      if (issues.length > 0) {
        result.push(Keyed("blocked-" + id, Text("References blocking removal")));
        for (index in 0...issues.length) {
          final issue = issues[index];
          result.push(Keyed('dependency-$id-$index', Button(issue.describe(), null, () -> {
            scene.sketchCommand("pattern-inspect", issue.id);
            host.invalidateView();
          }, true)));
        }
      }
      function field(label:String, value:String, command:String, key:String):Void {
        final fill = LayoutStyle {width = LayoutAxis.stretch()};
        // A sketch may have several patterns, so the name says which one a field is of.
        final input = TextField(value, text -> scene.previewPattern(id, command, key, text), fill, label + " · " + id,
          onSubmit: (text:String) -> {
            scene.sketchCommand(command, key + "=" + text);
            host.invalidateView();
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
          host.invalidateView();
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
      for (tool in tools) {
        if (tool[2] == group && controller.supportsTool(tool[0])) {
          buttons.push(Keyed("sketch-tool-"
            + tool[0], toolButton(host, tool[0], tool[1])));
        }
      }
      if (buttons.length == 0) continue;
      result.push(sectionHeader(host, folded, onToggleFold, group, title ?? group));
      pack(result, "sketch-" + group, buttons, rowStyle);
    }
    if (controller.toolName() == "move") {
      result.push(Keyed("move-hint",
        Text("Shift-drag to move fixed anchors")));
    }
    if (controller.removal() != null)
      result.push(button("confirm-contour", "sketch.enter", "Confirm removal"));
    result.push(sectionHeader(host, folded, onToggleFold, "constraints", "CONSTRAINTS"));
    final constraintButtons:Array<Keyed> =
      [for (kind in SketchConstrainer.kinds()) if (controller.supportsCommand("constrain", kind))
      button("sketch-constrain-" + kind, "sketch.constrain." + kind,
      kind == "" ? "" : {final next = kind.indexAfter(kind.startIndex());
    kind.slice(kind.startIndex(), next).toUpperCase() + kind.slice(next);
    })];
    pack(result, "sketch-constraints", constraintButtons, rowStyle);
    result.push(sectionHeader(host, folded, onToggleFold, "solver", "SOLVER"));
    final diagnostic = editor.diagnostic();
    final tokens = host.themeTokens();
    final dark = tokens.surface.red < 0.5;
    final solverStatusColor = if (inConflict(editor)) tokens.danger
      else if (isRedundant(editor)) (dark ? haxeon.ui.Color.rgba(0.98, 0.76, 0.24, 1.0) : haxeon.ui.Color.rgba(0.52, 0.27, 0.01, 1.0))
      else null;
    result.push(Keyed("sketch-status", Text(statusText(editor), null, solverStatusColor)));
    final part = scene.activePart();
    var message = controller.message;
    if (message == "") message = part?.sketchMessage ?? "";
    if (message != "") {
      result.push(Keyed("sketch-message", Text(message, null,
        controller.refused || part?.sketchMessage == message ? tokens.danger : null)));
    }
    final repairs:Array<Keyed> = [];
    if (controller.supportsCommand("fully-define"))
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
      final names = authoredNames(scene);
      result.push(sectionHeader(host, folded, onToggleFold, "list", "CONSTRAINT LIST (" + constraints.length + ")"));
      final picked = editor.selection.constraints();
      for (constraint in constraints) {
        if (picked.length == 1 && constraint.id == picked[0] && canType(scene, constraint)) {
          final id = constraint.id;
          final fieldStyle = LayoutStyle();
          fieldStyle.width = LayoutAxis.stretch();
          final field = TextField(formatValue(constraint), null, fieldStyle,
            kindLabel(constraint.kind) + " " + (names.get(id) ?? id), onSubmit: (text:String) -> {
              scene.sketchCommand("dimension", id + "=" + text);
              host.invalidateView();
            });
          result.push(Keyed("sketch-dimension-field:" + id + ":" + constraint.value, field));
        }
      }
      for (constraint in constraints) {
        final id = constraint.id;
        final row = Button(describe(constraint, editor, names.get(id)), null, () -> {
          scene.sketchSelectConstraint(id);
          host.invalidateView();
        }, true, null, editor.selection.hasConstraint(id));
        result.push(Keyed("sketch-constraint-" + id, row));
      }
    }
    return result;
  }

  /** The names the part's source gives its sketch's constraints ("Reach"), by constraint id. A block without one is labelled by its id or kind. */
  static function authoredNames(scene:CadPartSceneSurface):Map<String, String> {
    final names = Map<String, String>();
    final part = scene.activePart();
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
  static function canType(scene:CadPartSceneSurface, constraint:SketchConstraint):Bool {
    if (constraint.reference || !SketchConstraint.isDimension(constraint.kind)) return false;
    final part = scene.activePart();
    if (part == null) return true;
    final node = part.current.sceneNode(constraint.id);
    // A constraint added in this draft is not in the source yet.
    if (node == null) return true;
    final field = materia.cad.parametric.HxonSketch.dimensionField(node.kind);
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
      && pose != null) " = " + materia.cad.sketch.edit.SketchAnnotations.valueText(constraint,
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

  /** A flat heading, set as the other panels' are, that folds the rows under it away; what is folded is kept on the host by section name. */
  static function sectionHeader(host:WorkbenchHost, folded:Map<String, Bool>, onToggleFold:(String) -> Void,
      name:String, title:String):Keyed {
    final isFolded = folded.exists(name);
    final label = (isFolded ? "+ " : "- ") + title;
    final style = LayoutStyle();
    style.width = LayoutAxis.stretch();
    final header = Button(label, style, () -> {
      onToggleFold(name);
      host.invalidateView();
    }, true, ButtonVariant.Navigation, classes: [EditorStyles.ToolbarButton],
      labelView: EditorStyles.sectionHeading(label, host.themeTokens()));
    return Keyed("sketch-section-" + name, header);
  }

  /** Drops the rows of folded sections: a section runs from its header to the next one. */
  static function foldedAway(folded:Map<String, Bool>, all:Array<Keyed>):Array<Keyed> {
    final result:Array<Keyed> = [];
    var hiding = false;
    for (row in all) {
      final key = row.key.rawValue;
      if (key.startsWith("sketch-section-")) {
        hiding = folded.exists(key.removePrefix("sketch-section-"));
        result.push(row);
      } else if (!hiding) {
        result.push(row);
      }
    }
    return result;
  }

  /** The Sketch dock panel: a scrolling column of foldable sections. */
  public static function build(host:WorkbenchHost, scene:CadPartSceneSurface, tools:Array<Array<String>>,
      folded:Map<String, Bool>, foldedRevision:Int, onToggleFold:(String) -> Void, context:BuildContext):View {
    final _ = context;
    final content = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 6.0,
      rowGap = 6.0
    };
    final scroll = EditorStyles.fillStyle();
    scroll.background = host.themeTokens().surface;
    final items = scene.hasActiveSketchEdit() ? foldedAway(folded,
      SketchPanel.rows(host, scene, tools, folded, foldedRevision, onToggleFold)) : [
        Keyed("sketch-idle", Text("Not sketching. Create a sketch to see its tools here."))
      ];
    return ScrollView(Column(items, content), scroll);
  }

  /** The tools most used while drawing, as a grouped floating toolbar strip along the top of the viewport. */
  public static function strip(host:WorkbenchHost, scene:CadPartSceneSurface,
      tools:Array<Array<String>>):Null<View> {
    if (!scene.hasActiveSketchEdit()) return null;
    final controller = scene.sketchControllerRef();
    final tokens = host.themeTokens();
    final style = EditorStyles.actionRowStyle();
    style.wrapMode = LayoutWrapMode.Wrap;
    style.childAlignY = LayoutAlignmentY.Center;
    style.childGap = 2.0;
    style.rowGap = 4.0;
    style.width = LayoutAxis.fit(0.0, Math.max(200.0, host.viewportWidthPx() - 115.0));
    style.padding = Insets(6.0, 4.0, 6.0, 4.0);
    style.background = tokens.surfaceRaised;
    style.radius = haxeon.ui.CornerRadii.all(8.0);
    final compactStyle = LayoutStyle {padding = Insets(6.0, 3.0, 6.0, 3.0)};
    final buttons:Array<Keyed> = [];
    final divider = (key:String) -> Keyed("sketch-sep-" + key,
      SizedBox(Divider(true, 1.0, tokens.borderStrong), LayoutAxis.fixed(1.0), LayoutAxis.fixed(14.0)));
    var lastGroup = "";
    for (name in STRIP_TOOLS) {
      for (tool in tools) {
        if (tool[0] == name && controller.supportsTool(name)) {
          final group = if (name == "select") "select"
            else if (name == "dimension") "constrain"
            else tool[2];
          if (lastGroup != "" && group != lastGroup) buttons.push(divider(name));
          lastGroup = group;
          buttons.push(Keyed("sketch-strip-" + name, toolButton(host, name, tool[1], true)));
        }
      }
    }
    buttons.push(Keyed("sketch-strip-construction",
      Tooltip(CommandButton("sketch.construction", host.commands, style: compactStyle,
        displayLabel: "Construction", classes: [EditorStyles.ToolbarButton]),
      Text("Construction" + host.shortcutHint("sketch.construction")), placement: TooltipPlacement.Below)));
    buttons.push(Keyed("sketch-strip-slice",
      Tooltip(CommandButton("sketch.slice", host.commands, style: compactStyle,
        displayLabel: "Slice", classes: [EditorStyles.ToolbarButton]),
      Text("Slice model at sketch plane"), placement: TooltipPlacement.Below)));
    return Row(buttons, style);
  }
}
