import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.PartRecordings;
import machinekit.motion.ScrewSupportUnit;
import machinekit.motion.VallderSupportData;
class SupportFamilyChecks {
  public static function main():Void {
    var rows:Array<std.json.JsonValue> = [];
    for (model in VallderSupportData.models().concat(["FK17", "FF17"])) {
      var s = VallderSupportData.get(model),
        path = machinekit.catalog.SupplierLibraries.vallder() + "/cad/assets/" + s.sha256 + ".step";
      if (machinekit.catalog.PinnedCad.sha256(path) != s.sha256) throw "Unreviewed support: " + model;
      var part = (model == "FK17"
        || model == "FF17") ? new Part(cadkit.Shape.importStep(path)) : ScrewSupportUnit.model(model,
        "vallder").geometry(),
        holes:Array<{position:Array<Float>, overlapMm3:Float, controlMm3:Float, pass:Bool}> = [];
      var positions:Array<Vector> = [];
      if (s.base) {
        for (x in [-s.pitch / 2, s.pitch / 2]) {
          for (z in (s.longitudinalPitch == 0 ? [0.0] : [
            -s.longitudinalPitch / 2,
            s.longitudinalPitch / 2
          ])) {
            positions.push(new Vector(x,
              0,
              z));
          }
        }
      } else {
        var offset = s.pitch / Math.sqrt(8);
        for (x in [-offset, offset]) {
          for (y in [-offset, offset]) positions.push(new Vector(x, y, 0));
        }
      }
      for (p in positions) {
        var tool = PartRecordings.evaluate(b -> s.base
          ? b.cylinderAlong(new Vector(p.x, 0, p.z), Vector.Y(), s.clearance / 2 - 0.03, -s.shaftHeight - 1,
          s.height - s.shaftHeight + 1)
          : b.cylinderZ(s.clearance / 2 - 0.03, 1, s.height - 1, p.x, p.y));
        var hit = part.intersect(tool), volume = hit.volume();
        hit.close();
        tool.close();
        var wall = PartRecordings.evaluate(b -> s.base
          ? b.cylinderAlong(new Vector(p.x + s.counterbore / 2 + 1, 0, p.z), Vector.Y(), 0.6, -s.shaftHeight + 0.5,
          -s.shaftHeight + 2)
          : b.cylinderZ(0.6, 1, s.height - 1, p.x + 4, p.y));
        var control = part.intersect(wall), material = control.volume();
        control.close();
        wall.close();
        holes.push({
          position: [p.x, p.y, p.z],
          overlapMm3: volume,
          controlMm3: material,
          pass: volume < 0.001 && material > 0.01
        });
      }
      var probe = PartRecordings.evaluate(b -> b.cylinderZ(s.bore / 2 - 0.03, -0.5, 0.5)),
        common = part.intersect(probe),
        shaft = common.volume();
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
    std.fs.Files.writeText(machinekit.catalog.SupplierLibraries.vallder() + "/support-bore-checks.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(rows), "  ")).unwrap();
    trace("Support bore probe report written");
  }
}
