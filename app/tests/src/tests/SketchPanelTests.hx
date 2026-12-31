package tests;

import app.EditorApp;
import app.Present;
import app.core.testing.UiQuery;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.Command;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.ui.SceneCadAdapter;
import materia.cad.ui.SketchWorkbench.SketchPanelState;

/** The Sketch dock panel and the sketch command scope, in a laid-out keyless Haxeon UI editor. */
@:access(app.EditorApp) class SketchPanelTests {
  static final DIRECTORY = "build/sketch-panel-test";

  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  public static function main():Int {
    try {
      run();
      println("Sketch panel tests passed");
      return 0;
    } catch (error:Exception) {
      println('Sketch panel tests failed: $error');
      return 1;
    }
  }

  static function click(editor:EditorApp, x:Float, y:Float):Void {
    SceneCadAdapter.of(editor.scene).sketchPointer(0, x, y, 0.05);
    SceneCadAdapter.of(editor.scene).sketchPointer(2, x, y, 0.05);
  }

  static function run():Void {
    if (!std.fs.Files.metadata("build").isOk()) std.fs.Files.createDirectory("build").unwrap();
    if (!std.fs.Files.metadata(DIRECTORY).isOk()) std.fs.Files.createDirectory(DIRECTORY).unwrap();
    final fontPath = TestPaths.font();
    check(std.fs.Files.metadata(fontPath).isOk(), "a test font is available");
    final fonts = FontCollection.create();
    fonts.add(fontPath);
    final editor = EditorApp(fonts, DIRECTORY + "/workspace.json");
    final frame = LayoutFrame(1320.0, 900.0);
    var tree = editor.submit(frame);
    check(UiQuery.find(tree, "Fully define", AccessibilityRole.Button) == null, "no sketch panel outside sketch edit");
    check(!editor.commands.activeScopes().contains("sketch"), "the sketch scope is off");

    check(SceneCadAdapter.of(editor.scene).createCadPart() && SceneCadAdapter.of(editor.scene).createSketch(),
      "start a sketch");
    tree = editor.submit(frame);
    check(editor.commands.activeScopes().contains("sketch"), "the sketch scope is on while sketching");
    check(editor.workspace.isOpen("sketch") && editor.workspace.activePanelId == "sketch",
      "the Sketch panel opens beside the inspector and is shown");
    for (label in [
      "Line",
      "Ellipse",
      "Spline",
      "Conic",
      "Trim",
      "Blend",
      "Horizontal",
      "Fully define",
      "Undo",
      "Look at",
      "Slice"
    ]) {
      check(UiQuery.find(tree, label, AccessibilityRole.Button) != null, "the panel has " + label);
    }

    // A folded section hides its rows, and unfolds again.
    final drawHeader = UiQuery.first(tree, node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.Button
      && Present.of(node.semantics.label).startsWith("DRAW"));
    check(drawHeader != null, "the draw section is open and has a header");
    final scrollArea = UiQuery.ancestor(Present.of(drawHeader), AccessibilityRole.ScrollArea);
    check(scrollArea != null, "the sketch panel lives inside a scroll area");
    final sketchState = SketchPanelState.of(editor);
    sketchState.toggle("create");
    editor.invalidateView();
    tree = editor.submit(frame);
    final foldedDraw = UiQuery.first(tree, node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.Button
      && Present.of(node.semantics.label).startsWith("DRAW"));
    var panelScroll = UiQuery.ancestor(Present.of(foldedDraw), AccessibilityRole.ScrollArea);
    check(panelScroll != null && UiQuery.find(panelScroll, "Line", AccessibilityRole.Button) == null
      && UiQuery.find(panelScroll, "Trim", AccessibilityRole.Button) != null,
      "folding the draw section hides only its tools");
    sketchState.toggle("create");
    editor.invalidateView();
    tree = editor.submit(frame);
    final unfoldedDraw = UiQuery.first(tree, node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.Button
      && Present.of(node.semantics.label).startsWith("DRAW"));
    panelScroll = UiQuery.ancestor(Present.of(unfoldedDraw), AccessibilityRole.ScrollArea);
    check(panelScroll != null && UiQuery.find(panelScroll, "Line", AccessibilityRole.Button) != null,
      "and unfolding brings them back");

    // Keys of the sketch scope pick tools with no focus in the viewport.
    check(editor.commands.dispatch(UiKey.L,
      UiModifier.empty()) && SceneCadAdapter.of(editor.scene).sketchToolName() == "line",
      "L picks the line tool through the command scope");
    check(editor.commands.dispatch(UiKey.N,
      UiModifier.empty()) && SceneCadAdapter.of(editor.scene).sketchToolName() == "ellipse",
      "N picks the ellipse tool");
    check(editor.commands.execute("sketch.tool.circle")
      && SceneCadAdapter.of(editor.scene).sketchToolName() == "circle",
      "the panel's command works the same way");
    final circleCommand:Command = Present.of(editor.commands.get("sketch.tool.circle"));
    check(circleCommand.isChecked(CommandContext()), "the active tool shows as checked");
    // Draw a rectangle, and make it fully defined from the panel.
    check(editor.commands.dispatch(UiKey.R,
      UiModifier.empty()) && SceneCadAdapter.of(editor.scene).sketchToolName() == "rectangle",
      "R picks the rectangle tool");
    click(editor, 0, 0);
    click(editor, 6, 4);
    check(Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).entities().length >= 4,
      "a rectangle was drawn");

    // Escape steps back inside the sketch and never leaves it; Ctrl+Z is the draft's own.
    check(editor.commands.dispatch(UiKey.Escape,
      UiModifier.empty()) && SceneCadAdapter.of(editor.scene).hasActiveSketchEdit(),
      "Escape does not leave the sketch");
    final before = Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).entities().length;
    check(editor.commands.dispatch(UiKey.Z,
      UiModifier.Control) && SceneCadAdapter.of(editor.scene).hasActiveSketchEdit()
      && Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).entities().length < before,
      "Ctrl+Z undoes inside the draft");
    check(editor.commands.dispatch(UiKey.Z, UiModifier.Control | UiModifier.Shift)
      && Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).entities().length == before,
      "Ctrl+Shift+Z redoes");
    check(editor.commands.execute("sketch.fully-define"), "Fully define from the panel");
    final sketcher:SketchEditor = Present.of(SceneCadAdapter.of(editor.scene).sketchEditor());
    final diagnostic = sketcher.diagnostic();
    check(diagnostic != null && diagnostic.status == "fully-constrained",
      "the sketch is fully constrained: " + (diagnostic?.status ?? "none"));
    tree = editor.submit(frame);
    final listed = Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).constraints();
    check(listed.length > 0 && UiQuery.first(tree, node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.Button
      && Present.of(node.semantics.label).contains(listed[0].id)) != null,
      "the constraint list shows the constraints");
    var dimension:Null<String> = null;
    for (constraint in listed) {
      if (constraint.kind == "distance" || constraint.kind == "horizontalDistance"
        || constraint.kind == "verticalDistance") {
        dimension = constraint.id;
      }
    }
    check(dimension != null, "Fully define dimensioned the rectangle");
    // Picking a dimension in the list shows its field; submitting a value changes the sketch.
    SceneCadAdapter.of(editor.scene).sketchSelectConstraint(Present.of(dimension));
    tree = editor.submit(frame);
    check(UiQuery.first(tree, node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.TextField
      && Present.of(node.semantics.label).contains(Present.of(dimension))) != null,
      "selecting a dimension shows its value field");
    check(SceneCadAdapter.of(editor.scene).sketchCommand("dimension",
      dimension + "=7.5") && SceneCadAdapter.of(editor.scene).sketchMessage() == "",
      "set a dimension from text: " + SceneCadAdapter.of(editor.scene).sketchMessage());
    var changed = false;
    for (constraint in Present.of(SceneCadAdapter.of(editor.scene).sketchDraftSnapshot()).constraints()) {
      if (constraint.id == dimension && Math.abs(constraint.value - 7.5) < 1e-9) changed = true;
    }
    check(changed, "the dimension took the typed value");
    check(!SceneCadAdapter.of(editor.scene).sketchCommand("dimension",
      dimension + "=-3") && SceneCadAdapter.of(editor.scene).sketchMessage() != "",
      "a bad value is refused with a message");

    // Slice and orthographic commands toggle cleanly while sketching.
    check(editor.commands.execute("sketch.slice"), "Slice command executes while sketching");
    check(editor.commands.execute("sketch.slice"), "Slice command toggles back off");

    // Leaving sketch edit pops the scope and closes the transient Sketch panel.
    SceneCadAdapter.of(editor.scene).cancelSelectedSketchEdit();
    tree = editor.submit(frame);
    check(!editor.commands.activeScopes().contains("sketch"), "the sketch scope pops on cancel");
    check(!editor.workspace.isOpen("sketch"), "the Sketch panel closes when sketching ends");
    editor.dispose();
  }
}
