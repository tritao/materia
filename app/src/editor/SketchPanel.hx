package app.editor;

import app.Main.ReferenceEditorApp;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchNumbers;
import cadkit.sketch.edit.SketchConstrainer;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** The Sketch dock panel, viewport corner controls and tool strip on keyless Haxeon UI. */
@:access(app.Main.ReferenceEditorApp) class SketchPanel {
  /** Buttons per row in a tool group. */
  static inline var PER_ROW:Int = 4;
  /** The constraint list shows this many rows, then says how many more there are. */
  static inline var LIST_LIMIT:Int = 30;

  /** The corner of the viewport while sketching: where the sketch stands, and how to finish it (apply) or leave it (cancel). */
  public static function corner(app:ReferenceEditorApp):Null<View> {
    var scene = app.scene;
    var editor = scene.sketchEditor();
    if (editor == null) return null;
    var diagnostic = editor.diagnostic();
    var tool = scene.sketchToolName();
    var label = "Sketch · " + (tool == null ? "" : tool)
      + (diagnostic == null ? "" : " · " + diagnostic.status + " (" + diagnostic.degreesOfFreedom + ")");
    if (scene.part?.editingSketch == true) label = "Sketch · " + tool;
    if (tool == "project-face") label = scene.sketchMessage() == "" ? "Pick a solid face" : scene.sketchMessage();
    if (tool == "project-edge") label = scene.sketchMessage() == "" ? "Pick a solid edge" : scene.sketchMessage();
    var apply = new CommandButton("scene.apply-sketch", app.commands, variant: ButtonVariant.Primary,
      displayLabel: scene.part == null ? "Finish" : "Apply", leadingIcon: IconName.Save);
    var cancel = new CommandButton("scene.cancel-sketch", app.commands, displayLabel: "Cancel",
      leadingIcon: IconName.Close);
    var style = ReferenceEditorApp.actionRowStyle();
    style.childGap = 6.0;
    final items = [new Keyed("label", new Text(label)), new Keyed("apply", apply), new Keyed("cancel", cancel)];
    final problem = scene.part?.sketchMessage ?? "";
    if (problem != "")
      items.push(new Keyed("problem", new Text(problem, null, app.appearance.theme.tokens.danger)));
    return new Row(items, style);
  }

  /** The sketch dock panel's rows, in sections that can be folded away (folded state is the app's, per section name). */
  static function rows(app:ReferenceEditorApp):Array<Keyed> {
    var scene = app.scene;
    var editor = scene.sketchEditor();
    var result:Array<Keyed> = [];
    if (editor == null) return result;
    // Read reactive revisions so DockPanelContent.observing rebuilds when sketch state or folded sections change.
    var _ = scene.sketchRevision() + scene.selectionRevision + app.sketchPanelRevision;
    var rowStyle = () -> {
      var style = ReferenceEditorApp.actionRowStyle();
      style.childGap = 4.0;
      style.rowGap = 4.0;
      return style;
    };
    var button = (key:String, command:String, text:String) -> new Keyed(key,
      new CommandButton(command, app.commands, displayLabel: text));
    var related = cadkit.sketch.edit.SketchPatternActions.related(editor);
    for (pattern in editor.peek().patterns()) {
      var id = pattern.id;
      var link = pattern.first(editor.peek());
      var circular = link.kind == "rotated";
      var title = circular ? "Circular" : "Linear";
      var suffix = related.contains(pattern) ? " · selected" : "";
      result.push(sectionHeader(app, "pattern-" + id, '$title pattern · $id$suffix'));
      function action(label:String, command:String):Keyed {
        return new Keyed(command + "-" + id, new Button(label, null, () -> {
          scene.sketchCommand(command, id);
          app.invalidateView();
        }, true));
      }
      result.push(new Keyed("pattern-actions-" + id, new Row([
        action("Select all", "pattern-select"), action("Dissolve", "pattern-dissolve"),
        action("Delete pattern", "pattern-delete")
      ], rowStyle())));
      var issues = cadkit.sketch.edit.SketchPatternActions.blockers(editor.peek(), pattern);
      if (issues.length > 0) {
        result.push(new Keyed("blocked-" + id, new Text("References blocking removal")));
        for (index in 0...issues.length) {
          var issue = issues[index];
          result.push(new Keyed('dependency-$id-$index', new Button(issue.describe(), null, () -> {
            scene.sketchCommand("pattern-inspect", issue.id);
            app.invalidateView();
          }, true)));
        }
      }
      function field(label:String, value:String, command:String, key:String):Void {
        var input = new TextField(value, text -> scene.previewPattern(id, command, key, text), null, label,
          onSubmit: (text:String) -> {
            scene.sketchCommand(command, key + "=" + text);
            app.invalidateView();
          }, onDiagnostics: state -> {
          if (!state.focused) scene.previewPattern(id, command, key, null);
        });
        result.push(new Keyed("pattern-" + id + label, new Text(label)));
        result.push(new Keyed("pattern-" + id + label + value, input));
      }
      field("Total", "" + pattern.count, "pattern-count", id);
      if (circular) {
        field("Step (deg)", "" + SketchNumbers.toPlaces(link.value * 180 / Math.PI, 6), "pattern-angle", id);
        result.push(new Keyed("pattern-center-" + id, new Button("Use selected point as center", null, () -> {
          scene.sketchCommand("pattern-center", id);
          app.invalidateView();
        }, editor.selection.points().length == 1)));
      } else {
        var vector = editor.peek().viewEntities().find(e -> e.id == link.third);
        if (vector != null) for (c in editor.peek().viewConstraints())
          if (!c.reference && c.first == vector.first && c.second == vector.second
          && (c.kind == "horizontalDistance" || c.kind == "verticalDistance"))
          field((c.kind == "horizontalDistance" ? "X" : "Y") + " step (" + editor.peek().units + ")",
          formatValue(c), "dimension", c.id);
      }
    }
    var groups = ["create" => "DRAW", "modify" => "MODIFY", "constrain" => "DIMENSION"];
    for (group in ["create", "modify", "constrain"]) {
      var title = groups.get(group);

      var buttons:Array<Keyed> = [];
      for (tool in SketchCommands.tools())
        if (tool[2] == group && scene.sketchSupportsTool(tool[0])) buttons.push(button("sketch-tool-" + tool[0],
          "sketch.tool." + tool[0], tool[1]));
      if (buttons.length == 0) continue;
      result.push(sectionHeader(app, group, title == null ? group : title));
      pack(result, "sketch-" + group, buttons, rowStyle);
    }
    if (scene.sketchToolName() == "move") result.push(new Keyed("move-hint",
      new Text("Shift-drag to move fixed anchors")));
    if (scene.sketchRemoval() != null)
      result.push(button("confirm-contour", "sketch.enter", "Confirm removal"));
    result.push(sectionHeader(app, "constraints", "CONSTRAINTS"));
    var constraintButtons:Array<Keyed> = [
      for (kind in SketchConstrainer.kinds()) if (scene.sketchSupportsCommand("constrain", kind))
        button("sketch-constrain-" + kind, "sketch.constrain." + kind, kind.charAt(0).toUpperCase() + kind.substr(1))
    ];
    pack(result, "sketch-constraints", constraintButtons, rowStyle);
    result.push(sectionHeader(app, "solver", "SOLVER"));
    var diagnostic = editor.diagnostic();
    var status = diagnostic == null ? "not solved"
      : diagnostic.status + " · " + diagnostic.degreesOfFreedom + " degrees of freedom";
    result.push(new Keyed("sketch-status", new Text(status)));
    var message = scene.sketchMessage();
    if (message == "") message = scene.part?.sketchMessage ?? "";
    if (message != "") result.push(new Keyed("sketch-message", new Text(message)));
    var repairs:Array<Keyed> = [];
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
    if (scene.part == null) {
      repairs.push(button("sketch-delete", "sketch.delete", "Delete"));
      repairs.push(button("sketch-look-at", "sketch.look-at", "Look at"));
      repairs.push(button("sketch-slice", "sketch.slice", "Slice"));
    }
    pack(result, "sketch-repairs", repairs, rowStyle);
    // The constraint list: pick one to select it; a selected dimension has a field for its value.
    var constraints = editor.sketch().constraints();
    if (constraints.length > 0) {
      result.push(sectionHeader(app, "list", "CONSTRAINT LIST (" + constraints.length + ")"));
      var shown = 0;
      for (constraint in constraints) {
        if (constraint.id.startsWith("ext.")) continue;
        if (shown++ >= LIST_LIMIT) break;
        var id = constraint.id;
        var row = new Button(describe(constraint, editor), null, () -> {
          scene.sketchSelectConstraint(id);
          app.invalidateView();
        }, true, null, editor.selection.hasConstraint(id));
        result.push(new Keyed("sketch-constraint-" + id, row));
      }
      if (constraints.length > LIST_LIMIT)
        result.push(new Keyed("sketch-list-more", new Text("… " + (constraints.length - LIST_LIMIT) + " more")));
    }
    var picked = editor.selection.constraints();
    if (scene.part == null && picked.length == 1) {
      for (constraint in constraints)
        if (constraint.id == picked[0] && !constraint.reference && SketchConstraint.isDimension(constraint.kind)) {
          var id = constraint.id;
          var field = new TextField(formatValue(constraint), null, null, constraint.kind + " " + id,
            onSubmit: (text:String) -> {
              scene.sketchCommand("dimension", id + "=" + text);
              app.invalidateView();
            });
          result.push(new Keyed("sketch-dimension-field:" + id + ":" + constraint.value, field));
        }
    }
    return result;
  }

  static function describe(constraint:SketchConstraint, editor:cadkit.sketch.edit.SketchEditor):String {
    final pose = editor.solution();
    var value = constraint.reference
      && pose != null ? " = " + cadkit.sketch.edit.SketchAnnotations.valueText(constraint, pose)
      : SketchConstraint.isDimension(constraint.kind) ? " = " + formatValue(constraint) : "";
    return constraint.kind + " · " + constraint.id + value + (constraint.reference ? " (ref)" : "")
      + (constraint.inactive ? " (off)" : "");
  }

  static function formatValue(constraint:SketchConstraint):String
    return ("" + (SketchNumbers.toPlaces(constraint.kind == "angle" ? constraint.value * 180 / Math.PI
      : constraint.value, 4))) + (constraint.kind == "angle" ? " deg" : "");

  /** Lays buttons out in rows of `PER_ROW`. */
  static function pack(result:Array<Keyed>, prefix:String, buttons:Array<Keyed>, rowStyle:Void->LayoutStyle):Void {
    var index = 0;
    while (index < buttons.length) {
      var slice = buttons.slice(index, index + PER_ROW);
      result.push(new Keyed(prefix + "-row-" + (index / PER_ROW).toInt(), new Row(slice, rowStyle())));
      index += PER_ROW;
    }
  }

  /** A heading that folds the rows under it away; what is folded is kept on the app by section name. */
  static function sectionHeader(app:ReferenceEditorApp, name:String, title:String):Keyed {
    var folded = app.sketchFolded.exists(name);
    var header = new Button((folded ? "+ " : "- ") + title, null, () -> {
      if (app.sketchFolded.exists(name)) app.sketchFolded.remove(name);
      else app.sketchFolded.set(name, true);
      app.sketchPanelRevision++;
      app.invalidateView();
    }, true, ButtonVariant.Navigation);
    return new Keyed("sketch-section-" + name, header);
  }

  /** Drops the rows of folded sections: a section runs from its header to the next one. */
  static function foldedAway(app:ReferenceEditorApp, all:Array<Keyed>):Array<Keyed> {
    var result:Array<Keyed> = [];
    var hiding = false;
    for (row in all) {
      var key = row.key.rawValue;
      if (key.startsWith("sketch-section-")) {
        hiding = app.sketchFolded.exists(key.substr("sketch-section-".length));
        result.push(row);
      } else if (!hiding) {
        result.push(row);
      }
    }
    return result;
  }

  /** The Sketch dock panel: a scrolling column of foldable sections. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var _ = context;
    var content = new LayoutStyle();
    content.width = LayoutAxis.stretch();
    content.height = LayoutAxis.fit();
    content.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    content.childGap = 6.0;
    content.rowGap = 6.0;
    var scroll = ReferenceEditorApp.fillStyle();
    scroll.background = app.appearance.theme.tokens.surface;
    var items = app.scene.hasActiveSketchEdit() ? foldedAway(app, SketchPanel.rows(app)) : [
      new Keyed("sketch-idle", new Text("Not sketching. Create a sketch to see its tools here."))
    ];
    return new ScrollView(new Column(items, content), scroll);
  }

  /** The tools most used while drawing, as a strip along the top of the viewport. */
  public static function strip(app:ReferenceEditorApp):Null<View> {
    if (!app.scene.hasActiveSketchEdit()) return null;
    var style = ReferenceEditorApp.actionRowStyle();
    style.wrapMode = LayoutWrapMode.Wrap;
    style.childGap = 4.0;
    style.rowGap = 4.0;
    style.width = LayoutAxis.stretch();
    var buttons:Array<Keyed> = [];
    for (tool in SketchCommands.tools()) if (app.scene.sketchSupportsTool(tool[0]))
      buttons.push(new Keyed("sketch-strip-" + tool[0],
      new CommandButton("sketch.tool." + tool[0], app.commands, displayLabel: tool[1])));
    return new Row(buttons, style);
  }
}
