package materia.machine.process.foam;

import NativeKitScene.NksceneVertexFormat;
import NativeKitScene.NksceneVertexSemantic;
import materia.process.foam.WireSupplyPlant;
import materia.process.session.SessionRuntimeGeometry;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.Transform;
import std.bytes.Bytes;

/**
 * Runtime-only straight wires at the physical guide seats. Colour is a
 * simulation temperature scale, never invented sensor feedback or duty.
 * These nodes have no document occurrence, collision body or fixture.
 */
class WireVisuals implements std.Disposable {
  final scene:Scene;
  final names:Array<String>;
  final diameters:Array<Float>;
  final nodes:Array<NodeId> = [];
  final geometries:Array<Geometry> = [];
  final materials:Array<Material> = [];
  var previous:Array<Array<Float>> = [];
  var temperatures:Array<Float> = [];
  var broken:Array<Bool> = [];
  var disposed = false;
  var published = false;

  public function new(final editor:SessionRuntimeGeometry, names:Array<String>, diameters:Array<Float>,
      final ambient:Float, final nominal:Float) {
    if (names.length == 0 || names.length != diameters.length || names.length > 64
      || !Math.isFinite(ambient) || !Math.isFinite(nominal) || nominal <= ambient) {
      throw "Wire display needs installed wires and a finite temperature scale";
    }
    final seen = Map<String, Bool>();
    for (i in 0...names.length) {
      if (names[i] == null || names[i] == "" || seen.exists(names[i])
        || !Math.isFinite(diameters[i]) || diameters[i] <= 0) {
        throw "Wire display needs unique names and positive diameters";
      }
      seen.set(names[i], true);
    }
    scene = editor.runtimeContentScene();
    this.names = names.copy();
    this.diameters = diameters.copy();
  }

  public function nodeIds():Array<NodeId> return nodes.copy();

  public function present(samples:Array<Array<Float>>, plant:WireSupplyPlant):Void {
    if (disposed) throw "Wire display has been disposed";
    if (samples.length == 0) {
      reset();
      return;
    }
    if (samples.length != names.length || plant.wires.length != names.length)
      throw "Wire display lost an installed wire";
    final nextTemps = [for (i in 0...names.length) plant.temperature(i)];
    final missing = plant.brokenWires();
    final nextBroken = [for (name in names) missing.contains(name)];
    var changed = previous.length != samples.length;
    for (i in 0...samples.length) {
      if (plant.wires[i].name != names[i] || samples[i].length != 6)
        throw "Wire display and plant order disagree";
      for (value in samples[i]) {
        if (!Math.isFinite(value)) throw "Wire display has a nonfinite physical guide";
      }
      if (previous.length == samples.length) {
        changed = changed || temperatures[i] != nextTemps[i] || broken[i] != nextBroken[i];
        for (axis in 0...6) changed = changed || previous[i][axis] != samples[i][axis];
      }
    }
    if (!changed) return;
    ensureNodes();
    final transaction = scene.beginTransaction();
    try {
      for (i in 0...samples.length) {
        final p = samples[i];
        final center = [for (axis in 0...3)(p[axis] + p[axis + 3]) / 2];
        if (!nextBroken[i]) scene.setGeometryData(geometries[i], tube(p, diameters[i]));
        final rgb = temperatureColor(nextTemps[i], ambient, nominal);
        scene.setMaterialData(materials[i], MaterialData.opaque(rgb[0], rgb[1], rgb[2])
          .setRoughness(0.6).setEmissive(rgb[0] * 0.2, rgb[1] * 0.2, rgb[2] * 0.2));
        transaction.setTransform(nodes[i], Transform.identity().translated(center[0], center[1], center[2]));
        transaction.setVisibility(nodes[i], !nextBroken[i]);
        transaction.setName(nodes[i],
          names[i] + (nextBroken[i] ? " · broken" : ' · ${Math.round(nextTemps[i])} °C simulated'));
      }
      final changes = transaction.commitWithChanges();
      editor.publishRuntimeNodes(nodes, changes);
    } catch (error:Exception) {
      transaction.dispose();
      dispose();
      throw error;
    }
    previous = [for (sample in samples) sample.copy()];
    temperatures = nextTemps;
    broken = nextBroken;
  }

  function ensureNodes():Void {
    if (published) return;
    final transaction = scene.beginTransaction();
    try {
      for (i in 0...names.length) {
        final geometry = scene.createGeometry();
        geometries.push(geometry);
        final material = scene.createMaterial();
        materials.push(material);
        scene.setGeometryData(geometry, GeometryData());
        scene.setMaterialData(material, MaterialData.opaque(0.25, 0.45, 0.75));
        final node = transaction.createNode();
        nodes.push(node);
        transaction.setGeometry(node, geometry);
        transaction.setMaterial(node, material);
        transaction.setVisibility(node, false);
        transaction.setName(node, names[i]);
      }
      transaction.commit();
      published = true;
      editor.publishRuntimeNodes(nodes);
    } catch (error:Exception) {
      transaction.dispose();
      if (!published) nodes.truncate(0);
      dispose();
      throw error;
    }
  }

