package materia.cad.ui;

import app.core.ui.EditorStyles;
import app.core.ui.StudioPanel;
import app.core.ui.StudioPanel.ToolTileOptions;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.TextRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.StatusBadge;
import haxeon.ui.widgets.controls.StatusBadge.StatusTone;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import haxeon.ui.component.ReadScope;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchNumbers;
import materia.cad.sketch.edit.SketchConstrainer;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import std.collections.ReadonlyArray;

/** The Sketch dock panel, viewport corner controls and tool strip on keyless Haxeon UI. */
class SketchPanel {
  static final TileIconSize = Length.px(14.0);
  static final StripIconSize = Length.px(13.0);
  static final UnitTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0)),
    TextStyleOverride.paragraph(TextWrap.None));

  /** The tools the strip over the viewport offers; the Sketch panel has them all. */
  static final STRIP_TOOLS:ReadonlyArray<String> = [
    "select", "line", "rectangle", "circle", "arc", "ellipse", "slot", "polygon",
    "fillet", "trim", "offset", "mirror", "linear-pattern", "circular-pattern",
    "project-edge", "dimension"
  ];

  /** Crisp stroke-consistent icon for each sketch tool. */
  static function toolIcon(name:String):IconName {
    return switch name {
      case "select": IconName.Select;
      case "line": IconName.Line;
      case "rectangle": IconName.Rectangle;
      case "circle": IconName.Circle;
      case "arc": IconName.Arc;
      case "ellipse": IconName.Ellipse;
      case "spline": IconName.Spline;
      case "conic": IconName.Conic;
      case "slot": IconName.Slot;
      case "polygon": IconName.Polygon;
      case "point": IconName.Point;
      case "guide": IconName.Guide;
      case "project-edge", "project-face": IconName.Project;
      case "move": IconName.Move;
      case "contour": IconName.RemoveContour;
      case "trim": IconName.Trim;
      case "extend": IconName.Extend;
      case "split": IconName.Split;
      case "fillet": IconName.Fillet;
      case "chamfer": IconName.Chamfer;
      case "mirror": IconName.Mirror;
      case "offset": IconName.Offset;
      case "linear-pattern": IconName.Pattern;
      case "circular-pattern": IconName.CircularPattern;
      case "blend": IconName.Blend;
      case "dimension": IconName.Dimension;
      default: IconName.Edit;
    };
  }

  /** Crisp stroke-consistent icon for each sketch constraint kind. */
  static function constraintIcon(kind:String):IconName {
    return switch kind {
      case "coincident": IconName.Coincident;
      case "horizontal": IconName.Horizontal;
      case "vertical": IconName.Vertical;
      case "auto": IconName.AutoConstrain;
      case "parallel": IconName.Parallel;
      case "perpendicular": IconName.Perpendicular;
      case "tangent": IconName.Tangent;
      case "equal": IconName.Equal;
      case "collinear": IconName.Collinear;
      case "concentric": IconName.Concentric;
      case "midpoint": IconName.Midpoint;
      case "symmetric": IconName.Symmetric;
      case "fix", "fixed": IconName.Fix;
      case "distance", "horizontalDistance", "verticalDistance", "radius", "diameter", "angle": IconName.Dimension;
      default: IconName.Check;
    };
  }

  /** Semantic status tone for the solver state. */
  static function solverTone(editor:SketchEditor):StatusTone {
    final empty = editor.peek().viewPoints().length == 0;
    return if (empty) StatusTone.Neutral
      else if (inConflict(editor)) StatusTone.Danger
      else if (isRedundant(editor)) StatusTone.Warning
      else if (editor.diagnostic()?.status == "fully-constrained") StatusTone.Success
      else if (editor.diagnostic()?.status == "under-constrained") StatusTone.Info
      else StatusTone.Neutral;
  }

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
      displayLabel: part == null ? "Finish" : "Apply", leadingIcon: IconName.Save, iconSize: StripIconSize);
    final cancel = CommandButton("scene.cancel-sketch", host.commands, displayLabel: "Cancel",
      leadingIcon: IconName.Close, iconSize: StripIconSize);
    final style = EditorStyles.actionRowStyle();
    style.width = LayoutAxis.fit(0.0, Math.max(200.0, host.viewportWidthPx() * 0.5));
    style.childGap = 10.0;
    style.childAlignY = LayoutAlignmentY.Center;
    style.padding = Insets(10.0, 4.0, 10.0, 4.0);
    final tokens = host.themeTokens();
    style.background = tokens.surfaceRaised;
    style.radius = CornerRadii.all(8.0);
    final items = [
      Keyed("label", Text(label, null, tokens.textPrimary)),
      Keyed("divider",
        SizedBox(Divider(true, 1.0, tokens.borderStrong), LayoutAxis.fixed(1.0), LayoutAxis.fixed(16.0))),
      Keyed("status", StatusBadge(statusText(editor), solverTone(editor))),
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

  /** A tool's button, with its icon, label, and shortcut key on hover. */
  static function toolButton(host:WorkbenchHost, name:String, label:String, compact:Bool = false):View {
    final command = "sketch.tool." + name;
    final icon = toolIcon(name);
    final button = if (compact) {
      CommandButton(command, host.commands, style: LayoutStyle {padding = Insets(6.0, 0.0, 6.0, 0.0), childGap = 4.0},
        displayLabel: label, leadingIcon: icon, classes: [EditorStyles.ToolTileCompact], iconSize: StripIconSize);
    } else {
      CommandButton(command, host.commands, style: StudioPanel.tileStyle(), displayLabel: label,
        leadingIcon: icon, classes: [EditorStyles.ToolTile], iconSize: TileIconSize, ellipsizeLabel: true);
    };
    return Tooltip(button, Text(label + host.shortcutHint(command)), placement: TooltipPlacement.Below,
      fillAnchor: !compact);
  }

  /** A command button styled as a uniform studio tool tile. */
  static function tileCommand(host:WorkbenchHost, command:String, text:String, icon:IconName,
      variant:ButtonVariant = ButtonVariant.Secondary, danger:Bool = false):View {
    final cls = if (variant == ButtonVariant.Primary) []
      else if (danger) [EditorStyles.ToolTileDanger]
      else [EditorStyles.ToolTile];
    final style = StudioPanel.tileStyle();
    if (variant == ButtonVariant.Primary) {
      style.height = LayoutAxis.fixed(28.0);
      style.padding = Insets(6.0, 0.0, 6.0, 0.0);
    }
    final btn = CommandButton(command, host.commands, style:, variant:, displayLabel: text,
      leadingIcon: icon, classes: cls, iconSize: TileIconSize, ellipsizeLabel: true);
    return Tooltip(btn, Text(text + host.shortcutHint(command)), placement: TooltipPlacement.Below,
      fillAnchor: true);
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
    final tokens = host.themeTokens();
    final diagnostic = editor.diagnostic();
    final part = scene.activePart();
    var message = controller.message;
    if (message == "") message = part?.sketchMessage ?? "";

    // Top studio solver status card with semantic StatusBadge and quick view toggles.
    final cardRows:Array<Keyed> = [
      Keyed("status-row", Row([
        Keyed("badge", StatusBadge(statusText(editor), solverTone(editor))),
        Keyed("units", Text(editor.peek().units, null, tokens.textSecondary, UnitTextStyle, TextRole.Caption))
      ], LayoutStyle {
        width = LayoutAxis.stretch(),
        childAlignY = LayoutAlignmentY.Center,
        childDistribution = LayoutDistribution.SpaceBetween,
        childGap = 6.0,
        rowGap = 3.0,
        wrapMode = LayoutWrapMode.Wrap
      }))
    ];
    if (message != "") {
      cardRows.push(Keyed("sketch-message", Text(message, null,
        controller.refused || part?.sketchMessage == message ? tokens.danger : tokens.textSecondary,
        TextStyleOverride.text(Length.px(11.5)))));
    }
    final cardInner = Column(cardRows, LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 5.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(5.0)
    });
    result.push(Keyed("sketch-status", Column([Keyed("inner", cardInner)], LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = Insets(1.0, 1.0, 1.0, 1.0),
      background = tokens.border,
      radius = CornerRadii.all(6.0)
    })));
    result.push(Keyed("sketch-view-grid", StudioPanel.toolGrid("sketch-view", [
      Keyed("sketch-look-at", tileCommand(host, "sketch.look-at", "Look at", IconName.Eye)),
      Keyed("sketch-slice", tileCommand(host, "sketch.slice", "Slice", IconName.Slice))
    ], 2)));

    // Active patterns (if any).
    final related = materia.cad.sketch.edit.SketchPatternActions.related(editor);
    for (pattern in editor.peek().patterns()) {
      final id = pattern.id;
      final link = pattern.first(editor.peek());
      final circular = link.kind == "rotated";
      final title = circular ? "Circular" : "Linear";
      final suffix = related.contains(pattern) ? " · selected" : "";
      result.push(sectionHeader(host, folded, onToggleFold, "pattern-" + id, '$title pattern · $id$suffix'));
      function action(label:String, icon:IconName, command:String, danger:Bool = false):Keyed {
        return Keyed(command + "-" + id, StudioPanel.toolTile(label, icon, () -> {
          scene.sketchCommand(command, id);
          host.invalidateView();
        }, ToolTileOptions(danger:, accessibilityLabel: label + " · " + id)));
      }
      result.push(Keyed("pattern-actions-" + id, StudioPanel.toolGrid("pattern-act-" + id, [
        action("Select all", IconName.Select, "pattern-select"),
        action("Dissolve", IconName.Split, "pattern-dissolve"),
        action("Delete pattern", IconName.Trash, "pattern-delete", true)
      ], 2)));
      final issues = materia.cad.sketch.edit.SketchPatternActions.blockers(editor.peek(), pattern);
      if (issues.length > 0) {
        result.push(Keyed("blocked-" + id,
          Text("References blocking removal", null, tokens.warning, TextStyleOverride.text(Length.px(11.5)))));
        for (index in 0...issues.length) {
          final issue = issues[index];
          result.push(Keyed('dependency-$id-$index',
            StudioPanel.entityListRow(IconName.AlertTriangle, issue.describe(), "", tokens, () -> {
              scene.sketchCommand("pattern-inspect", issue.id);
              host.invalidateView();
            }, {accessibilityLabel: issue.describe()})));
        }
      }
      function field(label:String, value:String, command:String, key:String):Void {
        final fill = LayoutStyle {width = LayoutAxis.stretch()};
        final input = TextField(value, text -> scene.previewPattern(id, command, key, text), fill, label + " · " + id,
          onSubmit: (text:String) -> {
            scene.sketchCommand(command, key + "=" + text);
            host.invalidateView();
          }, onDiagnostics: state -> {
          if (!state.focused) scene.previewPattern(id, command, key, null);
        });
        result.push(Keyed("pattern-" + id + label,
          Text(label, null, tokens.textSecondary, TextStyleOverride.text(Length.px(11.5)))));
        result.push(Keyed("pattern-" + id + label + value, input));
      }
      field("Total", "" + pattern.count, "pattern-count", id);
      if (circular) {
        field("Step (deg)", "" + SketchNumbers.toPlaces(link.value * 180 / Math.PI, 6), "pattern-angle", id);
        result.push(Keyed("pattern-center-" + id,
          StudioPanel.toolTile("Use selected point as center", IconName.Point, () -> {
            scene.sketchCommand("pattern-center", id);
            host.invalidateView();
          }, ToolTileOptions(enabled: editor.selection.points().length == 1,
            accessibilityLabel: "Use selected point as center · " + id))));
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

    // Tool sections: DRAW, MODIFY, DIMENSION.
    final groups = ["create" => "DRAW", "modify" => "MODIFY", "constrain" => "DIMENSION"];
    for (group in ["create", "modify", "constrain"]) {
      final title = groups.get(group);
      final buttons:Array<Keyed> = [];
      for (tool in tools) {
        if (tool[2] == group && controller.supportsTool(tool[0])) {
          buttons.push(Keyed("sketch-tool-" + tool[0], toolButton(host, tool[0], tool[1])));
        }
      }
      if (buttons.length == 0) continue;
      final cols = buttons.length == 1 ? 1 : 2;
      result.push(sectionHeader(host, folded, onToggleFold, group, title ?? group,
        buttons.length > 1 ? buttons.length : null));
      result.push(Keyed("sketch-" + group + "-grid", StudioPanel.toolGrid("sketch-" + group, buttons, cols)));
    }
    if (controller.toolName() == "move") {
      result.push(Keyed("move-hint",
        Text("Shift-drag to move fixed anchors", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(11.5)))));
    }
    if (controller.removal() != null) {
      result.push(Keyed("confirm-contour",
        tileCommand(host, "sketch.enter", "Confirm removal", IconName.Check, ButtonVariant.Primary)));
    }

    // Geometric constraints grid.
    final constraintButtons:Array<Keyed> = [
      for (kind in SketchConstrainer.kinds()) if (controller.supportsCommand("constrain", kind))
        Keyed("sketch-constrain-" + kind,
        tileCommand(host, "sketch.constrain." + kind, capitalize(kind), constraintIcon(kind)))
    ];
    result.push(sectionHeader(host, folded, onToggleFold, "constraints", "CONSTRAINTS", constraintButtons.length));
    result.push(Keyed("sketch-constraints-grid",
      StudioPanel.toolGrid("sketch-constraints", constraintButtons, 2)));

    // Solver actions & edit utilities.
    result.push(sectionHeader(host, folded, onToggleFold, "solver", "SOLVER"));
    final repairs:Array<Keyed> = [];
    if (controller.supportsCommand("fully-define")) {
      final under = diagnostic?.status == "under-constrained";
      repairs.push(Keyed("sketch-fully-define",
        tileCommand(host, "sketch.fully-define", "Fully define", IconName.AutoConstrain,
        under ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    if (diagnostic != null
      && (diagnostic.status == "conflicting" || diagnostic.status == "redundant"
      || diagnostic.status == "nonconvergent")) {
      repairs.push(Keyed("sketch-show-conflict",
        tileCommand(host, "sketch.select-culprits", "Show", IconName.Inspect)));
      repairs.push(Keyed("sketch-resolve",
        tileCommand(host, "sketch.resolve", "Resolve", IconName.Check)));
      if (diagnostic.status == "redundant") {
        repairs.push(Keyed("sketch-remove-redundant",
          tileCommand(host, "sketch.remove-redundant", "Remove redundant", IconName.Trash,
          ButtonVariant.Secondary, true)));
      }
    }
    if (repairs.length > 0) {
      result.push(Keyed("sketch-repairs-grid",
        StudioPanel.toolGrid("sketch-repairs", repairs, repairs.length == 1 ? 1 : 2)));
    }
    result.push(Keyed("sketch-edit-grid", StudioPanel.toolGrid("sketch-edit", [
      Keyed("sketch-undo", tileCommand(host, "sketch.undo", "Undo", IconName.Undo)),
      Keyed("sketch-redo", tileCommand(host, "sketch.redo", "Redo", IconName.Redo)),
      Keyed("sketch-copy", tileCommand(host, "sketch.copy", "Copy", IconName.Copy)),
      Keyed("sketch-paste", tileCommand(host, "sketch.paste", "Paste", IconName.Paste)),
      Keyed("sketch-construction", tileCommand(host, "sketch.construction", "Construction", IconName.Construction)),
      Keyed("sketch-delete", tileCommand(host, "sketch.delete", "Delete", IconName.Trash,
        ButtonVariant.Secondary, true))
    ], 2)));

    // Constraint list: full-width selectable EntityListRows with icons, right-aligned values, and inline delete.
    final constraints = [for (constraint in editor.peek().viewConstraints()) if (!constraint.id.startsWith("ext."))
      constraint];
    if (constraints.length > 0) {
      final names = authoredNames(scene);
      result.push(sectionHeader(host, folded, onToggleFold, "list", "CONSTRAINT LIST", constraints.length));
      final picked = editor.selection.constraints();
      for (constraint in constraints) {
        if (picked.length == 1 && constraint.id == picked[0] && canType(scene, constraint)) {
          final id = constraint.id;
          final fieldStyle = LayoutStyle {width = LayoutAxis.stretch()};
          final unitSuffix = constraint.kind == "angle" ? "deg" : editor.peek().units;
          final trailingUnit = Text(unitSuffix, null, tokens.textSecondary, UnitTextStyle, TextRole.Caption);
          final field = TextField(formatValue(constraint), null, fieldStyle,
            kindLabel(constraint.kind) + " " + (names.get(id) ?? id), onSubmit: (text:String) -> {
              scene.sketchCommand("dimension", id + "=" + text);
              host.invalidateView();
            }, trailing: trailingUnit);
          result.push(Keyed("sketch-dimension-field:" + id + ":" + constraint.value, field));
        }
      }
      final listRows:Array<Keyed> = [];
      for (constraint in constraints) {
        final id = constraint.id;
        final isSelected = editor.selection.hasConstraint(id);
        final accessible = describe(constraint, editor, names.get(id));
        final title = rowTitle(constraint, names.get(id));
        final detail = rowDetail(constraint, editor);
        final row = StudioPanel.entityListRow(constraintIcon(constraint.kind), title, detail, tokens, () -> {
          scene.sketchSelectConstraint(id);
          host.invalidateView();
        }, {selected: isSelected,
          muted: constraint.reference || constraint.inactive,
          accessibilityLabel: accessible,
          trailingDelete: isSelected ? () -> {
            scene.sketchCommand("delete", "");
            host.invalidateView();
          } : null,
            deleteLabel: "Delete " + id});
        listRows.push(Keyed("sketch-constraint-" + id, row));
      }
      result.push(Keyed("sketch-constraint-list-items", Column(listRows, LayoutStyle {
        width = LayoutAxis.stretch(),
        childGap = 2.0
      })));
    }
    return result;
  }

  static function capitalize(text:String):String {
    if (text == "") return "";
    final next = text.indexAfter(text.startIndex());
    return text.slice(text.startIndex(), next).toUpperCase() + text.slice(next);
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

  /** Human-readable left-aligned title for a constraint row. */
  static function rowTitle(constraint:SketchConstraint, name:Null<String>):String {
    final kind = capitalize(kindLabel(constraint.kind));
    return name == null ? kind : name + " · " + kindLabel(constraint.kind);
  }

  /** Right-aligned muted detail/value for a constraint row (e.g. "80 mm", "45 deg", or short ID). */
  static function rowDetail(constraint:SketchConstraint, editor:SketchEditor):String {
    final pose = editor.solution();
    final units = editor.peek().units;
    final flags = (constraint.reference ? " · ref" : "") + (constraint.inactive ? " · off" : "");
    if (constraint.reference && pose != null) {
      return materia.cad.sketch.edit.SketchAnnotations.valueText(constraint, pose) + flags;
    }
    if (SketchConstraint.isDimension(constraint.kind)) {
      final formatted = formatValue(constraint);
      final withUnit = constraint.kind == "angle" || units == "" ? formatted : formatted + " " + units;
      return withUnit + flags;
    }
    return constraint.id + flags;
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

  /** Tinted chevron collapsible section header matching PropertyInspector. */
  static function sectionHeader(host:WorkbenchHost, folded:Map<String, Bool>, onToggleFold:(String) -> Void,
      name:String, title:String, ?count:Int):Keyed {
    final expanded = !folded.exists(name);
    final header = StudioPanel.collapsibleSection(title, expanded, host.themeTokens(), () -> {
      onToggleFold(name);
      host.invalidateView();
    }, count);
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
      padding = Insets(8.0, 8.0, 12.0, 8.0),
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
    style.radius = CornerRadii.all(8.0);
    final compactStyle = LayoutStyle {padding = Insets(6.0, 0.0, 6.0, 0.0), childGap = 4.0};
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
    buttons.push(divider("utils"));
    buttons.push(Keyed("sketch-strip-construction",
      Tooltip(CommandButton("sketch.construction", host.commands, style: compactStyle,
      displayLabel: "Construction", leadingIcon: IconName.Construction,
      classes: [EditorStyles.ToolTileCompact], iconSize: StripIconSize),
      Text("Construction" + host.shortcutHint("sketch.construction")), placement: TooltipPlacement.Below)));
    buttons.push(Keyed("sketch-strip-slice",
      Tooltip(CommandButton("sketch.slice", host.commands, style: compactStyle,
      displayLabel: "Slice", leadingIcon: IconName.Slice,
      classes: [EditorStyles.ToolTileCompact], iconSize: StripIconSize),
      Text("Slice model at sketch plane"), placement: TooltipPlacement.Below)));
    return Row(buttons, style);
  }
}
