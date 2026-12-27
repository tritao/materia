package machinekit.extrusion;

import cadkit.modeling.Curve;
import cadkit.modeling.Part;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import machinekit.catalog.CatalogMetadata;
import machinekit.catalog.MotedisCatalog;
import machinekit.catalog.MotedisCatalog.MotedisProduct;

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
    var info = SupplierSectionData.info(id);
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
    var curves:Array<Curve> = [], wires:Array<Curve> = [], sketch:Null<Sketch> = null;
    function close():Void {
      var currentSketch = sketch;
      currentSketch?.close();
      for (wire in wires) wire.close();
      for (curve in curves) curve.close();
    }
    defer close();
    // The pinned section data fixes the order of loops and segments, so their numbers name the same walls at any length.
    var loops = SupplierSectionData.loops(id);
    for (index in 0...loops.length) {
      var loop = loops[index], boundary = index == 0 ? "outline" : 'cavity$index';
      var segments:Array<Curve> = [];
      for (step in 0...loop.length) {
        var segment = loop[step];
        var start = new Vector(segment[0], segment[1]);
        var curve = segment.length == 4
          ? Curve.line(start, new Vector(segment[2], segment[3]))
          : Curve.arc(start, new Vector(segment[2], segment[3]), new Vector(segment[4], segment[5]));
        var wall = Curve.named(curve, '$boundary.$step');
        curves.push(wall);
        segments.push(wall);
      }
      wires.push(Curve.wire(segments));
    }
    sketch = Sketch.face(wires[0], wires.slice(1));
    var result = sketch.extrude(length);
    return result;
  }
}
