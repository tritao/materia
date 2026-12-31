package app;

import materia.sim.ui.EditorSceneSimulationHost;
import app.scene.EditorScene;
import materia.machine.process.foam.WireCuttingStock;
import materia.machine.process.foam.WireCuttingStock.WireStockPose;
import materia.machine.process.foam.WireOffcutPhysics;
import materia.machine.process.foam.WireStockVisuals;
import materia.process.foam.WireCutJob;
import materia.sim.MotionType;
import materia.sim.MujocoSimWorld;
import materia.sim.SimSession;
import materia.sim.SimShape;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import materia.stock.CutMove;
import materia.stock.WireSweep;
import materia.machine.process.foam.WireCutConfiguration;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

/** Actual MuJoCo topology, gravity, twist inheritance and rejected publication. */
class WireOffcutPhysicsTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  public static function run(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose,
      moves:Array<CutMove>):Void {
    checks = 0;
    final editor = EditorScene([]);
    final scene = EditorSceneSimulationHost.of(editor).runtimeContentScene();
    final world = MujocoSimWorld.create(scene, {timestep: 0.01, gravity: [0, 0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final cutting = WireCuttingStock(loaded, configuration, [pose], 0.001, 0);
    final source = cutting.stocks[0];
    final origin = source.bodyPose();
    final root = session.createObject(MotionType.Static, SimShape.box(0.005, 0.01, 0.005),
      Transform3(origin.position[0], origin.position[1], origin.position[2], origin.rotation[0],
      origin.rotation[1], origin.rotation[2], origin.rotation[3]),
      0, Int64.ofInt(123));
    final physics = WireOffcutPhysics(cutting, session, [{id: "project:" + source.occurrence, object: root}]);
    final visuals = WireStockVisuals(EditorSceneSimulationHost.of(editor));
    try {
      final identity = session.objectBody(root);
      final clock = session.simulationTime();
      physics.update();
      source.requestPreview();
      @:privateAccess source.meshes.preview.wait();
      visuals.prepare(cutting.stocks);
      final aggregateNodes = visuals.nodeIds();
      check(aggregateNodes.length > 0, "raw material has a complete visual before the split");
      check(root.motion == MotionType.Dynamic && session.objectBody(root) == identity,
        "raw stock gains measured material inertia without changing its body identity");
      session.setObjectVelocity(root, [0.1, 0.2, 0.3], [0.4, 0.5, 0.6]);
      final originalFrame = session.capture();
      final originalState = originalFrame.bodyState(session.objectBody(root));
      originalFrame.dispose();
      source.enqueue(moves, 1);
      final remaining = source.stock.massProperties(source.density).mass;
      physics.update();
      visuals.prepare(cutting.stocks);
      check(visuals.nodeIds().length > 0, "a split retains its last completed mesh until replacement chunks are ready");
      final bodies = physics.bodies();
      final frame = session.capture();
      var mass = 0.0;
      var roots = 0;
      check(bodies.length == 2 && cutting.stocks.length == 2 && physics.splitCount == 1,
        "disconnected native material becomes two live bodies");
      check(session.simulationTime() == clock, "publication does not advance or restart the physics clock");
      for (entry in bodies) {
        if (entry.body == root) roots++;
        final state = frame.bodyState(session.objectBody(entry.body));
        check(Math.abs(state.linearVelocityX - originalState.linearVelocityX) < 1e-12
          && Math.abs(state.linearVelocityY - originalState.linearVelocityY) < 1e-12
          && Math.abs(state.linearVelocityZ - originalState.linearVelocityZ) < 1e-12,
          "each new body inherits the source's world velocity at the common material origin");
        check(Math.abs(state.angularVelocityX - originalState.angularVelocityX) < 1e-12
          && Math.abs(state.angularVelocityY - originalState.angularVelocityY) < 1e-12
          && Math.abs(state.angularVelocityZ - originalState.angularVelocityZ) < 1e-12,
          "each new body inherits the source's angular velocity");
        mass += entry.piece.stock.massProperties(entry.piece.density).mass;
      }
      check(roots == 1 && session.objectBody(root) == identity && Math.abs(mass - remaining) < 1e-18,
        "split preserves source identity once and conserves represented material mass");
      session.step();
      session.stop();
      for (entry in bodies) {
        final old = frame.objectPose(entry.body);
        final live = session.objectPose(entry.body);
        final dot = old.qx * live.qx + old.qy * live.qy + old.qz * live.qz + old.qw * live.qw;
        check(Math.abs(live.x - old.x) > 0.0005 && Math.abs(dot) < 1 - 1e-8,
          "inherited translation and spin reach the physical backend on the next tick");
        session.setObjectVelocity(entry.body, [0, 0, 0], [0, 0, 0]);
      }
      for (_ in 0...10) session.step();
      session.stop();
      physics.syncPoses();
      for (entry in bodies) {
        final old = frame.objectPose(entry.body);
        final live = session.objectPose(entry.body);
        final material = entry.piece.bodyPose();
        check(live.z < old.z - 0.001, "severed material falls under real native gravity");
        check(Math.abs(material.position[2] - live.z) < 1e-12, "subsequent stock contact follows the falling body");
        entry.piece.requestPreview();
        @:privateAccess entry.piece.meshes.preview.wait();
      }
      visuals.prepare(cutting.stocks, physics.presentationPoses(frame));
      final graph = scene.snapshot();
      for (node in aggregateNodes)
        check(graph.findNode(node) == null, "completed component meshes retire the aggregate visual");
      for (node in visuals.nodeIds()) {
        final record = graph.findNode(node);
        if (record == null) throw "missing material display node";
        check(Math.abs(record.worldTransform().element(14) - origin.position[2]) < 1e-7,
          "material rendering uses the captured body frame, rather than later live falling poses");
      }
      graph.dispose();
      frame.dispose();

      final selected = physics.bodies()[0];
      final heldPose = session.objectPose(selected.body);
      final carrier = session.createObject(MotionType.Static, SimShape.box(0.001, 0.001, 0.001), heldPose);
      session.holdObjectOnObject(selected.body, carrier, Transform3(0, 0, 0, 0, 0, 0, 1));
      // A perpendicular full kerf splits this already-retained component.
      final sweep = WireSweep(Vec3(0, -0.03, -0.02), Vec3(0, 0.03, -0.02),
        Vec3(0, -0.03, 0.02), Vec3(0, 0.03, 0.02), 0.0008, 0.00001);
      selected.piece.enqueue([CutMove(Tool(0, 0, 0.0001), Wire(sweep), Cut, 99, Provenance(99, 0, 0))], 1);
      check(selected.piece.stock.components().length == 2, "the second kerf splits one retained piece");
      final before = world.snapshot();
      final count = before.bodyCount();
      before.dispose();
      var refused = false;
      try physics.update() catch (_:Exception) refused = true;
      final after = world.snapshot();
      check(refused && cutting.stocks.length == 2 && physics.bodies().length == 2 && after.bodyCount() == count,
        "held-body refusal abandons candidates without publishing material or leaking bodies");
      after.dispose();
      session.releaseObject(selected.body);
      physics.update();
      check(cutting.stocks.length == 3 && physics.bodies().length == 3 && physics.splitCount == 2,
        "a released retained piece can split again after a rejected attempt");
      physics.restoreOriginals();
      session.reset();
      cutting.reset();
      physics.reset();
      visuals.reset();
      final reset = world.snapshot();
      check(root.motion == MotionType.Static && session.objectBody(root) == identity && reset.bodyCount() == 2,
        "reset restores the original source and removes all owned offcut bodies");
      reset.dispose();
      check(physics.bodies().length == 1 && cutting.stocks.length == 1 && physics.splitCount == 0
        && Math.abs(session.objectPose(root).z - origin.position[2]) < 1e-12,
        "reset restores native pose and material ownership");
      physics.restoreOriginals();
      visuals.dispose();
      cutting.dispose();
      session.dispose();
      world.dispose();
      editor.dispose();
    } catch (error:Exception) {
      session.stop();
      visuals.dispose();
      cutting.dispose();
      session.dispose();
      world.dispose();
      editor.dispose();
      throw error;
    }
    unresolvedRoof(loaded, configuration, pose);
    lightSliver(loaded, configuration, pose);
    println('Wire offcut native physics tests passed ($checks assertions)');
  }

  /**
   * Four holes form a closed ring in a thin roof with no transverse grid
   * sample. Its centre has real represented mass, but its cell enclosure
   * touches the outer roof. Release the proved lower/roof split while the
   * unresolved roof pieces remain one aggregate, preserving all intervals.
   */
  static function unresolvedRoof(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);
    final sweeps = [
      WireSweep(p(-0.01, -0.02, 0.0045), p(-0.01, 0.02, 0.0045),
        p(0.01, -0.02, 0.0045), p(0.01, 0.02, 0.0045), 0.0004, 0.000001)
    ];
    for (xy in [[-0.0005, 0.0005], [0.0015, 0.0005], [0.0005, -0.0005], [0.0005, 0.0015]]) {
      final centre = p(xy[0], xy[1], 0.0045);
      sweeps.push(WireSweep(centre, centre, centre, centre, 0.0009, 0.000001));
    }
    cutBlock(loaded, configuration, pose, sweeps, (cutting, physics, session, height) -> {
      final volume = cutting.stocks[0].stock.volume(), groups = cutting.stocks[0].stock.componentGroups();
      check(groups.length == 3, "thin roof fixture has three native candidate groups");
      physics.update();
      final bodies = physics.bodies();
      check(bodies.length == 2 && cutting.stocks.length == 2 && physics.splitCount == 1,
        "certified macro offcuts release while touching candidates stay aggregated");
      var total = 0.0, retainedUncertainty = false;
      for (entry in bodies) {
        total += entry.piece.stock.volume();
        if (entry.piece.stock.componentGroups().length > 1) retainedUncertainty = true;
      }
      check(Math.abs(total - volume) < 1e-16 && retainedUncertainty,
        "unresolved positive-volume material is retained exactly rather than assigned an invented separation");
      for (_ in 0...10) session.step();
      for (entry in bodies) {
        check(session.objectPose(entry.body).z < height - 0.01,
          "both certified material aggregates are independent falling bodies");
      }
    });
  }

  /**
   * Two wide kerfs and a third along the layer between them leave the block's
   * halves and a loose strip too light for MuJoCo. The strip must not keep the
   * halves joined: they release, and the heavier one carries it.
   */
  static function lightSliver(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose):Void {
    function across(z:Float, end:Float):WireSweep
      return WireSweep(Vec3(-0.01, -0.02, z), Vec3(-0.01, 0.02, z),
        Vec3(end, -0.02, z), Vec3(end, 0.02, z), 0.0005, 0.000001);
    final sweeps = [across(-0.0006, 0.01), across(0.0007, 0.01), across(0.00005, 0.0032)];
    cutBlock(loaded, configuration, pose, sweeps, (cutting, physics, session, height) -> {
      final source = cutting.stocks[0].stock, volume = source.volume();
      check(source.componentGroups().length == 3, "two halves and the strip are three detached pieces");
      physics.update();
      final bodies = physics.bodies();
      check(bodies.length == 2 && cutting.stocks.length == 2 && physics.splitCount == 1,
        "a strip too light to simulate does not hold the halves together");
      final volumes = [for (entry in bodies) entry.piece.stock.volume()];
      final carrier = volumes[0] > volumes[1] ? 0 : 1;
      check(Math.abs(volumes[0] + volumes[1] - volume) < 1e-16, "the strip's material is kept");
      check(bodies[carrier].piece.stock.componentGroups().length == 2
        && bodies[1 - carrier].piece.stock.componentGroups().length == 1, "the heavier half carries the strip");
      for (_ in 0...10) session.step();
      for (entry in bodies)
        check(session.objectPose(entry.body).z < height - 0.01, "both halves are independent falling bodies");
    });
  }

  /** Cut a fresh block and check how its material is released to physics. */
  static function cutBlock(loaded:WireCutJob, configuration:WireCutConfiguration, pose:WireStockPose,
      sweeps:Array<WireSweep>,
      released:(WireCuttingStock, WireOffcutPhysics, SimSession, Float) -> Void):Void {
    final editor = EditorScene([]);
    final scene = EditorSceneSimulationHost.of(editor).runtimeContentScene();
    final world = MujocoSimWorld.create(scene, {timestep: 0.01, gravity: [0, 0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final cutting = WireCuttingStock(loaded, configuration, [pose], 0.001, 0);
    final source = cutting.stocks[0];
    final origin = source.bodyPose();
    final root = session.createObject(MotionType.Static, SimShape.box(0.005, 0.01, 0.005),
      Transform3(origin.position[0], origin.position[1], origin.position[2], origin.rotation[0],
      origin.rotation[1], origin.rotation[2], origin.rotation[3]),
      0);
    final physics = WireOffcutPhysics(cutting, session, [{id: "project:" + source.occurrence, object: root}]);
    try {
      physics.update();
      final tool = Tool(0, 0, 0.0001);
      source.enqueue([
        for (i in 0...sweeps.length) CutMove(tool, Wire(sweeps[i]), Cut, i, Provenance(i, 0, 0))
      ], 1);
      released(cutting, physics, session, origin.position[2]);
      physics.restoreOriginals();
      cutting.dispose();
      session.dispose();
      world.dispose();
      editor.dispose();
    } catch (error:Exception) {
      session.stop();
      physics.restoreOriginals();
      cutting.dispose();
      session.dispose();
      world.dispose();
      editor.dispose();
      throw error;
    }
  }
}
