package tests;

import app.Main.ReferenceEditorApp;
import haxeon.platform.event.EventPump;
import haxeon.ui.LayoutFrame;
import haxeon.ui.host.UiHostContext;

/**
 * Orbiting repaints the 3D view and leaves the rest of the window as it is. A window built again for every camera move
 * looks the same, only slower, so this asks the frame. It takes the real editor: what its root is decides the answer.
 */
@:access(app.ReferenceEditorApp) @:access(app.EditorPerspectiveViewport)
class OrbitFrameTests {
  static inline var STEPS:Int = 12;

  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function run():Void TestEventRuntime.withEvents(orbit);

  static function orbit(events:EventPump):Void {
    var directory = "build/orbit-frame-tests";
    std.fs.Files.createDirectory(directory).unwrap();
    var fonts = TestPaths.hostFonts();
    var editor = new ReferenceEditorApp(fonts, directory + "/workspace.json", null, null,
      UiHostContext.detached(fonts, events));
    try {
      editor.workspace.close("start");
      var frame = new LayoutFrame(1320, 900), viewport = editor.perspectiveViewport;
      if (viewport == null) throw "the editor has a 3D view";
      for (_ in 0...3) editor.submit(frame);
      // Pressing the button may change what the window shows; moving with it held may not.
      viewport.benchmarkOrbitStep(editor.ui);
      editor.submit(frame);
      check(viewport.orbiting(), "the drag orbits the view");
      for (step in 0...STEPS) {
        var yaw = viewport.camera.yaw, painted = viewport.submittedPaintKey;
        viewport.benchmarkOrbitStep(editor.ui);
        editor.submit(frame);
        check(viewport.camera.yaw != yaw && viewport.submittedPaintKey != painted,
          'step $step repaints the moved view');
        var metrics = editor.ui.frameMetrics;
        check(metrics != null && metrics.reusedSubmission, 'step $step does not build the window again');
      }
    } catch (error:Exception) {
      editor.dispose();
      throw error;
    }
    editor.dispose();
    println("Orbit frame tests passed");
  }
}
