package materia.machine.hobbing;

import materia.cad.modeling.Curve;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.component.Solids;
import materia.assembly.AssemblyFrames as F;
import materia.spatial.Vec3;

/** Detailed B-rep from the generating cutter, not an ornamental thread texture.
    One comb-shaped land is lofted, then repeated by the exact gash screw transform.
    The solid carries no face names: it is tessellated for display and measured, and nothing refers to a face of a hob's
    thousands of tooth faces, so it is `DisplayOnly`: its booleans skip OCCT history and naming. */
class HobSolid {
  /** `part` as `DisplayOnly`, closing `part`. */
  static function bare(part:Part):Part return GeometryNamingPolicy.applyToPart(part, DisplayOnly);

  public static function retained(points:Array<Vec3>, tolerance:Float):Array<Int> {
    final keep:Map<Int, Bool> = [];
    keep.set(0, true);
    keep.set(points.length - 2, true);
    final stack = [{a: 0, b: points.length - 2}];
    while (stack.length > 0) {
      final segment = stack.pop();
      if (segment == null) throw "Missing hob curve segment";
      final a = points[segment.a];
      final b = points[segment.b];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final dz = b.z - a.z;
      final den = dx * dx + dy * dy + dz * dz;
      var worst = 0.0;
      var chosen = -1;
      for (i in segment.a + 1...segment.b) {
        final p = points[i];
        final t = den == 0
          ? 0 : Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy + (p.z - a.z) * dz) / den));
        final error = Math.sqrt(Math.pow(p.x - a.x - t * dx, 2) + Math.pow(p.y - a.y - t * dy,
          2) + Math.pow(p.z - a.z - t * dz,
          2));
        if (error > worst) {
          worst = error;
          chosen = i;
        }
      }
      if (worst > tolerance) {
        keep.set(chosen, true);
        stack.push({a: segment.a, b: chosen});
        stack.push({a: chosen, b: segment.b});
      }
    }
    return [for (i in 0...points.length - 1) if (keep.exists(i)) i];
  }
  public static function build(hob:Hob):Part {
    final d = hob.design;
    final length = hob.parameterNumber("height");
    final bore = hob.parameterNumber("bore");
    final land = 2 * Math.PI / d.gashes * hob.parameterNumber("landFraction");
    final relief = Math.tan(hob.parameterNumber("reliefAngle"));
    final edgeTolerance = hob.parameterNumber("edgeTolerance");
    final surfaceTolerance = hob.parameterNumber("surfaceTolerance");
    final radius = d.outsideDiameter / 2;
    final root = d.pitchDiameter / 2 - d.rootHeight;
    final drop = radius * land * relief;
    if (drop >= 0.9 * (radius - root)) throw "hob relief removes too much of the tooth land";
    var steps = Math.ceil(land / (2 * Math.acos(1 - surfaceTolerance / radius)));
    steps = Math.max(2, steps).toInt();
    if (steps > 128) throw "hob surface tolerance needs more than 128 land sections";
    final raw = [for (i in 0...steps + 1) d.relievedFaceRegion(0, 0, 0, land * i / steps, drop * i / steps)];
    final keep:Map<Int, Bool> = [];
    for (section in raw) {
      for (index in retained(section, edgeTolerance)) keep.set(index, true);
    }
    final indices = [for (i in 0...raw[0].length - 1) if (keep.exists(i)) i];
    final first = Math.floor(-length / (2 * d.axialPitch)) - d.starts - 2;
    final last = Math.ceil(length / (2 * d.axialPitch)) + d.starts + 2;
    if (indices.length * (last - first + 1) * d.gashes > 100000) throw "hob detail exceeds 100000 profile segments";
    final core = root - hob.parameterNumber("fluteExtraDepth");
    final inner = core - Math.min(0.5, (core - radius * Math.abs(Math.sin(d.rake))) / 2);
    function trace(message:String):Void {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("HOB_DETAIL_TRACE") #end) != "1") return;
      // Resident memory with each stage, where the platform reports it.
      var resident = "";
      if (std.fs.Files.readText("/proc/self/status") is Ok(content)) {
        for (line in content.split("\n")) {
          if (line.startsWith("VmRSS:")) resident = " rss=" + line.removePrefix("VmRSS:").trim();
        }
      }
      _ = std.io.Stdio.stderr().writeText("HOB_SOLID " + std.time.Clock.unixTime() + " " + message + resident + "\n");
    }
    trace("profile points=" + indices.length + " sections=" + (steps + 1) + " teeth=" + (last - first + 1));
    var sections:Array<Curve> = [];
    var parts:Array<Part> = [];
    var base:Null<Part> = null;
    var blank:Null<Part> = null;
    var result:Null<Part> = null;
    var tools:Array<Part> = [];
    try {
      for (i in 0...steps + 1) {
        final profile:Array<Vector> = [];
        for (tooth in first...last + 1) {
          for (index in indices) {
            final p = raw[i][index];
            profile.push(Vector(p.x, p.y, p.z + tooth * d.axialPitch + length / 2));
          }
        }
        final angle = Math.asin(radius * Math.sin(d.rake) / inner) - d.rake - land * i / steps;
        profile.push(Vector(inner * Math.cos(angle), inner * Math.sin(angle), profile[profile.length - 1].z));
        profile.push(Vector(inner * Math.cos(angle), inner * Math.sin(angle), profile[0].z));
        sections.push(Curve.polyline(profile, true));
      }
      // Only the clipped copies of this loft are used, never its operation history, so the cached constructor serves.
      final basePart = bare(Part.loftKept(sections, false));
      base = basePart;
      trace("loft complete");
      for (section in sections) section.close();
      sections = [];
      final blankPart = bare(Part.cylinderSpan(radius, 0, length));
      blank = blankPart;
      // The bore and keyway lie inside the core: cut them from it now instead of from the fused hob, a boolean on every tooth.
      if (bore > 0) tools.push(bare(Part.cylinderSpan(bore / 2, -0.1, length + 0.1)));
      final width = hob.parameterNumber("keywayWidth");
      final depth = hob.parameterNumber("keywayDepth");
      if (width > 0) {
        final y0 = Math.sqrt(bore * bore / 4 - width * width / 4) - 0.01;
        final box = Part.box(width, bore / 2 + depth - y0, length + 0.2);
        final placed = box.translated(Vector(0,
          (y0 + bore / 2 + depth) / 2,
          -0.1));
        box.close();
        tools.push(bare(placed));
      }
      final coreCylinder = bare(Part.cylinderSpan(core, 0, length));
      final inside = tools.length > 0 && Math.sqrt(Math.pow(bore / 2 + depth, 2) + width * width / 4) < inner;
      parts.push(inside ? Solids.cut(coreCylinder, tools) : coreCylinder);
      if (inside) tools = [];
      for (g in 0...d.gashes) {
        final phase = 2 * Math.PI * g / d.gashes;
        final moved = PosedParts.moved(basePart,
          F.fromRotationMatrix(0,
          0,
          d.lead * g / d.gashes,
          [Math.cos(phase), -Math.sin(phase), 0.0, Math.sin(phase), Math.cos(phase), 0.0, 0, 0, 1]));
        defer moved.close();
        final clipped = moved.combineKept(blankPart, materia.cad.modeling.Mode.Intersect);
        parts.push(clipped);
        trace("gash " + g + " clipped");
      }
      basePart.close();
      base = null;
      blankPart.close();
      blank = null;
      final fused = Solids.union(parts);
      result = fused;
      parts = [];
      trace("lands fused");
      final cut = Solids.cut(fused, tools);
      result = null;
      tools = [];
      return cut;
    } catch (error:Exception) {
      for (section in sections) section.close();
      for (part in parts) {
        if (!part.shape.isClosed()) part.close();
      }
      for (tool in tools) {
        if (!tool.shape.isClosed()) tool.close();
      }
      if (base != null && !base.shape.isClosed()) base.close();
      if (blank != null && !blank.shape.isClosed()) blank.close();
      if (result != null && !result.shape.isClosed()) result.close();
      throw error;
    }
  }
}
