package materia.machine.extrusion;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.machine.catalog.CatalogMetadata;
import materia.machine.catalog.MotedisCatalog;
import materia.machine.catalog.MotedisCatalog.MotedisProduct;

/** Nominal manufacturer CAD sections. This verifies section geometry, not tolerances,
 * alloy, load ratings, accessory fit certification or a supplier purchasing specification.
 */
class SupplierExtrusions {
  /** Only exact product-to-recipe matches are offered as verified native geometry. */
  public static function geometryPartId(row:MotedisProduct):Null<String> {
    for (id in SupplierSectionData.ids()) {
      if (SupplierSectionData.info(id).productUrl == row.productUrl) {
        return "profile:"
          + id;
      }
    }
    return null;
  }

  public static function productForPartId(id:String):Null<MotedisProduct> {
    if (!id.startsWith("profile:MOTEDIS-")) return null;
    for (row in MotedisCatalog.all()) {
      if (geometryPartId(row) == id) return row;
    }
    return null;
  }

  public static function has(id:String):Bool return SupplierSectionData.ids().contains(id);

  public static function metadata(id:String):CatalogMetadata {
    final info = SupplierSectionData.info(id);
    return {
      source: info.cadUrl,
      sources: [info.productUrl],
      standard: null,
      standardEdition: null,
      dimensionKind: Nominal,
      conformance: ExactInterface,
      verifiedFields: ["width", "height", "slotPitch", "sectionBoundary", "bores", "crossSectionArea"]
    };
  }

  public static function geometry(id:String, length:Float):Part {
    if (!Math.isFinite(length) || length <= 0) throw "Extrusion length must be finite and positive";
    final curves:Array<Curve> = [];
    final wires:Array<Curve> = [];
    var sketch:Null<Sketch> = null;
    function close():Void {
      final currentSketch = sketch;
      currentSketch?.close();
      for (wire in wires) wire.close();
      for (curve in curves) curve.close();
    }
    defer close();
    // The pinned section data fixes the order of loops and segments, so their numbers name the same walls at any length.
    final loops = SupplierSectionData.loops(id);
    for (index in 0...loops.length) {
      final loop = loops[index];
      final boundary = index == 0 ? "outline" : 'cavity$index';
      final segments:Array<Curve> = [];
      for (step in 0...loop.length) {
        final segment = loop[step];
        final start = Vector(segment[0], segment[1]);
        final curve = segment.length == 4
          ? Curve.line(start, Vector(segment[2], segment[3]))
          : Curve.arc(start, Vector(segment[2], segment[3]), Vector(segment[4], segment[5]));
        final wall = Curve.named(curve, '$boundary.$step');
        curves.push(wall);
        segments.push(wall);
      }
      wires.push(Curve.wire(segments));
    }
    sketch = Sketch.face(wires[0], wires.slice(1));
    final result = sketch.extrude(length);
    return result;
  }
}
