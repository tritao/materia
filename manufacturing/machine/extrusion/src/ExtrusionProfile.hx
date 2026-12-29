package materia.machine.extrusion;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.machine.component.PartRecordings;
import materia.machine.extrusion.ExtrusionCatalog.ExtrusionProfileSpec;
import materia.machine.extrusion.ExtrusionCatalog.ExtrusionSeries;
import materia.machine.structural.FrameAssembly.SectionBounds;
import materia.machine.structural.FrameAssembly.StructuralProfile;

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
    final source = ExtrusionCatalog.catalog().get(designation);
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
    final a = Math.max(width, height) - 2 * series.depth;
    final b = Math.min(width, height) - 2 * series.depth;
    if (!(a > 0) || !(b > 0)) return 0.0;
    final core = a * b * b * b * (1.0 / 3 - 0.21 * b / a * (1 - b * b * b * b / (12 * a * a * a * a)));
    final bores = spec.columns * spec.rows * Math.PI / 32 * Math.pow(series.bore, 4);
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
    final count = slotCount(face);
    if (!isOpen(face) || slot < 0 || slot >= count || !Math.isFinite(distance))
      throw "Invalid extrusion slot or distance";
    final offset = (slot + 0.5) * series.grid - count * series.grid / 2;
    final p = sectionPoint(face, offset, 0);
    final angle = (face - 1) * Math.PI / 2;
    return AssemblyFrame(p.x, p.y, distance, 0, 0, Math.sin(angle / 2), Math.cos(angle / 2));
  }

  /** Map across-slot coordinate and inward depth onto a face. */
  public function sectionPoint(face:Int, across:Float, depth:Float):Vector return switch face {
    case 0: Vector(width / 2 - depth, -across);
    case 1: Vector(across, height / 2 - depth);
    case 2: Vector(-width / 2 + depth, across);
    case 3: Vector(-across, -height / 2 + depth);
    default: throw "Invalid extrusion face";
  };

  /** Polygon for an independently constructed tapered chamber. A narrow floor leaves diagonal
   * webs connecting the cell core and corners. Type-B has a sloping lip underside.
   */
  public function chamber(open:Bool):Array<Vector> {
    final a = series.opening / 2;
    final b = series.undercut / 2;
    final shoulder = series.lip + (series.depth - series.lip) * 0.25;
    final upper = series.id.startsWith("B") ? series.lip + 0.15 * (b - a) : series.lip;
    final points = open
      ? [Vector(-a, -0.1), Vector(a, -0.1), Vector(a, series.lip)]
      : [Vector(-a, series.lip), Vector(a, series.lip)];
    points.push(Vector(b, upper));
    points.push(Vector(b, shoulder));
    points.push(Vector(a * 0.65, series.depth));
    points.push(Vector(-a * 0.65, series.depth));
    points.push(Vector(-b, shoulder));
    points.push(Vector(-b, upper));
    if (open) points.push(Vector(-a, series.lip));
    return points;
  }

  public function geometry(length:Float):Part {
    if (!Math.isFinite(length) || length <= 0) throw "Extrusion length must be finite and positive";
    if (SupplierExtrusions.has(spec.designation)) return SupplierExtrusions.geometry(spec.designation, length);
    return PartRecordings.evaluate(b -> {
      final body = b.block(width, height, length);
      final tools:Array<Feature> = [];
      // Numbered as the member's slot connectors are, so a wall's name says which slot it bounds.
      for (face in 0...4) {
        for (index in 0...slotCount(face)) {
          final offset = (index + 0.5) * series.grid - slotCount(face) * series.grid / 2;
          final profile = b.polygon([for (p in chamber(isOpen(face))) sectionPoint(face, offset + p.x, p.y)],
            Plane.XY().offset(-0.1));
          tools.push(b.label(b.extrude(profile, length + 0.2), 'slot-$face-$index'));
        }
      }
      for (x in 0...spec.columns) {
        for (y in 0...spec.rows) {
          tools.push(b.label(b.cylinderZ(series.bore / 2, -0.1, length + 0.1,
            (x + 0.5) * series.grid - width / 2, (y + 0.5) * series.grid - height / 2), 'bore-$x-$y'));
        }
      }
      return b.cutAll(body, tools);
    });
  }
}