  /** Reset hides stale positions/heat until the first fresh guide observation. */
  public function reset():Void {
    if (disposed || nodes.length == 0) return;
    if (previous.length > 0) {
      final transaction = scene.beginTransaction();
      defer transaction.dispose();
      for (node in nodes) transaction.setVisibility(node, false);
      final changes = transaction.commitWithChanges();
      editor.publishRuntimeNodes(nodes, changes);
    }
    previous = [];
    temperatures = [];
    broken = [];
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    if (!scene.isDisposed() && published) {
      final transaction = scene.beginTransaction();
      defer transaction.dispose();
      for (node in nodes) transaction.destroyNode(node);
      final changes = transaction.commitWithChanges();
      editor.publishRuntimeNodes([], changes);
    }
    for (geometry in geometries) geometry.dispose();
    for (material in materials) material.dispose();
    nodes.truncate(0);
    geometries.truncate(0);
    materials.truncate(0);
  }

  /**
   * False-colour scale: ambient blue, cutting temperatures orange/gold.
   * The numeric label identifies it as simulated temperature.
   */
  public static function temperatureColor(celsius:Float, ambient:Float, nominal:Float):Array<Float> {
    if (!Math.isFinite(celsius) || !Math.isFinite(ambient) || !Math.isFinite(nominal) || nominal <= ambient)
      throw "Wire colour needs a finite temperature scale";
    final t = Math.max(0, Math.min(1, (celsius - ambient) / (nominal - ambient)));
    return t < 0.5 ? [0.25 + 1.5 * t, 0.45 - 0.2 * t, 0.75 - 1.34 * t]
      : [1.0, 0.35 + (t - 0.5), 0.08 + 0.34 * (t - 0.5)];
  }

  /**
   * Small capped tube in a frame centred between the guides. Float vertex
   * storage does not round away guide offsets in a large world coordinate.
   */
  public static function tube(points:Array<Float>, diameter:Float):GeometryData {
    if (points.length != 6 || !Math.isFinite(diameter) || diameter <= 0)
      throw "Wire tube needs two guides and a diameter";
    for (value in points) {
      if (!Math.isFinite(value)) throw "Wire tube guides must be finite";
    }
    var d = [for (i in 0...3) points[i + 3] - points[i]];
    final length = norm(d);
    if (!(length > 0) || !Math.isFinite(length)) throw "Wire tube needs distinct physical guides";
    d = [for (value in d) value / length];
    var u = cross(d, Math.abs(d[2]) < 0.9 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0]);
    final size = norm(u);
    u = [for (value in u) value / size];
    final v = cross(d, u);
    final vertices:Array<Array<Float>> = [];
    final normals:Array<Array<Float>> = [];
    var indices:Array<Int> = [];
    final count = 8;
    final radius = diameter / 2;
    function vertex(point:Array<Float>, normal:Array<Float>):Int {
      vertices.push(point);
      normals.push(normal);
      return vertices.length - 1;
    }
    final ring:Array<Array<Float>> = [
      for (i in 0...count) [
        for (axis in 0...3)
          u[axis] * Math.cos(2 * Math.PI * i / count) + v[axis] * Math.sin(2 * Math.PI * i / count)
      ]
    ];
    for (side in [-1, 1]) {
      for (n in ring)
        vertex([for (axis in 0...3) side * d[axis] * length / 2 + radius * n[axis]], n);
    }
    for (i in 0...count) {
      final j = (i + 1) % count;
      indices = indices.concat([i, j, count + i, j, count + j, count + i]);
    }
    for (sideIndex in 0...2) {
      final side = sideIndex == 0 ? -1.0 : 1.0;
      final normal = [for (value in d) side * value];
      final center = [for (value in d) side * value * length / 2];
      final base = vertex(center, normal);
      for (n in ring) vertex([for (axis in 0...3) center[axis] + radius * n[axis]], normal);
      for (i in 0...count) {
        final a = base + 1 + i;
        final b = base + 1 + (i + 1) % count;
        indices = indices.concat(sideIndex == 0 ? [base, b, a] : [base, a, b]);
      }
    }
    final packed = Bytes.alloc(vertices.length * 12);
    final normalBytes = Bytes.alloc(vertices.length * 12);
    final indexBytes = Bytes.alloc(indices.length * 4);
    for (i in 0...vertices.length) {
      for (axis in 0...3) {
        packed.setFloat(i * 12 + axis * 4, vertices[i][axis]);
        normalBytes.setFloat(i * 12 + axis * 4, normals[i][axis]);
      }
    }
    for (i in 0...indices.length) indexBytes.setInt32(i * 4, indices[i]);
    final geometry = GeometryData();
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, packed, vertices.length, 12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normalBytes, vertices.length, 12);
    geometry.setIndexBuffer(indexBytes, indices.length);
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...vertices.length) {
      for (axis in 0...3) {
        final value = packed.getFloat(i * 12 + axis * 4);
        low[axis] = Math.min(low[axis], value);
        high[axis] = Math.max(high[axis], value);
      }
    }
    geometry.setBounds(low[0], low[1], low[2], high[0], high[1], high[2]);
    return geometry;
  }

  static function norm(v:Array<Float>):Float return Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}
