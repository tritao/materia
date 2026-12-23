package machinekit.extrusion;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.Solids;
import machinekit.extrusion.ExtrusionCatalog.ExtrusionProfileSpec;
import machinekit.extrusion.ExtrusionCatalog.ExtrusionSeries;
import machinekit.structural.FrameAssembly.SectionBounds;
import machinekit.structural.FrameAssembly.StructuralProfile;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Centred XY cross-section, extruded along +Z. Generic sections simplify corners and webs;
 * supplier sections preserve their pinned CAD boundaries.
 * Separate from the legacy proportional TSlotExtrusion and MISUMI dimensions.
 */
class ExtrusionProfile implements StructuralProfile {
  public final spec:ExtrusionProfileSpec;
  public final series:ExtrusionSeries;
  public final width:Float;
  public final height:Float;

  public function new(designation:String = "I5-1x1") {
    var source = ExtrusionCatalog.catalog().get(designation);
    spec = {
      designation: source.designation,
      series: source.series,
      columns: source.columns,
      rows: source.rows,
      openFaces: source.openFaces
    };
    series = ExtrusionCatalog.series(spec.series);
    width = spec.columns * series.grid;
    height = spec.rows * series.grid;
  }

  /** Conservative solid-core estimate inside the slot depth, less cell bores. */
  public function torsionConstant():Float {
    var a = Math.max(width, height) - 2 * series.depth, b = Math.min(width, height) - 2 * series.depth;
    if (!(a > 0) || !(b > 0)) return 0.0;
    var core = a * b * b * b * (1.0 / 3 - 0.21 * b / a * (1 - b * b * b * b / (12 * a * a * a * a)));
    var bores = spec.columns * spec.rows * Math.PI / 32 * Math.pow(series.bore, 4);
    return Math.max(0.0, core - bores);
  }

  public function profileDesignation():String return spec.designation;
  public function profileDescription():String return SupplierExtrusions.has(spec.designation)
    ? 'Motedis ${width}x${height} I-Type slot 5 (nominal supplier CAD section)'
    : '${spec.series} aluminium extrusion ${width}x${height} (approximate section)';
  public function sectionBounds():SectionBounds return {
    minX: -width / 2,
    maxX: width / 2,
    minY: -height / 2,
    maxY: height / 2
  };
  public function slotCount(face:Int):Int {
    if (face < 0 || face > 3) throw "Extrusion face must be 0 (+X), 1 (+Y), 2 (-X), or 3 (-Y)";
    return face % 2 == 0 ? spec.rows : spec.columns;
  }
  public function isOpen(face:Int):Bool {
    slotCount(face);
    return (spec.openFaces & (1 << face)) != 0;
  }

  /** Frame +Y points out of the face, +Z follows stock length, slots numbered in local +X.
   * The same frame places nuts and brackets: their mount frame is the identity.
   */
  public function slotFrame(face:Int, slot:Int, distance:Float):AssemblyFrame {
    var count = slotCount(face);
    if (!isOpen(face) || slot < 0 || slot >= count || !Math.isFinite(distance))
      throw "Invalid extrusion slot or distance";
    var offset = (slot + 0.5) * series.grid - count * series.grid / 2;
    var p = sectionPoint(face, offset, 0);
    var angle = (face - 1) * Math.PI / 2;
    return new AssemblyFrame(p.x, p.y, distance, 0, 0, Math.sin(angle / 2), Math.cos(angle / 2));
  }

  /** Map across-slot coordinate and inward depth onto a face. */
  public function sectionPoint(face:Int, across:Float, depth:Float):Vector return switch face {
    case 0: new Vector(width / 2 - depth, -across);
    case 1: new Vector(across, height / 2 - depth);
    case 2: new Vector(-width / 2 + depth, across);
    case 3: new Vector(-across, -height / 2 + depth);
    default: throw "Invalid extrusion face";
  };

  /** Polygon for an independently constructed tapered chamber. A narrow floor leaves diagonal
   * webs connecting the cell core and corners. Type-B has a sloping lip underside.
   */
  public function chamber(open:Bool):Array<Vector> {
    var a = series.opening / 2, b = series.undercut / 2;
    var shoulder = series.lip + (series.depth - series.lip) * 0.25;
    var upper = series.id.charAt(0) == "B" ? series.lip + 0.15 * (b - a) : series.lip;
    var points = open
      ? [new Vector(-a, -0.1), new Vector(a, -0.1), new Vector(a, series.lip)]
      : [new Vector(-a, series.lip), new Vector(a, series.lip)];
    points.push(new Vector(b, upper));
    points.push(new Vector(b, shoulder));
    points.push(new Vector(a * 0.65, series.depth));
    points.push(new Vector(-a * 0.65, series.depth));
    points.push(new Vector(-b, shoulder));
    points.push(new Vector(-b, upper));
    if (open) points.push(new Vector(-a, series.lip));
    return points;
  }

  public function geometry(length:Float):Part {
    if (!Math.isFinite(length) || length <= 0) throw "Extrusion length must be finite and positive";
    if (SupplierExtrusions.has(spec.designation)) return SupplierExtrusions.geometry(spec.designation, length);
    return Solids.building([], owned -> {
      var body = Part.box(width, height, length);
      owned.push(body);
      var tools:Array<Part> = [];
      // Each cutter tags the walls it leaves; without a tag the walls of every slot would share their names.
      function cutter(solid:Part, tag:String):Void {
        defer solid.close();
        var tagged = solid.named(tag);
        owned.push(tagged);
        tools.push(tagged);
      }
      // Numbered as the member's slot connectors are, so a wall's name says which slot it bounds.
      for (face in 0...4) for (index in 0...slotCount(face)) {
        var offset = (index + 0.5) * series.grid - slotCount(face) * series.grid / 2;
        cutter(Part.prism([for (p in chamber(isOpen(face))) sectionPoint(face, offset + p.x, p.y)],
          -0.1, length + 0.1), 'slot-$face-$index');
      }
      for (x in 0...spec.columns) for (y in 0...spec.rows) {
        cutter(Part.cylinderSpan(series.bore / 2, -0.1, length + 0.1,
          (x + 0.5) * series.grid - width / 2, (y + 0.5) * series.grid - height / 2), 'bore-$x-$y');
      }
      return Solids.cut(body, tools);
    });
  }
}
