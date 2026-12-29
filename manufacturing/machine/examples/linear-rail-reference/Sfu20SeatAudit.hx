import CadKit;
import materia.machine.motion.ScrewSupportUnit;
class Sfu20SeatAudit {
  public static function main():Void {
    final rows:Array<std.json.JsonValue> = [];
    for (model in ["BK15", "BF15"]) {
      final component = ScrewSupportUnit.model(model,
        "vallder");
      final part = component.geometry();
      final s = part.shape;
      final solids:Array<{index:Int, volume:Float, min:Array<Float>, max:Array<Float>}> = [];
      for (i in 0...s.subshapeCount(CadKit.ShapeKind.Solid)) {
        final solid = s.subshape(CadKit.ShapeKind.Solid, i);
        final b = solid.bounds();
        solids.push({
          index: i,
          volume: solid.volume(),
          min: [b.get_min().get_x(), b.get_min().get_y(), b.get_min().get_z()],
          max: [b.get_max().get_x(), b.get_max().get_y(), b.get_max().get_z()]
        });
        solid.close();
      }
      final expected = model == "BK15" ? [
        {index: 11, lo: -7.5, hi: 1.5},
        {index: 7, lo: 1.5, hi: 10.5},
        {index: 25, lo: -14.0, hi: -7.5},
        {index: 26, lo: 10.5, hi: 20.0}
      ] : [{
        index: 7,
        lo: -4.5,
        hi: 4.5
      }];
      for (e in expected) {
        final solid = s.subshape(CadKit.ShapeKind.Solid, e.index);
        final b = solid.bounds();
        if (Math.abs(b.get_min().get_z() - e.lo) > 1e-6
          || Math.abs(b.get_max().get_z() - e.hi) > 1e-6) {
          throw "Support seating changed: " + model;
        }
        solid.close();
      }
      final source = component.sourceOf("Vallder");
      if (source == null) throw "No Vallder source for " + model;
      rows.push(materia.project.CanonicalJson.toJsonValue({model: model, sha256: source.cadSha256, solids: solids}));
      part.close();
    }
    std.fs.Files.writeText(std.process.Environment.variable("MATERIA_ROOT")
      + "/build/suppliers/vallder/sfu20-seat-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(rows), "  ")).unwrap();
  }
}
