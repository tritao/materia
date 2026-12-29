import CadKit;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.machine.component.ComponentDisplayMesh.ComponentDisplayMeshData;
import materia.machine.hobbing.Hob;
import materia.machine.hobbing.HobMesh;
import materia.machine.hobbing.HobSolid;

class HobMeshTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function validate(mesh:ComponentDisplayMeshData):Float {
    check(mesh.normals.length == mesh.positions.length && mesh.positions.length % 3 == 0
      && mesh.indices.length % 3 == 0,
      "invalid mesh stream lengths");
    // OCCT duplicates vertices at face/normal seams. Weld positions for topology
    // checks only, preserving the actual render normals and all triangles.
    final vertices:Map<String, Int> = [];
    final ids:Array<Int> = [];
    var next = 0;
    for (i in 0...(mesh.positions.length / 3).toInt()) {
      final p = i * 3;
      final x = mesh.positions[p];
      final y = mesh.positions[p + 1];
      final z = mesh.positions[p + 2];
      check(Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(z), "nonfinite mesh position");
      final nx = mesh.normals[p];
      final ny = mesh.normals[p + 1];
      final nz = mesh.normals[p + 2];
      check(Math.isFinite(nx) && Math.isFinite(ny) && Math.isFinite(nz)
        && Math.abs(nx * nx + ny * ny + nz * nz - 1) < 1e-5,
        "invalid mesh normal");
      final key = Math.round(x * 1e6) + ":" + Math.round(y * 1e6) + ":" + Math.round(z * 1e6);
      var vertexId = vertices.get(key);
      if (vertexId == null) {
        vertexId = next++;
        vertices.set(key, vertexId);
      }
      ids.push(vertexId);
    }
    final edges:Map<String, {count:Int, balance:Int}> = [];
    final faces:Map<String, Bool> = [];
    var volume = 0.0;
    final neighbours:Map<Int, Array<Int>> = [];
    for (i in 0...(mesh.indices.length / 3).toInt()) {
      final a = mesh.indices[i * 3];
      final b = mesh.indices[i * 3 + 1];
      final c = mesh.indices[i * 3 + 2];
      check(a >= 0 && b >= 0 && c >= 0 && a < ids.length && b < ids.length && c < ids.length, "invalid triangle index");
      final u = ids[a];
      final v = ids[b];
      final w = ids[c];
      check(u != v && v != w && w != u, "collapsed mesh triangle");
      final sorted = [u, v, w];
      sorted.sort((x, y) -> std.Comparison.compare(x, y));
      final face = sorted.join(":");
      check(!faces.exists(face), "duplicate mesh face");
      faces.set(face, true);
      final ap = a * 3;
      final bp = b * 3;
      final cp = c * 3;
      final ax = mesh.positions[ap];
      final ay = mesh.positions[ap + 1];
      final az = mesh.positions[ap + 2];
      final bx = mesh.positions[bp];
      final by = mesh.positions[bp + 1];
      final bz = mesh.positions[bp + 2];
      final cx = mesh.positions[cp];
      final cy = mesh.positions[cp + 1];
      final cz = mesh.positions[cp + 2];
      volume += (ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx)) / 6;
      for (pair in [[u, v], [v, w], [w, u]]) {
        final lo = Math.min(pair[0], pair[1]).toInt();
        final hi = Math.max(pair[0], pair[1]).toInt();
        final key = lo + ":" + hi;
        final edge = edges.get(key) ?? {count: 0, balance: 0};
        edges.set(key, {
          count: edge.count + 1,
          balance: edge.balance + (pair[0] == lo ? 1 : -1)
        });
        if (!neighbours.exists(pair[0])) neighbours.set(pair[0], []);
        neighbours.get(pair[0]).push(pair[1]);
      }
    }
    for (key => value in edges) {
      final edge = value;
      check(edge.count == 2, 'nonmanifold or open mesh edge $key: ${edge.count} faces');
      check(edge.balance == 0, 'inconsistent mesh winding at $key');
    }
    final seen:Map<Int, Bool> = [];
    final stack = [0];
    while (stack.length > 0) {
      final v = stack.pop();
      if (v == null || seen.exists(v)) continue;
      seen.set(v, true);
      final adj = neighbours.get(v);
      if (adj != null) {
        for (n in adj) {
          if (!seen.exists(n)) stack.push(n);
        }
      }
    }
    check(seen.keys().hasNext() && [for (k in seen.keys()) k].length == next, "disconnected mesh shells");
    check(next - [for (k in edges.keys()) k].length + [for (k in faces.keys()) k].length == 0,
      "bored hob must have genus-one topology");
    check(volume > 0, "mesh must be outward oriented");
    println('Hob mesh topology: vertices=$next triangles=${(mesh.indices.length/3).toInt()} signedVolumeMm3=$volume');
    return volume;
  }
  public static function run():Void {
    final scene = std.process.Environment.arguments().indexOf("scene");
    if (scene >= 0) {
      final data = materia.project.SceneArtifact
        .decode(std.fs.Files.read(std.process.Environment.arguments()[scene + 1]).unwrap());
      for (part in data.parts) {
        validate({
          positions: [for (i in 0...part.vertexCount * 3) part.vertices.getDouble(i * 8)],
          normals: [for (i in 0...part.vertexCount * 3) part.normals.getDouble(i * 8)],
          indices: [for (i in 0...part.indexCount) part.indices.getInt32(i * 4)]
        });
      }
      println('Hob scene mesh: $checks checks passed');
      return;
    }
    final reference = std.process.Environment.arguments().contains("reference");
    final cases = reference ? [{gashes: 12, rake: 0.0, starts: 1}] : [
      {gashes: 4, rake: 0.0, starts: 2},
      {gashes: 4, rake: 0.12, starts: 2},
      {gashes: 4, rake: -0.12, starts: 2}
    ];
    for (item in cases) {
      final spec = GearSpec(reference ? 0.3 : 1, reference ? 200 : 40, 8, Involute(20 * Math.PI / 180));
      final design = HobDesign(ConjugateRack.of(spec.profile()), item.starts, 32, item.gashes, item.rake);
      final tool = Hob.fromDesign(design, spec, 4, 16, false, true);
      final hob = Hob(tool.values().copy().setNumber("keywayWidth", 5));
      println('Hob mesh build: gashes=${item.gashes} rake=${item.rake}');
      _ = std.io.Stdio.stdout().flush();
      final shape = HobSolid.build(hob);
      defer shape.close();
      check(shape.solidCount() == 1, "mesh source must be a single fused solid");
      final mesh = HobMesh.fromShape(shape.shape, hob.parameterNumber("surfaceTolerance"));
      final volume = validate(mesh);
      check(Math.abs(volume - shape.volume()) / shape.volume() < 0.005,
        "mesh volume differs from CAD by more than 0.5 percent");
      for (i in 0...(mesh.positions.length / 3).toInt()) {
        check(mesh.positions[i * 3 + 2] >= -1e-7
          && mesh.positions[i * 3 + 2] <= 4 + 1e-7,
          "mesh crosses an end face");
      }
    }
    if (!reference) {
      // A fine hob's teeth are a run of alike faces, each bounded by the next; naming tells them apart without folding one
      // tooth's name into the next, so the names stay short however many teeth there are.
      final fine = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
      final fineTool = Hob.fromDesign(HobDesign(ConjugateRack.of(fine.profile()), 1, 32, 12), fine, 2, 16, false,
        false);
      println("Hob naming: fine hob, 12 gashes");
      _ = std.io.Stdio.stdout().flush();
      final fineSolid = HobSolid.build(Hob(fineTool.values()));
      var longest = 0;
      for (name in fineSolid.shape.elementNames(CadKit.ShapeKind.Face)) {
        if (name.codePointCount() > longest) {
          longest =
            name.codePointCount();
        }
      }
      fineSolid.close();
      check(longest < 4000, 'fine hob face names grew to $longest characters');
    }
    println('Hob mesh: $checks checks passed');
  }
}
