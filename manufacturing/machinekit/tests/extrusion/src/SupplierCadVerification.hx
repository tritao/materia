import CadKit;
import cadkit.Shape;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.extrusion.SupplierExtrusions;
import machinekit.extrusion.SupplierSectionData;
import std.crypto.Sha256;
import std.fs.Files;
import std.text.StringBuilder;

/** Independent solid comparison with the pinned original STEP, after origin normalization.
 * Fetch/verify inputs first with extract_supplier_sections.py --download --check.
 */
class SupplierCadVerification {
  static function main():Void {
    var report:Array<std.json.JsonValue> = [];
    for (id in SupplierSectionData.ids()) {
      var info = SupplierSectionData.info(id);
      var path = 'build/extrusion-supplier-research/$id.stp';
      var bytes = Files.read(path).unwrap();
      var digest = Sha256.digest(bytes), hex = new StringBuilder();
      for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
      if (hex.toString() != info.sha256) throw 'STEP checksum mismatch for $id';
      var imported = new Part(Shape.importStep(path));
      var bounds = imported.shape.bounds(), min = bounds.get_min(), max = bounds.get_max();
      var centered = imported.translated(new Vector(-(min.get_x() + max.get_x()) / 2,
        -(min.get_y() + max.get_y()) / 2, -min.get_z()));
      imported.close();
      var reference = id == "MOTEDIS-20x40-I5"
        ? centered.placed(new Location(new Plane(new Vector(), new Vector(0, 1, 0), new Vector(0, 0, 1))))
        : centered;
      if (reference != centered) centered.close();
      var generated = SupplierExtrusions.geometry(id, max.get_z() - min.get_z());
      var rawVolume = reference.volume(), generatedVolume = generated.volume();
      var common = reference.intersect(generated), difference = rawVolume + generatedVolume - 2 * common.volume();
      common.close();
      if (CadKit.shapeValidChecked(generated.shape.borrowHandle()) == 0 || generated.solidCount() != 1)
        throw 'Invalid supplier solid: $id';
      if (Math.abs(rawVolume - generatedVolume) / rawVolume > 1e-6 || Math.abs(difference) / rawVolume > 1e-6)
        throw 'Supplier geometry differs from STEP: $id, symmetric difference=$difference mm3, volume=$rawVolume mm3';
      report.push(materia.project.CanonicalJson.toJsonValue({
        id: id,
        source: info.cadUrl,
        sha256: info.sha256,
        sourceVolume: rawVolume,
        generatedVolume: generatedVolume,
        sectionArea: rawVolume / (max.get_z() - min.get_z()),
        symmetricDifference: Math.abs(difference),
        relativeTolerance: 1e-6
      }));
      reference.close();
      generated.close();
    }
    Files.writeText("build/extrusion-supplier-research/verification.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println("Supplier CAD: both reconstructed sections match pinned STEP solids within 1 ppm volume/symmetric difference");
  }
}
