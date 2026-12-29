import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.extrusion.SupplierExtrusions;
import materia.machine.extrusion.SupplierSectionData;
import std.crypto.Sha256;
import std.fs.Files;
import std.text.StringBuilder;

/** Independent solid comparison with the pinned original STEP, after origin normalization.
 * Fetch/verify inputs first with extract_supplier_sections.py --download --check.
 */
class SupplierCadVerification {
  static function main():Void {
    final report:Array<std.json.JsonValue> = [];
    for (id in SupplierSectionData.ids()) {
      final info = SupplierSectionData.info(id);
      final path = 'build/extrusion-supplier-research/$id.stp';
      final bytes = Files.read(path).unwrap();
      final digest = Sha256.digest(bytes);
      final hex = StringBuilder();
      for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
      if (hex.toString() != info.sha256) throw 'STEP checksum mismatch for $id';
      final imported = Part(Shape.importStep(path));
      final bounds = imported.shape.bounds();
      final min = bounds.get_min();
      final max = bounds.get_max();
      final centered = imported.translated(Vector(-(min.get_x() + max.get_x()) / 2,
        -(min.get_y() + max.get_y()) / 2, -min.get_z()));
      imported.close();
      final reference = id == "MOTEDIS-20x40-I5"
        ? centered.placed(Location(Plane(Vector(), Vector(0, 1, 0), Vector(0, 0, 1))))
        : centered;
      if (reference != centered) centered.close();
      final generated = SupplierExtrusions.geometry(id, max.get_z() - min.get_z());
      final rawVolume = reference.volume();
      final generatedVolume = generated.volume();
      final common = reference.intersect(generated);
      final difference = rawVolume + generatedVolume - 2 * common.volume();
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
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println("Supplier CAD: both reconstructed sections match pinned STEP solids within 1 ppm volume/symmetric difference");
  }
}
