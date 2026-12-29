import materia.cad.PlanarRegion;
import materia.cad.Shape;

/** Extract exact line/arc running sections between holes; never scale another rail. */
class HgReferenceAudit {
  public static function main():Void {
    final cache = materia.machine.catalog.SupplierLibraries.hg();
    final rows:Array<std.json.JsonValue> = [];
    for (size in [15, 20, 25, 30, 35, 45]) {
      for (prefix in ["HGR", "HGH", "HGW"]) {
        final model = prefix + size + (if (prefix == "HGR") "R" else if (prefix == "HGH") "CA" else "CC");
        final path = materia.machine.catalog.SupplierLibraries.asset(cache,
          materia.machine.motion.HgReferenceData.hash(model));
        final raw = Shape.importStep(path);
        final b = raw.bounds();
        final fields = [
          std.json.JsonField("model", materia.project.CanonicalJson.toJsonValue(model)),
          std.json.JsonField("sha256",
            materia.project.CanonicalJson.toJsonValue(materia.machine.catalog.PinnedCad.sha256(path))),
          std.json.JsonField("min", materia.project.CanonicalJson.toJsonValue([
            b.get_min().get_x(),
            b.get_min().get_y(),
            b.get_min().get_z()
          ])),
          std.json.JsonField("max", materia.project.CanonicalJson.toJsonValue([
            b.get_max().get_x(),
            b.get_max().get_y(),
            b.get_max().get_z()
          ])),
          std.json.JsonField("volume", materia.project.CanonicalJson.toJsonValue(raw.volume())),
          std.json.JsonField("valid",
            materia.project.CanonicalJson.toJsonValue(CadKit.shapeValidChecked(raw.borrowHandle()) != 0))
        ];
        if (prefix == "HGR") {
          // Raw rails are centred longitudinally. Z=10 is between between the reference holes.
          final region = PlanarRegion.section(raw, 10);
          final loops = region.loops();
          if (loops.length != 1 || !loops[0].outer) throw model + ": section crosses a bore or multiple regions";
          final segments:Array<Array<Float>> = [];
          for (s in loops[0].segments) {
            final mid = s.pointAt(0.5);
            segments.push(s.arc ? [s.x0, s.y0, s.x1, s.y1, mid.x, mid.y] : [s.x0, s.y0, s.x1, s.y1]);
          }
          fields.push(std.json.JsonField("section", materia.project.CanonicalJson.toJsonValue(segments)));
          region.close();
        }
        rows.push(std.json.JsonValue.Object(std.json.JsonObject.of(fields)));
        raw.close();
      }
    }
    std.fs.Files.writeText(cache + "geometry-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(rows), "  ")).unwrap();
    trace("Audited 18 HG references and extracted six exact rail sections");
  }
}
