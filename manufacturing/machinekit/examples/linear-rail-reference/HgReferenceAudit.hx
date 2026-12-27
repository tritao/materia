import cadkit.PlanarRegion;
import cadkit.Shape;

/** Extract exact line/arc running sections between holes; never scale another rail. */
class HgReferenceAudit {
  public static function main():Void {
    var cache = machinekit.catalog.SupplierLibraries.hg();
    var rows:Array<std.json.JsonValue> = [];
    for (size in [15, 20, 25, 30, 35, 45]) {
      for (prefix in ["HGR", "HGH", "HGW"]) {
        var model = prefix + size + (prefix == "HGR" ? "R" : prefix == "HGH" ? "CA" : "CC"),
          path = machinekit.catalog.SupplierLibraries.asset(cache, machinekit.motion.HgReferenceData.hash(model));
        var raw = Shape.importStep(path), b = raw.bounds();
        var fields = [
          new std.json.JsonField("model", materia.project.CanonicalJson.toJsonValue(model)),
          new std.json.JsonField("sha256",
            materia.project.CanonicalJson.toJsonValue(machinekit.catalog.PinnedCad.sha256(path))),
          new std.json.JsonField("min", materia.project.CanonicalJson.toJsonValue([
            b.get_min().get_x(),
            b.get_min().get_y(),
            b.get_min().get_z()
          ])),
          new std.json.JsonField("max", materia.project.CanonicalJson.toJsonValue([
            b.get_max().get_x(),
            b.get_max().get_y(),
            b.get_max().get_z()
          ])),
          new std.json.JsonField("volume", materia.project.CanonicalJson.toJsonValue(raw.volume())),
          new std.json.JsonField("valid",
            materia.project.CanonicalJson.toJsonValue(CadKit.shapeValidChecked(raw.borrowHandle()) != 0))
        ];
        if (prefix == "HGR") {
          // Raw rails are centred longitudinally. Z=10 is between between the reference holes.
          var region = PlanarRegion.section(raw, 10), loops = region.loops();
          if (loops.length != 1 || !loops[0].outer) throw model + ": section crosses a bore or multiple regions";
          var segments:Array<Array<Float>> = [];
          for (s in loops[0].segments) {
            var mid = s.pointAt(0.5);
            segments.push(s.arc ? [s.x0, s.y0, s.x1, s.y1, mid.x, mid.y] : [s.x0, s.y0, s.x1, s.y1]);
          }
          fields.push(new std.json.JsonField("section", materia.project.CanonicalJson.toJsonValue(segments)));
          region.close();
        }
        rows.push(std.json.JsonValue.Object(std.json.JsonObject.of(fields)));
        raw.close();
      }
    }
    std.fs.Files.writeText(cache + "geometry-audit.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(rows), "  ")).unwrap();
    trace("Audited 18 HG references and extracted six exact rail sections");
  }
}
