import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.motion.HgReferenceData;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.project.SceneArtifact;

class HgFamilyChecks {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Void {
    final rows:Array<std.json.JsonValue> = [];
    final assembly = MachineAssembly();
    for (size in [15, 20, 25, 30, 35, 45]) {
      final model = "HGR" + size + "R";
      final rail = LinearRail.metric("HGH" + size + "CA", 237, LinearRail.MEASURED);
      final part = rail.geometry();
      check(part.solidCount() == 1 && part.volume() > 0, "Solid rail " + model);
      final reference = Part(LinearRailBlock.supplierCad(model));
      final lo = HgReferenceData.low(model);
      final hi = HgReferenceData.high(model);
      // Reference holes are symmetric; regenerate at exactly the reference positions for equivalence.
      final referenceLength = hi[2] - lo[2];
      final shortRail = LinearRail.metric("HGH" + size + "CA",
        referenceLength,
        LinearRail.MEASURED);
      shortRail.holePositions.truncate(0);
      final pitch = shortRail.spec.railHolePitch;
      final first = referenceLength / 2 - Math.floor(referenceLength / 2 / pitch) * pitch;
      for (i in 0...(referenceLength / pitch).toInt() + 1) {
        if (first + i * pitch
          < referenceLength) {
          shortRail.holePositions.push(first + i * pitch);
        }
      }
      final generated = shortRail.geometry();
      final translated = reference.translated(Vector(0, 0, -lo[2]));
      reference.close();
      final missing = translated.subtract(generated);
      final extra = generated.subtract(translated);
      final difference = missing.volume() + extra.volume();
      // HGR20 supplier STEP d6 vs table d6.1: documented discrepancy, not geometry scaling.
      final expected = size
        == 20 ? shortRail.holePositions.length * Math.PI * (6.1 * 6.1 - 6 * 6) / 4 * (17.5 - 8.5) : 0.0;
      check(Math.abs(difference - expected) < 0.05, "Rail source equivalence " + model + ": " + difference);
      missing.close();
      extra.close();
      translated.close();
      generated.close();
      for (z in rail.holePositions) {
        final tool = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(0, 0, z), Vector.Y(),
          rail.spec.railBore.through / 2 - 0.02, -rail.spec.railHeight - 1, 1));
        final common = part.intersect(tool);
        check(common.volume() < 0.001, "Rail drill axes " + model);
        common.close();
        tool.close();
      }
      assembly.addComponent(model, rail, F.translation((size - 15) * 15, 0, 0));
      for (prefix in ["HGH", "HGW"]) {
        final name = prefix + size + (prefix == "HGH" ? "CA" : "CC");
        final block = LinearRailBlock.metric(name,
          LinearRailBlock.SUPPLIER);
        final body = block.geometry();
        check(body.volume() > 0, "Detailed block " + name);
        final position = prefix == "HGH" ? 60.0 : 160.0;
        final posed = body.translated(Vector(0,
          0, position));
        final common = part.intersect(posed);
        final overlap = common.volume();
        check(overlap < 0.01, "Matching running section " + name + ": " + overlap);
        common.close();
        posed.close();
        for (c in block.connectors()) {
          if (c.name.startsWith("mount")) {
            final top = block.spec.blockHeight - block.spec.railHeight;
            // Probe the centre of each tapped hole, with positive material control alongside it.
            final bore = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(c.frame.x, 0,
              c.frame.z), Vector.Y(), 0.8, top - 2, top + 1));
            final hit = body.intersect(bore);
            check(hit.volume() < 0.001, "Mount axis " + name + " " + c.name);
            hit.close();
            bore.close();
            final wall = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(c.frame.x
              + (c.frame.x > 0 ? -8 : 8), 0, c.frame.z), Vector.Y(), 1, top - 2, top - 0.5));
            final solid = body.intersect(wall);
            check(solid.volume() > 0.1, "Mount material control " + name);
            solid.close();
            wall.close();
          }
        }
        check(prefix != "HGW" || block.mountThreadDepth() == null, "Unknown HGW thread depth");
        assembly.addComponent(name, block, F.translation((size - 15) * 15, 0, position));
        rows.push(materia.project.CanonicalJson.toJsonValue({
          model: name,
          rail: model,
          overlapMm3: overlap,
          threadDepth: block.mountThreadDepth()
        }));
        body.close();
      }
      rows.push(materia.project.CanonicalJson.toJsonValue({model: model, referenceDifferenceMm3: difference}));
      part.close();
    }
    final output = std.process.Environment.variable("MATERIA_ROOT") + "/build/suppliers/vallder/hg-reference/";
    std.fs.Files.writeText(output + "family-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({checks: checks, models: rows}),
      "  ")).unwrap();
    std.fs.Files.write(output + "family.mtrg",
      SceneArtifact.encode(AssemblyPreview.scene(assembly, "HG reference family"))).unwrap();
    trace(checks + " HG family geometry, bore and interface checks passed");
  }
}
