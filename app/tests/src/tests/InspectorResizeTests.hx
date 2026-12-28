package tests;

import app.Main.ReferenceEditorApp;
import app.core.ui.ReadScope;
import app.editor.InspectorPanel;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.TextLayout;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

@:access(app.Main.ReferenceEditorApp)
class InspectorResizeTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;
  public static function main():Int return run(std.process.Environment.arguments());

  public static function run(cliArgs:Array<String>):Int {
    final runtime = Runtime.start();
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    check(cliArgs.length == 1, "Pass a hobber artifact path to exercise the Xbridge inspector");
    final path = cliArgs[0];
    final app = ReferenceEditorApp(fonts, "/tmp/materia-inspector-resize-" + std.process.Environment.id() + ".json",
      null, {projectPath: path});
    app.treeModel.selectKey("project:machine/Xbridge");
    check(app.scene.selectedId == "project:machine/Xbridge", "Xbridge can be selected");
    final ui = UiContext(null, fonts);
    ui.buildContext.environment.reducedMotion = true;
    final pane = ReadScope("inspector", context -> InspectorPanel.build(app, context));
    final frame = LayoutFrame(900, 900);
    final submit = () -> ui.submit(pane, frame);
    for (width in [900.0, 300.0, 200.0, 600.0, 240.0, 900.0]) {
      frame.width = width;
      var root = submit();
      final lines:Array<RenderNode> = [];
      root.walk(node -> {
        if (node.text != "" && node.text.contains(" · fixed · ")) lines.push(node);
      });
      check(lines.length >= 10, "fixture exercises a long joint list");
      var previousBottom = -1e20;
      for (line in lines) {
        final bounds = line.resolved;
        if (bounds == null || bounds.width <= 0) continue;
        final text = TextLayout.create(fonts, line.text, bounds.width,
          line.textStyle, line.paragraphStyle);
        final height = text.measure().height;
        text.dispose();
        check(bounds.y + 1 >= previousBottom, "joint text does not paint into the following row");
        previousBottom = bounds.y + height;
        check(bounds.height + 1 >= height,
          'width=$width wrapped row allocated ${bounds.height}px for ${height}px of text: ${line.text}');
      }
      final inspector = app.sceneInspector;
      if (inspector == null) throw "Missing property inspector";
      check(!inspector.scrollable, "the parent owns the inspector's single scroll area");
      final inspectorState = inspector.controller;
      if (inspectorState == null) throw "The property inspector has no state of the editor's";
      // The parent scrolls the inspector with the inspector's own scroll position.
      final controller = inspectorState.scroll;
      if (width <= 300) {
        check(controller.contentHeight > controller.viewportHeight, "wrapped metadata contributes to scroll extent");
        ui.scroll(width / 2, 100, 0, 400);
        submit();
        check(controller.offsetY > 0, "the joint list scrolls with the property controls");
        controller.jumpTo(0, controller.maxScrollY);
        root = submit();
        var controls = 0;
        root.walk(node -> {
          final resolved = node.resolved;
          if (node.focusable && resolved != null
            && (node.semantics == null || node.semantics.role != AccessibilityRole.ScrollArea)) {
            final bounds = resolved.clippedViewportBounds();
            if (bounds.width > 0 && bounds.height > 0) controls++;
          }
        });
        check(controls > 0, "property controls remain reachable below the joint list");
        controller.jumpTo(0, 0);
        submit();
      }
      println('Inspector resize width=$width joint_rows=${lines.length} passed');
    }
    ui.dispose();
    app.dispose();
    fonts.dispose();
    runtime.dispose();
    return 0;
  }
}
