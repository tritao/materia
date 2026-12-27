package app;

import NativeKitScene.NksceneVertexSemantic;
import app.simulation.WireStockVisuals;
import app.simulation.WireVisuals;
import app.ui.EditorScene;
import machinekit.process.foam.WireCuttingStock.WireStock;
import nativekit.scene.GeometryData;
import processkit.foam.StockSource;
import processkit.foam.WireSupplyPlant;
import processkit.foam.WireThermalSpec;
import spatialkit.Vec3;
import std.Int64;
import stockkit.CutMove;
import stockkit.StockAxis;
import stockkit.WireSweep;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

class WireVisualsTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  public static function run(_root:String):Void {
    checks = 0;
    var editor = new EditorScene([]), scene = editor.runtimeContentScene(), revision = editor.revision;
    var initial = scene.snapshot(), initialCount = initial.nodeCount();
    initial.dispose();
    var view = new WireVisuals(editor, ["first", "second"], [0.0004, 0.0005], 20, 100);
    var plant = new WireSupplyPlant([
      new WireThermalSpec("first", 10, 0, 1, 0.1),
      new WireThermalSpec("second", 10, 0, 1, 0.1)
    ], 20, 10);
    var guides = [[1.0, -1, 0.5, 1, 1, 0.5], [1.0, -1, 0.6, 1, 1, 0.6]];
    try {
      view.present(guides, plant);
      var nodes = view.nodeIds(), snapshot = scene.snapshot();
      check(nodes.length == 2 && snapshot.nodeCount() == initialCount + 2, "each installed wire has one runtime node");
      for (node in nodes) {
        var record = snapshot.findNode(node);
        check(record != null && record.visible(), "intact cold wires remain visible");
      }
      var first = snapshot.findNode(nodes[0]);
      if (first == null) throw "wire node disappeared";
      var bounds = first.bounds(), clock = snapshot.revision();
      check(bounds.valid && Math.abs((bounds.minX + bounds.maxX) / 2 - 1) < 1e-7
        && bounds.minY <= -1 && bounds.maxY >= 1 && Math.abs((bounds.minZ + bounds.maxZ) / 2 - 0.5) < 1e-7,
        "native wire bounds agree with both physical guide seats and actual diameter");
      check(bounds.maxX - bounds.minX < 0.000401, "a long wire does not acquire a cube-sized culling box");
      snapshot.dispose();
      view.present(guides, plant);
      snapshot = scene.snapshot();
      check(Int64.compare(snapshot.revision(), clock) == 0,
        "an unchanged display does not publish a new native scene revision");
      snapshot.dispose();
      // Mutate the caller's existing observation: the view must not have kept
      // that mutable array as its comparison cache.
      guides[0][0] += 0.125;
      guides[0][3] += 0.125;
      plant.step(20, 0.5);
      plant.step(0, 0);
      plant.setConnected(1, false);
      check(plant.temperature(0) > 100 && plant.power(0) == 0, "residual-heat display fixture is hot with power off");
      view.present(guides, plant);
      snapshot = scene.snapshot();
      first = snapshot.findNode(nodes[0]);
      var second = snapshot.findNode(nodes[1]);
      check(first != null && first.visible() && second != null && !second.visible(),
        "a broken wire disappears while the hot intact wire remains");
      if (first == null) throw "missing hot wire";
      check(Math.abs(first.worldTransform().element(12) - 1.125) < 1e-12,
        "the view follows the new actual guides without planner coordinates");
      snapshot.dispose();
      var cold = WireVisuals.temperatureColor(20, 20, 100);
      var hot = WireVisuals.temperatureColor(plant.temperature(0), 20, 100);
      check(cold[2] > cold[0] && hot[0] > hot[2], "colour follows the thermal state, including heat with zero duty");
      plant.setConnected(1, true);
      view.present(guides, plant);
      snapshot = scene.snapshot();
      second = snapshot.findNode(nodes[1]);
      check(second != null && second.visible(), "repair restores the current wire span");
      snapshot.dispose();
      view.reset();
      snapshot = scene.snapshot();
      first = snapshot.findNode(nodes[0]);
      check(first != null && !first.visible(), "reset hides stale positions and heat until a fresh frame");
      snapshot.dispose();
      view.present(guides, plant);
      check(editor.revision == revision, "wire display never edits the document or its collision environment");
      view.dispose();
      view.dispose();
      snapshot = scene.snapshot();
      check(snapshot.nodeCount() == initialCount && snapshot.findNode(nodes[0]) == null,
        "dispose removes runtime nodes and is idempotent");
      snapshot.dispose();
      tube();
      materialPieces();
      deviationView();
    } catch (error:Exception) {
      view.dispose();
      editor.dispose();
      throw error;
    }
    editor.dispose();
    println('Wire visuals native tests passed ($checks assertions)');
  }

  static function materialPieces():Void {
    var editor = new EditorScene([]), scene = editor.runtimeContentScene(), revision = editor.revision;
    var initial = scene.snapshot(), count = initial.nodeCount();
    initial.dispose();
    var positions:Array<Float> = [];
    for (z in [0.03, 0.04]) {
      for (y in [0.02, 0.04]) {
        for (x in [0.01, 0.02]) positions = positions.concat([x, y, z]);
      }
    }
    var source:StockSource = {
      occurrence: "material-view-test",
      minimum: [0.01, 0.02, 0.03],
      maximum: [0.02, 0.04, 0.04],
      center: [0.015, 0.03, 0.035],
      density: 20,
      mesh: {
        positions: positions,
        indices: [
          0,
          2,
          3,
          0,
          3,
          1,
          4,
          5,
          7,
          4,
          7,
          6,
          0,
          1,
          5,
          0,
          5,
          4,
          2,
          6,
          7,
          2,
          7,
          3,
          0,
          4,
          6,
          0,
          6,
          2,
          1,
          3,
          7,
          1,
          7,
          5
        ]
      }
    };
    var piece = new WireStock(source, {position: [0.3, 0.2, 0.5], rotation: [0, 0, 0, 1]}, 0.001);
    var other = new WireStock(source, {position: [0.6, 0.2, 0.5], rotation: [0, 0, 0, 1]}, 0.001);
    var view = new WireStockVisuals(editor);
    var pieceDisposed = false;
    try {
      piece.requestPreview();
      other.requestPreview();
      @:privateAccess piece.meshes.preview.wait();
      @:privateAccess other.meshes.preview.wait();
      view.prepare([piece, other]);
      var nodes = view.nodeIds(), graph = scene.snapshot();
      check(nodes.length > 0 && graph.nodeCount() == count + nodes.length, "material pieces own native chunk nodes");
      var firstX = 0.0, secondX = 0.0;
      for (node in nodes) {
        var record = graph.findNode(node);
        if (record == null) throw "material node disappeared";
        check(record.bounds().valid && record.visible(), "completed material chunks have visible native geometry");
        var x = record.worldTransform().element(12);
        if (Math.abs(x - 0.315) < 1e-7) firstX = x;
        if (Math.abs(x - 0.615) < 1e-7) secondX = x;
      }
      check(firstX != 0 && secondX != 0, "two pieces from one occurrence retain independent centred CAD frames");
      var oldRevision = graph.revision();
      view.prepare([piece, other]);
      var unchanged = scene.snapshot();
      check(Int64.compare(unchanged.revision(), oldRevision) == 0,
        "unchanged material frames do not upload meshes or publish a scene revision");
      unchanged.dispose();
      piece.setBodyPose([0.4, 0.2, 0.6], [0, 0, Math.sqrt(0.5), Math.sqrt(0.5)]);
      view.prepare([piece, other]);
      var moved = scene.snapshot();
      var rotated = false, stationary = false;
      for (node in nodes) {
        var record = moved.findNode(node);
        if (record == null) throw "material node disappeared";
        var t = record.worldTransform();
        if (Math.abs(t.element(12) - 0.4) < 1e-7) {
          check(Math.abs(t.element(0)) < 1e-7 && Math.abs(t.element(1) - 1) < 1e-7
            && Math.abs(t.element(4) + 1) < 1e-7 && Math.abs(t.element(14) - 0.6) < 1e-7,
            "piece translation and rotation reach native nodes in the material frame");
          rotated = true;
        }
        if (Math.abs(t.element(12) - 0.615) < 1e-7) stationary = true;
      }
      check(rotated && stationary, "moving one piece leaves its sibling at its own pose");
      moved.dispose();
      // A retired material/worker may already be disposed by the owner. Node
      // retirement must use only its saved native handles, never that stock.
      piece.dispose();
      pieceDisposed = true;
      view.prepare([other]);
      var retired = scene.snapshot();
      check(view.nodeIds().length < nodes.length && retired.nodeCount() == count + view.nodeIds().length,
        "retired material chunks are removed after the source worker is gone");
      retired.dispose();
      check(graph.findNode(nodes[0]) != null, "captured scene frames remain valid across material retirement");
      graph.dispose();
      var kept = view.nodeIds();
      view.reset();
      var cleared = scene.snapshot();
      check(cleared.nodeCount() == count && cleared.findNode(kept[0]) == null,
        "reset releases all material chunk nodes");
      cleared.dispose();
      check(editor.revision == revision, "material rendering preserves document and physics revisions");
      view.dispose();
      view.dispose();
    } catch (error:Exception) {
      view.dispose();
      if (!pieceDisposed) piece.dispose();
      other.dispose();
      editor.dispose();
      throw error;
    }
    if (!pieceDisposed) piece.dispose();
    other.dispose();
    editor.dispose();
  }

  static function deviationView():Void {
    var positions:Array<Float> = [];
    for (z in [0.032, 0.038]) {
      for (y in [0.029, 0.031]) {
        for (x in [0.01, 0.14]) positions = positions.concat([x, y, z]);
      }
    }
    var indices = [
      0,
      2,
      3,
      0,
      3,
      1,
      4,
      5,
      7,
      4,
      7,
      6,
      0,
      1,
      5,
      0,
      5,
      4,
      2,
      6,
      7,
      2,
      7,
      3,
      0,
      4,
      6,
      0,
      6,
      2,
      1,
      3,
      7,
      1,
      7,
      5
    ];
    var source:StockSource = {
      occurrence: "deviation-view",
      minimum: [0.01, 0.029, 0.032],
      maximum: [0.14, 0.031, 0.038],
      center: [0.075, 0.03, 0.035],
      density: 20,
      mesh: {positions: positions, indices: indices}
    };
    var target = {
      positions: [for (i in 0...positions.length) i % 3 == 0 ? (positions[i] < 0.075 ? 0.012 : 0.138) : positions[i]],
      indices: indices.copy()
    };
    var piece = new WireStock(source, {position: [0.3, 0.2, 0.5], rotation: [0, 0, 0, 1]}, 0.001, target);
    function colours(geometry:GeometryData):Array<Int> {
      var stream = geometry.stream(NksceneVertexSemantic.Color0);
      if (stream == null) throw "Remaining-stock display lost its deviation colour stream";
      var counts = [0, 0, 0];
      for (i in 0...stream.count) {
        var rgba = (stream.bytes.get(i * 4) << 24) | (stream.bytes.get(i * 4 + 1) << 16)
          | (stream.bytes.get(i * 4 + 2) << 8) | stream.bytes.get(i * 4 + 3);
        switch rgba {
          case 0x6FB66FFF: counts[0]++;
          case 0xE0C040FF: counts[1]++;
          case 0xD04040FF: counts[2]++;
          case _: throw "Unknown remaining-stock deviation colour";
        }
      }
      return counts;
    }
    defer piece.dispose();
    var before = colours(piece.geometry());
    check(before[0] > 0 && before[1] > 0 && before[2] == 0,
      "target stock starts with on-target and excess-material surfaces");
    var sweep = new WireSweep(new Vec3(-0.08, -0.004, 0), new Vec3(-0.08, 0.004, 0),
      new Vec3(0.02, -0.004, 0), new Vec3(0.02, 0.004, 0), 0.0006, 0.000001);
    piece.enqueue([new CutMove(new Tool(0, 0, 0.0001), Wire(sweep), Cut, 0, new Provenance(0, 0, 0))], 1);
    var after = colours(piece.geometry()), reference = piece.target;
    check(after[0] > 0 && after[1] > 0 && after[2] > 0,
      'cut stock delivers native on-target, leftover and gouge colours after worker refresh (counts=$after)');
    if (reference == null) throw "Deviation view lost its CAD reference";
    var comparison = piece.stock.compare(reference, StockAxis.Z);
    check(comparison.leftoverVolume() > 0 && comparison.gougeVolume() > 0,
      "display colours accompany independent native target comparison");
    var map = @:privateAccess WireCamPlayerTests.deviationMap(comparison);
    check(map.strideU > 1 && map.countU <= 128 && map.countV <= 128,
      "acceptance map exercises spatial pooling on native error samples without losing worst errors");
  }

  static function tube():Void {
    var geometry = WireVisuals.tube([1000000.0, 0, 0, 1000000.000001, 0, 2], 0.0004);
    var positions = geometry.stream(NksceneVertexSemantic.Position);
    var normals = geometry.stream(NksceneVertexSemantic.Normal);
    if (positions == null || normals == null) throw "wire tube lost its streams";
    check(geometry.triangleCount() == 32 && geometry.vertexCount() == 34, "wire display is a small capped tube");
    var maxX = 0.0;
    for (i in 0...positions.count) maxX = Math.max(maxX, Math.abs(positions.bytes.getFloat(i * 12)));
    check(maxX < 0.001, "float vertices retain small guide deflection in a centred frame at a large world origin");
    for (i in 0...geometry.triangleCount()) {
      var ids = [for (j in 0...3) geometry.indexAt(i * 3 + j)];
      var p = [for (id in ids) [for (axis in 0...3) positions.bytes.getFloat(id * 12 + axis * 4)]];
      var a = [for (axis in 0...3) p[1][axis] - p[0][axis]], b = [for (axis in 0...3) p[2][axis] - p[0][axis]];
      var n = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]], facing = 0.0;
      for (axis in 0...3) facing += n[axis] * normals.bytes.getFloat(ids[0] * 12 + axis * 4);
      check(facing > 0, "side and cap winding faces outward under native back-face culling");
    }
  }
}
