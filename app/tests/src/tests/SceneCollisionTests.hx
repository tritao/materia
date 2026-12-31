package tests;

import app.EditorApp;
import app.core.ui.SceneCollisionPair;
import app.scene.EditorScene;
import app.viewport.EditorPerspectiveViewport;
import haxeon.platform.event.EventPump;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.properties.PropertyValue;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.sim.runtime.SceneCollision;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationEditorExtension;

/** The editor's collision world over plain scene objects (COLLISION.md CL8a) and how it is shown (CL8b). */
@:access(app.scene.EditorScene) @:access(app.scene.ScenePresentation) @:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class SceneCollisionTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function box(id:String,
      x:Float):materia.project.scene.SceneObjectData return materia.project.scene.SceneObjectData {
        id,
        label = id,
        type = "rectangle",
        x,
        y = 0.0,
        z = 0.05,
        width = 0.1,
        height = 0.1,
        depth = 0.1,
        collisionEnabled = true,
        dynamicBody = false,
        mass = 1.0,
        red = 0.5,
        green = 0.5,
        blue = 0.5,
        visible = true
      };

  public static function main():Int {
    try {
      run();
      println("Scene collision tests passed");
      return 0;
    } catch (error:Exception) {
      println('Scene collision tests failed: $error');
      return 1;
    }
  }

  static function run():Void {
    world();
    shown();
    editor();
  }

  static function world():Void {
    // Two 100 mm cubes, the second 80 mm along X: they overlap by 20 mm.
    final scene = EditorScene([box("a", 0.0), box("b", 0.08)]);
    final collision = SceneCollision.native();
    var pairs = collision.query(EditorSceneSimulationHost.of(scene), null, 0.01);
    check(pairs.length == 1 && pairs[0].a == "a" && pairs[0].b == "b" && pairs[0].colliding(),
      'overlapping boxes collide (${pairs.length} pairs)');
    check(Math.abs(pairs[0].distance + 0.02) < 1e-6, 'the overlap is 20 mm deep (${pairs[0].distance})');
    check(collision.query(EditorSceneSimulationHost.of(scene), null, 0.01) == pairs,
      "an unchanged scene is not queried again");

    // 5 mm apart: near, not colliding; the world is only re-posed.
    scene.setPosition("b", 0, 0.105);
    pairs = collision.query(EditorSceneSimulationHost.of(scene), null, 0.01);
    check(pairs.length == 1 && !pairs[0].colliding() && Math.abs(pairs[0].distance - 0.005) < 1e-6,
      'boxes 5 mm apart are near (${pairs.length} pairs)');
    check(Math.abs(pairs[0].pointB[0] - pairs[0].pointA[0] - 0.005) < 1e-6, "the closest points span the gap");

    // Face to face, as a box laid on another: touching, shown as near, not colliding.
    scene.setPosition("b", 0, 0.1);
    pairs = collision.query(EditorSceneSimulationHost.of(scene), null, 0.01);
    check(pairs.length == 1 && !pairs[0].colliding() && Math.abs(pairs[0].distance) < 1e-6,
      'flush boxes touch without colliding (${pairs.length} pairs)');
    check(collision.query(EditorSceneSimulationHost.of(scene), null, 0.01, 0.0).length == 1,
      "a zero contact tolerance still finds the pair");

    // 50 mm apart: clear.
    scene.setPosition("b", 0, 0.15);
    check(collision.query(EditorSceneSimulationHost.of(scene), null, 0.01).length == 0, "boxes 50 mm apart are clear");
    check(collision.builds == 1, 'moving objects never rebuilds the world (${collision.builds} builds)');

    // Turning collision off on one object removes the pair and rebuilds once.
    scene.setPosition("b", 0, 0.08);
    check(collision.query(EditorSceneSimulationHost.of(scene), null, 0.01).length == 1,
      "moved back, the boxes collide again");
    for (item in scene.items()) {
      if (item.id == "b") item.collisionEnabled = false;
    }
    scene.setPosition("b", 0, 0.081);
    check(collision.query(EditorSceneSimulationHost.of(scene), null, 0.01).length == 0 && collision.builds == 2,
      "an object without collision is left out, by a rebuild");
    collision.dispose();
  }

  /** CL8b: red and amber tints in the render view, the summary line, and the viewport's repaint key. */
  static function shown():Void {
    TestEventRuntime.withEvents(events -> shownWithEvents(events));
  }

  static function shownWithEvents(events:EventPump):Void {
    final scene = EditorScene([box("a", 0.0), box("b", 0.08), box("c", 0.3), box("d", 0.405)]);
    final collision = SceneCollision.native();
    final entries = collision.query(EditorSceneSimulationHost.of(scene), null, 0.01);
    check(entries.length == 2 && entries[0].colliding() && !entries[1].colliding(),
      "one colliding pair and one near pair");
    check(SceneCollision.summary(entries, id -> id.toUpperCase()) == "1 collision, 1 near · A / B 20 mm deep",
      'the toolbar line names the closest pair (${SceneCollision.summary(entries, id -> id)})');
    check(SceneCollision.summary([], id -> id) == null, "nothing to report, no line");
    final pairs = [for (entry in entries) SceneCollisionPair(entry.a,
      entry.b,
      entry.distance,
      entry.pointA,
      entry.pointB,
      entry.colliding())];
    function tinted(?with:Array<SceneCollisionPair>):Int return scene.configureRenderView(SceneView(),
      Transform.identity(),
      null,
      null,
      -1,
      with).diagnosticTintValues().length;
    scene.select("scene");
    check(tinted(pairs) == 4, 'all four objects are tinted (${tinted(pairs)})');
    final original = scene.runtimeFor("a").material.id().get_value();
    final view = scene.configureRenderView(SceneView(), Transform.identity(), null, null, -1, pairs);
    check(view.materialOverrideValues().length == 0, "Diagnostics tint instead of replacing source materials");
    check(scene.runtimeFor("a").material.id().get_value() == original,
      "Diagnostic colours retain source material identity");
    scene.configureRenderView(view, Transform.identity());
    check(view.diagnosticTintValues().length == 0, "Reusing a view clears retired diagnostic tints");
    scene.configureRenderView(view, Transform.identity(), null, null, -1, pairs);
    view.clearOverrides();
    check(view.diagnosticTintValues().length == 0, "Clearing view overrides clears diagnostic tints");
    scene.select("a");
    check(tinted(pairs) == 4, "Diagnostic tints stay below the independent selection layer");
    check(tinted() == 0, "without pairs nothing is tinted");

    final host = UiHostContext.detached(TestPaths.hostFonts(), events);
    final viewport = EditorPerspectiveViewport("collision-test", scene, host);
    final before = viewport.presentationKey();
    viewport.setCollisions(pairs);
    final shownKey = viewport.presentationKey();
    check(shownKey != before && viewport.collisionPairCount() == 2, "new pairs change the viewport's key");
    viewport.setCollisions(pairs);
    check(viewport.presentationKey() == shownKey, "the same query result keeps the rendered image");
    final equivalent = [for (pair in pairs) SceneCollisionPair(pair.a,
      pair.b,
      pair.distance,
      pair.pointA.copy(),
      pair.pointB.copy(),
      pair.colliding())];
    viewport.setCollisions(equivalent);
    check(viewport.presentationKey() == shownKey, "equivalent query results keep the rendered image");
    viewport.setCollisions([]);
    final emptyKey = viewport.presentationKey();
    viewport.setCollisions([]);
    check(viewport.presentationKey() == emptyKey, "repeated empty queries keep the rendered image");
    collision.dispose();
  }

  /** CL8b in the editor: the setting turns it on and off, and a simulation hides it. */
  static function editor():Void {
    final directory = "build/collision-ui-test-" + '${std.time.Clock.unixTime()}';
    std.fs.Files.createDirectory(directory).unwrap();
    final app = EditorApp(null, directory + "/workspace.json");
    final ids:Array<String> = [];
    for (x in [0.0, 0.08]) {
      check(app.scene.createRectangle(), "the editor creates a box");
      final id = app.scene.selectedId;
      app.scene.setDimensions(id, 0.1, 0.1, 0.1);
      app.scene.setPosition(id, 0, x);
      app.scene.setPosition(id, 1, 0.0);
      ids.push(id);
    }
    app.scene.select("scene");
    final pairs = app.editingCollisions();
    final summary = app.playback.collisionSummary();
    check(pairs.length == 1 && summary != null && summary.startsWith("1 collision"),
      'the editor finds the overlap ($summary)');
    final summaries:Array<Null<String>> = [];
    final summaryReader = std.reactive.Effect(() -> {
      summaries.push(app.playback.collisionSummary());
    });
    app.editingCollisions();
    std.reactive.ReactiveRuntime.flushEffects();
    check(summaries.length == 1, "an unchanged collision query does not invalidate summary readers");
    app.preferences.store.set(SimulationEditorExtension.COLLISIONS_VISIBLE, PropertyValue.Bool(false));
    check(!app.collisionsVisible && app.editingCollisions().length == 0 && app.playback.collisionSummary() == null,
      "turned off, nothing is shown");
    std.reactive.ReactiveRuntime.flushEffects();
    check(summaries.length == 2 && summaries[1] == null, "turning collisions off publishes the cleared summary");
    app.commands.execute("scene.toggle-collisions");
    check(app.collisionsVisible && app.editingCollisions().length == 1, "the command turns it back on");
    app.preferences.store.set(SimulationEditorExtension.COLLISION_NEAR, PropertyValue.Float(0.0));
    app.scene.setPosition(ids[1], 0, 0.105);
    check(app.editingCollisions().length == 0, "a 0 mm near distance shows only collisions");
    summaryReader.dispose();
    app.dispose();
  }
}
