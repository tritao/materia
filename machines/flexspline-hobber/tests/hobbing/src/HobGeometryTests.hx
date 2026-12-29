import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.machine.component.PartRecordings;
import materia.machine.hobbing.Hob;

class HobGeometryTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function probeVolume(shape:materia.cad.modeling.Part, x:Float, y:Float, z:Float):Float {
    final probe = PartRecordings.evaluate(b -> b.sphere(materia.cad.modeling.Vector(x, y, z), 0.01));
    defer probe.close();
    final common = shape.combine(probe, materia.cad.modeling.Mode.Intersect);
    final volume = common.volume();
    common.close();
    return volume;
  }
  public static function run():Void {
    final reference = std.process.Environment.arguments().contains("reference");
    final short = std.process.Environment.arguments().contains("short");
    final spec = reference ? GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180)) : GearSpec(1, 40, 4,
      Involute(20 * Math.PI / 180));
    final starts = std.process.Environment.arguments().contains("two-start") ? 2 : 1;
    final rake = std.process.Environment.arguments().contains("rake") ? 0.12 : 0.0;
    final design = HobDesign(ConjugateRack.of(spec.profile()), starts, 32, reference ? 12 : 4, rake);
    var hob = Hob.fromDesign(design, spec, short ? 8 : 40, 16, true);
    if (std.process.Environment.arguments().contains("keyed")) {
      hob =
        Hob(hob.values().copy().setNumber("keywayWidth", 5));
    }
    for (g in 0...design.gashes) {
      for (thread in 0...design.starts) {
        for (turn in [-1, 0, 1]) {
          final edge = design.rakeFaceRegion(g, thread, turn);
          final section = design.relievedFaceRegion(g, thread, turn, 0, 0);
          for (i in 0...edge.length) {
            check(edge[i].x == section[i].x && edge[i].y == section[i].y
              && edge[i].z == section[i].z,
              "CAD front section differs from cutting edge");
          }
        }
      }
    }
    final started = std.time.Clock.unixTime();
    println("HOB_DETAIL_BUILD_START reference=" + reference + " short=" + short);
    _ = std.io.Stdio.stdout().flush();
    final input = std.process.Environment.variable("HOB_DETAIL_INPUT_STEP");
    final shape = input == null
      ? hob.geometry(Preview) : materia.cad.modeling.Part(materia.cad.Shape.importStep(input));
    var edgeError = 0.0;
    var ownsShape = true;
    defer {
      if (ownsShape) shape.close();
    }
    final envelope = hob.geometry(Envelope);
    final volume = shape.volume();
    final bounds = shape.shape.bounds();
    check(shape.solidCount() == 1, "detailed hob must be one connected solid");
    check(volume > 0 && volume < envelope.volume(), "teeth and gashes must remove stock from the blank");
    envelope.close();
    check(Math.abs(bounds.get_min().get_z()) < 1e-5
      && Math.abs(bounds.get_max().get_z() - hob.parameterNumber("height")) < 1e-5,
      "hob end faces must be clipped at mounting datums");
    check(probeVolume(shape, 0, 0, hob.parameterNumber("height") / 2) < 1e-10, "actual axial bore is open");
    if (hob.parameterNumber("keywayWidth") > 0) {
      check(probeVolume(shape,
        0,
        hob.parameterNumber("bore") / 2 + hob.parameterNumber("keywayDepth") / 2,
        hob.parameterNumber("height") / 2) < 1e-10,
        "actual keyway clears the key crown");
      check(probeVolume(shape,
        hob.parameterNumber("keywayWidth") / 2 + 1,
        hob.parameterNumber("bore") / 2 + 0.2,
        hob.parameterNumber("height") / 2) > 4.18e-6,
        "keyway leaves adjacent hub material");
    }
    final land = 2 * Math.PI / design.gashes * hob.parameterNumber("landFraction");
    final back = design.relievedFaceRegion(0,
      0,
      0,
      land / 2,
      0);
    var tip = back[0];
    for (p in back) {
      if (p.x * p.x + p.y * p.y > tip.x * tip.x + tip.y * tip.y) tip = p;
    }
    check(probeVolume(shape, tip.x, tip.y, tip.z + hob.parameterNumber("height") / 2) < 1e-10,
      "back of land actually clears the unrelieved cutting surface");
    if (short) {
      final edges:Array<materia.cad.Shape> = [];
      for (i in 0...shape.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        edges.push(shape.shape.subshape(CadKit.ShapeKind.Edge,
          i));
      }
      final boundary = materia.cad.Shape.compound(edges);
      for (edge in edges) edge.close();
      defer boundary.close();
      for (g in 0...2) {
        final expected = design.rakeFaceRegion(g);
        for (sample in 0...8) {
          final p = expected[(sample * (expected.length - 1) / 8).toInt()];
          final line = materia.cad.modeling.Curve.line(materia.cad.modeling.Vector(p.x, p.y,
            p.z + hob.parameterNumber("height") / 2),
            materia.cad.modeling.Vector(p.x, p.y, p.z + hob.parameterNumber("height") / 2 + 1));
          final vertex = line.shape.subshape(CadKit.ShapeKind.Vertex, 0);
          line.close();
          final distance = vertex.distance(boundary);
          vertex.close();
          edgeError = Math.max(edgeError, distance);
          check(distance <= hob.parameterNumber("edgeTolerance") * 1.1 + 1e-6,
            'CAD edge differs from cutting edge by $distance mm');
        }
      }
    }
    final report = {
      reference: reference,
      short: short,
      seconds: std.time.Clock.unixTime() - started,
      volumeMm3: volume,
      maxSampledCadEdgeErrorMm: edgeError,
      assertions: checks,
      importedStep: input
    };
    println("HOB_DETAIL_PASS " + materia.project.CanonicalJson.write(report));
    _ = std.io.Stdio.stdout().flush();
    final out = std.process.Environment.variable("HOB_DETAIL_EVIDENCE");
    if (out != null) {
      std.fs.Files.writeText(out + "/result.json", materia.project.CanonicalJson.write(report)).unwrap();
      if (input == null) shape.shape.exportStep(out + "/hob.step");
      if (std.process.Environment.variable("HOB_DETAIL_EXPORT_MESH") == "1") {
        println("HOB_DETAIL_MESH_START");
        _ = std.io.Stdio.stdout().flush();
        final rendered = materia.machine.assembly.AssemblyPreview.part("hob",
          "Detailed conjugate-rack hob",
          shape,
          hob.materialId,
          {deflection: 0.01});
        ownsShape = false;
        std.fs.Files.write(out + "/hob.mtrg",
          materia.project.SceneArtifact.encode({lengthUnit: "mm", metresPerUnit: 0.001, parts: [rendered]})).unwrap();
      }
    }
    println("HOB_DETAIL_COMPLETE seconds=" + (std.time.Clock.unixTime() - started));
  }
}
