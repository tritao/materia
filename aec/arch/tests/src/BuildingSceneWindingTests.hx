import materia.arch.BuildingScene;
import materia.arch.BuildingSceneMesh;
import materia.arch.Plan;
import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofSurface.RoofVertex;
import std.test.Expect;

/** Signed volume and total surface area of a triangle mesh in millimetres. */
function measureMesh(positions:Array<Float>, indices:Array<Int>):{volume:Float, area:Float} {
  var volume = 0.0;
  var area = 0.0;
  var t = 0;
  while (t < indices.length) {
    final a = [for (k in 0...3) positions[indices[t] * 3 + k] - positions[k]];
    final b = [for (k in 0...3) positions[indices[t + 1] * 3 + k] - positions[k]];
    final c = [for (k in 0...3) positions[indices[t + 2] * 3 + k] - positions[k]];
    volume += (a[0] * (b[1] * c[2] - b[2] * c[1]) + a[1] * (b[2] * c[0] - b[0] * c[2])
      + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6.0;
    final n = triangleNormal(positions, indices, t);
    area += Math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]) * 0.5;
    t += 3;
  }
  return {volume: volume, area: area};
}

function triangleNormal(positions:Array<Float>, indices:Array<Int>, t:Int):Array<Float> {
  final u = [for (k in 0...3) positions[indices[t + 1] * 3 + k] - positions[indices[t] * 3 + k]];
  final v = [for (k in 0...3) positions[indices[t + 2] * 3 + k] - positions[indices[t] * 3 + k]];
  return [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
}

/** Every directed edge is matched by its reverse, so the surface is closed and consistently wound. */
function isClosed(indices:Array<Int>):Bool {
  final edges = Map<String, Int>();
  var t = 0;
  while (t < indices.length) {
    for (e in 0...3) {
      final a = indices[t + e];
      final b = indices[t + (e + 1) % 3];
      final key = a < b ? '$a:$b' : '$b:$a';
      edges.set(key, (edges.get(key) ?? 0) + (a < b ? 1 : -1));
    }
    t += 3;
  }
  return edges.valueArray().all(balance -> balance == 0);
}

/** Cap triangles (all on one of the two rings) that face against the rest of their cap. */
function reversedCapTriangles(positions:Array<Float>, indices:Array<Int>):Int {
  final ring = (positions.length / 6).toInt();
  var reversed = 0;
  for (top in [false, true]) {
    final normals:Array<Array<Float>> = [];
    var t = 0;
    while (t < indices.length) {
      if ([0, 1, 2].all(e -> (indices[t + e] >= ring) == top)) normals.push(triangleNormal(positions, indices, t));
      t += 3;
    }
    final sum = [for (k in 0...3) normals.fold(0.0, (total, n) -> total + n[k])];
    reversed += normals.count(n -> n[0] * sum[0] + n[1] * sum[1] + n[2] * sum[2] < -1.0);
  }
  return reversed;
}

function expectSolid(mesh:Null<IndexedTriangleMesh>, volume:Float, area:Float, name:String):Void {
  final solid = mesh ?? throw Exception('Degenerate $name');
  final measured = measureMesh(solid.positions, solid.indices);
  Expect.that(isClosed(solid.indices), '$name closed');
  Expect.that(Math.abs(measured.volume - volume) < 1.0, '$name volume ${measured.volume}, expected $volume');
  // Reversed or overlapping cap triangles enclose the right volume but cover too much area.
  Expect.that(Math.abs(measured.area - area) < 1.0, '$name area ${measured.area}, expected $area');
}

@:test function profilePrismFacesOutwardForEitherAxisAndPathDirection():Void {
  // A U-shaped channel section (counterclockwise in u, z): concave, with area 8000 and perimeter 500.
  final channel:Array<ProfilePoint> = [
    {u: 0, z: 0}, {u: 100, z: 0}, {u: 100, z: 100}, {u: 70, z: 100},
    {u: 70, z: 50}, {u: 30, z: 50}, {u: 30, z: 100}, {u: 0, z: 100}
  ];
  final area = 8000.0;
  final perimeter = 500.0;
  final length = 250.0;
  for (vertical in [false, true]) {
    for (clockwise in [false, true]) {
      // Every starting vertex exercises a different ear order.
      for (start in 0...channel.length) {
        final path = [for (i in 0...channel.length) channel[(start + (clockwise ? channel.length - i : i))
          % channel.length]];
        expectSolid(BuildingSceneMesh.profilePrism(vertical, 400, 400 + length, path), area * length,
          2 * area + perimeter * length, 'vertical=$vertical clockwise=$clockwise start=$start');
      }
    }
  }
}

@:test function extrusionAndWedgeFaceOutwardForEitherRingDirection():Void {
  final ccw:Array<RoofVertex> = [
    {x: 0, y: 0, z: 0}, {x: 300, y: 0, z: 0}, {x: 300, y: 100, z: 0},
    {x: 100, y: 100, z: 0}, {x: 100, y: 300, z: 0}, {x: 0, y: 300, z: 0}
  ];
  final cw = [for (i in 0...ccw.length) ccw[ccw.length - 1 - i]];
  for (ring in [ccw, cw]) {
    final raised:Array<RoofVertex> = [for (p in ring) {x: p.x, y: p.y, z: 200}];
    final volume = 50000.0 * 200;
    final area = 2 * 50000.0 + 1200.0 * 200;
    expectSolid(BuildingSceneMesh.verticalExtrusion(ring, 200), volume, area, "extrusion");
    expectSolid(BuildingSceneMesh.wedge(ring, raised), volume, area, "wedge");
    expectSolid(BuildingSceneMesh.wedge(raised, ring), volume, area, "wedge with swapped rings");
  }
}

@:test function buildingSceneMeshesFaceOutward():Void {
  final examples:Array<{name:String, source:String}> = [
    {name: "roof", source: Embed.text("../../examples/roof.hxon")},
    {name: "house", source: Embed.text("../../examples/house.hxon")},
    {name: "studio", source: Embed.text("../../examples/studio.hxon")},
    {name: "dormers", source: Embed.text("../../examples/dormers.hxon")},
    {name: "skylights", source: Embed.text("../../examples/skylights.hxon")},
    {name: "valley", source: Embed.text("../../examples/valley.hxon")},
    {name: "layered-roof", source: Embed.text("../../examples/layered-roof.hxon")},
    {name: "roof-trim", source: Embed.text("../../examples/roof-trim.hxon")},
    {name: "roof-drainage", source: Embed.text("../../examples/roof-drainage.hxon")},
    {name: "roof-penetrations", source: Embed.text("../../examples/roof-penetrations.hxon")},
    {name: "roof-to-site", source: Embed.text("../../examples/roof-to-site.hxon")},
    {name: "scuppers", source: Embed.text("../../examples/scuppers.hxon")},
    {name: "parapet", source: Embed.text("../../examples/parapet.hxon")},
    {name: "stair", source: Embed.text("../../examples/stair.hxon")},
    {name: "stair-l", source: Embed.text("../../examples/stair-l.hxon")},
    {name: "stair-u", source: Embed.text("../../examples/stair-u.hxon")},
    {name: "stair-winder", source: Embed.text("../../examples/stair-winder.hxon")},
    {name: "stair-balanced", source: Embed.text("../../examples/stair-balanced.hxon")},
    {name: "stair-guard", source: Embed.text("../../examples/stair-guard.hxon")},
    {name: "balcony", source: Embed.text("../../examples/balcony.hxon")},
    {name: "terrace", source: Embed.text("../../examples/terrace.hxon")},
    {name: "polygon-room", source: Embed.text("../../examples/polygon-room.hxon")},
    {name: "polygon-network", source: Embed.text("../../examples/polygon-network.hxon")},
    {name: "polygon-floor", source: Embed.text("../../examples/polygon-floor.hxon")},
    {name: "polygon-pad", source: Embed.text("../../examples/polygon-pad.hxon")},
    {name: "polygon-raft", source: Embed.text("../../examples/polygon-raft.hxon")},
    {name: "polygon-strips", source: Embed.text("../../examples/polygon-strips.hxon")},
    {name: "stepped-polygon", source: Embed.text("../../examples/stepped-polygon.hxon")},
    {name: "stepped-strips", source: Embed.text("../../examples/stepped-strips.hxon")},
  ];
  final kinds = Map<String, Bool>();
  for (example in examples) {
    final scene = BuildingScene.build(Plan.load(example.source).unwrap().building);
    for (m in scene.meshes) {
      final name = '${example.name} ${m.kind} ${m.id}';
      kinds.set(m.kind, true);
      Expect.that(isClosed(m.indices), '$name closed');
      Expect.that(measureMesh(m.positions, m.indices).volume > 0.0, '$name faces outward');
      Expect.that(reversedCapTriangles(m.positions, m.indices) == 0, '$name reversed cap triangles');
    }
  }
  for (kind in ["gable_wall", "polygon_wall", "roof_feature", "roof_penetration", "roof_plane", "stair"]) {
    Expect.that(kinds.exists(kind), 'examples cover $kind');
  }
}
