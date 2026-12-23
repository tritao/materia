package tests;

import app.Present;
import app.editor.DocumentPathLabel;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;

@:access(app.Main.ReferenceEditorApp) @:access(app.ProjectDocumentSession) class DocumentPathTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function find(root:RenderNode, label:String):RenderNode {
    var found = search(root, label);
    if (found == null) throw "Missing " + label;
    return found;
  }
  /** What layout draws of a label: its text, or the shortened text when it did not fit. */
  static function shown(node:RenderNode):Null<String> {
    var placed = node.resolved;
    return placed == null || placed.shownText == null ? node.text : placed.shownText;
  }
  static function search(root:RenderNode, label:String):Null<RenderNode> {
    if (root.semantics != null && root.semantics.label == label) return root;
    for (child in root.children) {
      var found = search(child, label);
      if (found != null) return found;
    }
    return null;
  }
  static function toolbarLayout(fonts:haxeon.ui.FontCollection):Void {
    var editor = new app.Main.ReferenceEditorApp(fonts, null, null, null, null, null, null, null, true);
    try {
      var source = "/home/user/work/machines/hobber/no-guards-mechanical-preview.mtrg";
      editor.session.projectReference = source;
      check(DocumentPathLabel.documentPath(editor.session) == source, "generated scenes display their source path");
      var root = editor.ui.submit(editor.fileBar(editor.ui.buildContext, false), new LayoutFrame(1600, 36));
      var path = find(root, source);
      check(path.globalBounds().width > 600, "document path receives unused toolbar width");
      check(shown(path) == source, "wide toolbar shows the complete path inline");
      root = editor.ui.submit(editor.fileBar(editor.ui.buildContext, true), new LayoutFrame(500, 36));
      path = find(root, source);
      var text = shown(path);
      check(text != null && text != source && text.indexOf("…") > 0,
        "compact toolbar truncates by measured width");
      var more = find(root, "More editor actions").globalBounds();
      check(more.x + more.width <= 500.1, "long paths do not push toolbar actions outside the window");
      editor.session.path = "/home/user/saved/machine.materia";
      check(DocumentPathLabel.documentPath(editor.session) == editor.session.path,
        "saved document path takes precedence over source path");
      editor.startLoading = app.editor.ExampleCatalog.launchEntry(source);
      editor.startLoadingPhase = "Fingerprinting the project and checking cached build dependencies";
      var statusMessage = editor.statusSelectionLabel();
      check(statusMessage.length > 48, "loading fixture exceeds the former character limit");
      function status(width:Float):RenderNode {
        editor.viewportWidth = width;
        return editor.ui.submit(editor.statusBar(editor.ui.buildContext), new LayoutFrame(width, 28));
      }
      root = status(1600);
      check(shown(find(root, statusMessage)) == statusMessage, "wide status bar shows the full loading message");
      root = status(400);
      var statusText = shown(find(root, statusMessage));
      check(statusText != null && statusText != statusMessage && statusText.indexOf("…") >= 0,
        "narrow status bar ellipsizes by available width");
      var runtime = find(root, editor.statusRuntimeLabel()).globalBounds();
      check(runtime.x + runtime.width <= 400.1, "long loading messages leave runtime status inside the window");
      root = status(1600);
      check(shown(find(root, statusMessage)) == statusMessage,
        "widening the status bar restores the full message");
      editor.startLoading = null;
      editor.dispose();
    } catch (error:Exception) {
      editor.dispose();
      throw error;
    }
  }
  public static function main():Int {
    var fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    var ui = new UiContext(null, fonts);
    var value = "/home/user/work/machines/hobber/no-guards-mechanical-preview.mtrg";
    var label = new DocumentPathLabel(value);
    function submit(width:Float):RenderNode {
      label = new DocumentPathLabel(value);
      return ui.submit(label, new LayoutFrame(width, 200));
    }
    try {
      var root = submit(1100);
      var node = find(root, value);
      check(shown(node) == value, "full path uses available width without a character limit");
      check(node.resolved == null || Present.of(node.resolved).shownText == null, "a fitting path offers no tooltip");
      root = submit(230);
      node = find(root, value);
      var text = shown(node);
      check(text != null && text.startsWith("/home"), "narrow paths keep their start");
      check(text != null && text.indexOf("…") > 0, "narrow paths are shortened in the middle");
      check(text != null && text.endsWith("preview.mtrg"), "shortening keeps the file name");
      check(node.resolved != null && Present.of(node.resolved).shownText != null,
        "a shortened path offers its whole path in a tooltip");
      root = submit(1100);
      node = find(root, value);
      check(shown(node) == value && (node.resolved == null || Present.of(node.resolved).shownText == null),
        "widening restores the complete inline path");
      var session = new app.ProjectDocumentSession(null, false);
      check(DocumentPathLabel.documentPath(session) == "Untitled", "new documents retain their untitled label");
      session.dispose();
      toolbarLayout(fonts);
      ui.dispose();
      fonts.dispose();
    } catch (error:Exception) {
      ui.dispose();
      fonts.dispose();
      throw error;
    }
    println('Document path: $checks checks passed');
    return 0;
  }
}
