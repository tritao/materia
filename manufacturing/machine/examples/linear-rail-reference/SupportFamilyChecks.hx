import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.PartRecordings;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.VallderSupportData;
class SupportFamilyChecks {
  public static function main():Void {
    final rows:Array<std.json.JsonValue> = [];
    for (model in VallderSupportData.models().concat(["FK17", "FF17"])) {
      final s = VallderSupportData.get(model);
      final path = materia.machine.catalog.SupplierLibraries.vallder() + "/cad/assets/" + s.sha256 + ".step";
      if (materia.machine.catalog.PinnedCad.sha256(path) != s.sha256) throw "Unreviewed support: " + model;
      final part = (model == "FK17"
        || model == "FF17") ? Part(materia.cad.Shape.importStep(path)) : ScrewSupportUnit.model(model,
        "vallder").geometry();
      final holes:Array<{position:Array<Float>, overlapMm3:Float, controlMm3:Float, pass:Bool}> = [];
      final positions:Array<Vector> = [];
      if (s.base) {
        for (x in [-s.pitch / 2, s.pitch / 2]) {
          for (z in (s.longitudinalPitch == 0 ? [0.0] : [
            -s.longitudinalPitch / 2,
            s.longitudinalPitch / 2
          ])) {
            positions.push(Vector(x,
              0,
              z));
          }
        }
      } else {
        final offset = s.pitch / Math.sqrt(8);
        for (x in [-offset, offset]) {
          for (y in [-offset, offset]) positions.push(Vector(x, y, 0));
        }
      }
      for (p in positions) {
        final tool = PartRecordings.evaluate(b -> s.base
          ? b.cylinderAlong(Vector(p.x, 0, p.z), Vector.Y(), s.clearance / 2 - 0.03, -s.shaftHeight - 1,
          s.height - s.shaftHeight + 1)
          : b.cylinderZ(s.clearance / 2 - 0.03, 1, s.height - 1, p.x, p.y));
        final hit = part.intersect(tool);
        final volume = hit.volume();
        hit.close();
        tool.close();
        final wall = PartRecordings.evaluate(b -> s.base
          ? b.cylinderAlong(Vector(p.x + s.counterbore / 2 + 1, 0, p.z), Vector.Y(), 0.6, -s.shaftHeight + 0.5,
          -s.shaftHeight + 2)
          : b.cylinderZ(0.6, 1, s.height - 1, p.x + 4, p.y));
        final control = part.intersect(wall);
        final material = control.volume();
        control.close();
        wall.close();
        holes.push({
          position: [p.x, p.y, p.z],
          overlapMm3: volume,
          controlMm3: material,
          pass: volume < 0.001 && material > 0.01
        });
      }
      final probe = PartRecordings.evaluate(b -> b.cylinderZ(s.bore / 2 - 0.03, -0.5, 0.5));
      final common = part.intersect(probe);
      final shaft = common.volume();
      common.close();
      probe.close();
      var failed = false;
      for (h in holes) {
        if (!h.pass) failed = true;
      }
      if (failed != (model == "FK17"
        || model == "FF17") || shaft > 0.001) {
        throw "Unexpected support probe result: " + model;
      }
      rows.push(materia.project.CanonicalJson.toJsonValue({
        model: model,
        sha256: s.sha256,
        boreProbeMm3: shaft,
        holes: holes
      }));
      part.close();
    }
    std.fs.Files.writeText(materia.machine.catalog.SupplierLibraries.vallder() + "/support-bore-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(rows), "  ")).unwrap();
    trace("Support bore probe report written");
  }
}
