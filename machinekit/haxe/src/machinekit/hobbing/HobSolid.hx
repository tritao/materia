package machinekit.hobbing;

import cadkit.modeling.Curve;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.assembly.PosedParts;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames as F;
import spatialkit.Vec3;

/** Detailed B-rep from the generating cutter, not an ornamental thread texture.
    One comb-shaped land is lofted, then repeated by the exact gash screw transform.
    The solid carries no face names: it is tessellated for display and measured, and nothing refers to a face of a hob's
    thousands of tooth faces, so its booleans skip OCCT history and naming (`Part.withoutNames`). */
class HobSolid {
  /** `part` without names, closing `part`. */
  static function unnamed(part:Part):Part {
    try {
      var result = part.withoutNames();
      part.close();
      return result;
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  public static function retained(points:Array<Vec3>, tolerance:Float):Array<Int> {
    var keep:Map<Int, Bool> = [];
    keep.set(0, true);
    keep.set(points.length - 2, true);
    var stack = [{a: 0, b: points.length - 2}];
    while (stack.length > 0) {
      var segment = stack.pop();
      if (segment == null) throw "Missing hob curve segment";
      var a = points[segment.a], b = points[segment.b];
      var dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z, den = dx * dx + dy * dy + dz * dz, worst = 0.0, chosen = -1;
      for (i in segment.a + 1...segment.b) {
        var p = points[i];
        var t = den == 0 ? 0 : Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy + (p.z - a.z) * dz) / den));
        var error = Math.sqrt(Math.pow(p.x - a.x - t * dx, 2) + Math.pow(p.y - a.y - t * dy,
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
    var d = hob.design, length = hob.parameterNumber("height"), bore = hob.parameterNumber("bore");
    var land = 2 * Math.PI / d.gashes * hob.parameterNumber("landFraction"),
      relief = Math.tan(hob.parameterNumber("reliefAngle"));
    var edgeTolerance = hob.parameterNumber("edgeTolerance"),
      surfaceTolerance = hob.parameterNumber("surfaceTolerance");
    var radius = d.outsideDiameter / 2, root = d.pitchDiameter / 2 - d.rootHeight, drop = radius * land * relief;
    if (drop >= 0.9 * (radius - root)) throw "hob relief removes too much of the tooth land";
    var steps = Math.ceil(land / (2 * Math.acos(1 - surfaceTolerance / radius)));
    steps = Math.max(2, steps).toInt();
    if (steps > 128) throw "hob surface tolerance needs more than 128 land sections";
    var raw = [for (i in 0...steps + 1) d.relievedFaceRegion(0, 0, 0, land * i / steps, drop * i / steps)];
    var keep:Map<Int, Bool> = [];
    for (section in raw) for (index in retained(section, edgeTolerance)) keep.set(index, true);
    var indices = [for (i in 0...raw[0].length - 1) if (keep.exists(i)) i];
    var first = Math.floor(-length / (2 * d.axialPitch)) - d.starts - 2,
      last = Math.ceil(length / (2 * d.axialPitch)) + d.starts + 2;
    if (indices.length * (last - first + 1) * d.gashes > 100000) throw "hob detail exceeds 100000 profile segments";
    var core = root - hob.parameterNumber("fluteExtraDepth");
    var inner = core - Math.min(0.5, (core - radius * Math.abs(Math.sin(d.rake))) / 2);
    function trace(message:String):Void {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("HOB_DETAIL_TRACE") #end) != "1") return;
      // Resident memory with each stage, where the platform reports it.
      var resident = "";
      switch std.fs.Files.readText("/proc/self/status") {
        case Ok(content):
          for (line in content.split("\n"))
            if (line.startsWith("VmRSS:")) resident = " rss=" + line.substr(6).trim();
        case Err(_):
      }
      _ = std.io.Stdio.stderr().writeText("HOB_SOLID " + std.time.Clock.unixTime() + " " + message + resident + "\n");
    }
    trace("profile points=" + indices.length + " sections=" + (steps + 1) + " teeth=" + (last - first + 1));
    var sections:Array<Curve> = [];
    var parts:Array<Part> = [],
      base:Null<Part> = null,
      blank:Null<Part> = null,
      result:Null<Part> = null,
      tools:Array<Part> = [];
    try {
      for (i in 0...steps + 1) {
        var profile:Array<Vector> = [];
        for (tooth in first...last + 1) for (index in indices) {
          var p = raw[i][index];
          profile.push(new Vector(p.x, p.y, p.z + tooth * d.axialPitch + length / 2));
        }
        var angle = Math.asin(radius * Math.sin(d.rake) / inner) - d.rake - land * i / steps;
        profile.push(new Vector(inner * Math.cos(angle), inner * Math.sin(angle), profile[profile.length - 1].z));
        profile.push(new Vector(inner * Math.cos(angle), inner * Math.sin(angle), profile[0].z));
        sections.push(Curve.polyline(profile, true));
      }
      // Only the clipped copies of this loft are used, never its operation history, so the cached constructor serves.
      var basePart = unnamed(Part.loftKept(sections, false));
      base = basePart;
      trace("loft complete");
      for (section in sections) section.close();
      sections = [];
      var blankPart = unnamed(Part.cylinderSpan(radius, 0, length));
      blank = blankPart;
      // The bore and keyway lie inside the core: cut them from it now instead of from the fused hob, a boolean on every tooth.
      if (bore > 0) tools.push(unnamed(Part.cylinderSpan(bore / 2, -0.1, length + 0.1)));
      var width = hob.parameterNumber("keywayWidth"), depth = hob.parameterNumber("keywayDepth");
      if (width > 0) {
        var y0 = Math.sqrt(bore * bore / 4 - width * width / 4) - 0.01;
        var box = Part.box(width, bore / 2 + depth - y0, length + 0.2),
          placed = box.translated(new Vector(0,
            (y0 + bore / 2 + depth) / 2,
            -0.1));
        box.close();
        tools.push(unnamed(placed));
      }
      var coreCylinder = unnamed(Part.cylinderSpan(core, 0, length));
      var inside = tools.length > 0 && Math.sqrt(Math.pow(bore / 2 + depth, 2) + width * width / 4) < inner;
      parts.push(inside ? Solids.cut(coreCylinder, tools) : coreCylinder);
      if (inside) tools = [];
      for (g in 0...d.gashes) {
        var phase = 2 * Math.PI * g / d.gashes;
        var moved = PosedParts.moved(basePart,
          F.fromRotationMatrix(0,
          0,
          d.lead * g / d.gashes,
          [Math.cos(phase), -Math.sin(phase), 0.0, Math.sin(phase), Math.cos(phase), 0.0, 0, 0, 1]));
        try {
          // The clipped land only feeds the fuse below, so its history is not needed and the cached boolean serves.
          var clipped = moved.combineKept(blankPart, cadkit.modeling.Mode.Intersect);
          parts.push(clipped);
          trace("gash " + g + " clipped");
        } catch (e:Exception) {
          moved.close();
          throw e;
        }
        moved.close();
      }
      basePart.close();
      base = null;
      blankPart.close();
      blank = null;
      var fused = Solids.union(parts);
      result = fused;
      parts = [];
      trace("lands fused");
      var cut = Solids.cut(fused, tools);
      result = null;
      tools = [];
      return cut;
    } catch (error:Exception) {
      for (section in sections) section.close();
      for (part in parts) if (!part.shape.isClosed()) part.close();
      for (tool in tools) if (!tool.shape.isClosed()) tool.close();
      if (base != null && !base.shape.isClosed()) base.close();
      if (blank != null && !blank.shape.isClosed()) blank.close();
      if (result != null && !result.shape.isClosed()) result.close();
      throw error;
    }
  }
}
