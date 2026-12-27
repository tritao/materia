package tests;

import app.Main.ReferenceEditorApp;
import haxeon.platform.event.EventPump;
import haxeon.ui.LayoutFrame;
import haxeon.ui.host.UiHostContext;

/**
 * Orbiting repaints the 3D view and leaves the rest of the window as it is. A window built again for every camera move
 * looks the same, only slower, so this asks the frame. It takes the real editor: what its root is decides the answer.
 */
@:access(app.ReferenceEditorApp) @:access(app.ui.EditorPerspectiveViewport)
class OrbitFrameTests {
  static inline final STEPS:Int = 12;

  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function run():Void TestEventRuntime.withEvents(orbit);

  static function orbit(events:EventPump):Void {
    final directory = "build/orbit-frame-tests";
    std.fs.Files.createDirectory(directory).unwrap();
    final fonts = TestPaths.hostFonts();
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json", null,
      {hostContext: UiHostContext.detached(fonts, events)});
    defer editor.dispose();
    editor.workspace.close("start");
    final frame = LayoutFrame(1320, 900);
    final viewport = editor.perspectiveViewport;
    if (viewport == null) throw "the editor has a 3D view";
    for (_ in 0...3) editor.submit(frame);
    // Pressing the button may change what the window shows; moving with it held may not.
    viewport.benchmarkOrbitStep(editor.ui);
    editor.submit(frame);
    check(viewport.orbiting(), "the drag orbits the view");
    for (step in 0...STEPS) {
      final yaw = viewport.camera.yaw;
      final painted = viewport.submittedPaintKey;
      viewport.benchmarkOrbitStep(editor.ui);
      editor.submit(frame);
      check(viewport.camera.yaw != yaw && viewport.submittedPaintKey != painted,
        'step $step repaints the moved view');
      final metrics = editor.ui.frameMetrics;
      check(metrics != null && metrics.reusedSubmission, 'step $step does not build the window again');
    }
    println("Orbit frame tests passed");
  }
}
