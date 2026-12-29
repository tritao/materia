package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofOpening.HostPlane;
import materia.bim.core.RoofTrim.RoofPrism;

/** Width runs across the slope. Height is measured at the downhill face
    from the host finish to the underside of the dormer eaves. */
struct Dormer {
  public final id:String;
  public final label:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final height:Int;
  public final form:String;
  public final pitch:Int;
  public final walls:Layer;
  public final cover:Layer;
  public final frame:Layer;
  public final glass:Layer;
  public final junction:String = "auto";
  public final overhang:Int = 150;

  public function resolveOpening(host:HostPlane, surface:RoofSurface, thickness:Int):Result<RoofOpening, String> {
    if ((switch junction {
      case "auto" | "intersect" | "box": false;
      default: true;
    })) {
      return Err("Choose auto, intersect or box for the dormer junction");
    }
    if (overhang < 0 || (overhang > 0 && overhang < 30)) return Err("Use zero or at least 30 mm of dormer overhang");
    if (junction != "box") {
      final result = DormerJunction(this, host, thickness).opening(surface);
      if (junction == "intersect" || result.isOk()) return result;
    }
    return Ok(opening(host));
  }

  public function opening(host:HostPlane):RoofOpening {
    final acrossX = Math.abs(host.dy) > Math.abs(host.dx);
    return RoofOpening(id, x, y, acrossX ? width : depth, acrossX ? depth : width);
  }

  public function build(host:HostPlane, thickness:Int, parts:Array<RoofTrim>, cut:RoofOpening):Result<Void, String> {
    final joined = cut.outline.length > 0;
    final alongX = Math.abs(host.dy) > Math.abs(host.dx);
    final rate = alongX ? host.dy : host.dx;
    if (Math.abs(rate) < 1e-7 || Math.abs(alongX ? host.dx : host.dy) > 1e-7)
      return Err("Place a dormer on a sloping roof face");
    if ((switch form {
      case "gable" | "shed" | "flat": false;
      default: true;
    }) || (form != "flat" && (pitch <= 0 || pitch > 200))) {
      return Err("Choose gable, shed or flat with a pitched slope between 1 and 200 percent");
    }
    final t = walls.thickness;
    final f = frame.thickness;
    if (t <= 0 || f <= 0 || glass.thickness <= 0 || glass.thickness > t || cover.thickness <= 0
      || width <= 2 * t + 2 * f + 200 || depth <= 2 * t || height <= 2 * f + 300) {
      return Err("Increase dormer dimensions to fit the walls and window");
    }
    final slope = Math.abs(rate);
    final sign = rate > 0 ? 1 : -1;
    final half = width / 2;
    final centre = alongX ? x : y;
    final front = (alongX ? y : x) - sign * depth / 2;
    final base = host.z - slope * depth / 2;
    final eave = base + thickness + height;
    final shed = form == "shed" ? pitch / 100 : 0.0;
    final rise = form == "gable" ? pitch / 100 * half : 0.0;
    if (!joined && height + (shed - slope) * depth < 25)
      return Err("Raise the dormer or shorten its depth to clear the host roof");
    if (eave + rise + shed * depth + cover.thickness > 2147483647.0) return Err("Dormer exceeds elevation range");

    // Local u is across the face and v runs uphill from the front.
    function v(d:Float):Float return front + sign * d;
    function lengthwise(l:Float, h:Float, a:Float, b:Float, lo:Float, hi:Float, lower:Float, upper:Float):RoofPrism {
      return RoofPrism(alongX, centre + l, centre + h, [
        {u: v(a), z: lo + lower * a}, {u: v(b), z: lo + lower * b},
        {u: v(b), z: hi + upper * b}, {u: v(a), z: hi + upper * a}
      ]);
    }
    function transverse(a:Float, b:Float, path:Array<ProfilePoint>):RoofPrism {
      final points = [for (p in path) {u: centre + p.u, z: p.z}];
      return RoofPrism(!alongX, Math.min(v(a), v(b)), Math.max(v(a), v(b)), points);
    }
    function part(suffix:String, name:String, layer:Layer, solids:Array<RoofPrism>):Void {
      final key = suffix == "" ? id : id + ":derived:" + suffix;
      parts.push(RoofTrim(key, label + " " + name, layer, RoofPanels([]), 0, solids));
    }

    final inner = half - t;
    final w = inner * 0.8;
    final sill = base + thickness + height * 0.2;
    final head = eave - height * 0.12;
    if (sill <= base + slope * t || head - sill <= 2 * f || w <= f)
      return Err("Increase dormer height for window clearance");
    final shell = [
      lengthwise(-inner, -w, 0, t, base, eave, slope, shed),
      lengthwise(w, inner, 0, t, base, eave, slope, shed),
      lengthwise(-w, w, 0, t, base, sill, slope, 0),
      lengthwise(-w, w, 0, t, head, eave, 0, shed)
    ];
    final gable = [{u: -half, z: eave}, {u: half, z: eave}, {u: 0.0, z: eave + rise}];
    if (joined) {
      if (form == "gable") {
        final z = eave + rise * t / half;
        shell.push(transverse(0, t, [
          {u: -inner, z: eave},
          {u: inner, z: eave},
          {u: inner, z: z},
          {u: 0.0, z: eave + rise},
          {u: -inner, z: z}
        ]));
      }
      DormerJunction(this, host, thickness).build(parts, shell);
    } else {
      shell.push(lengthwise(-half, -inner, 0, depth, base, eave, slope, shed));
      shell.push(lengthwise(inner, half, 0, depth, base, eave, slope, shed));
      shell.push(lengthwise(-inner, inner, depth - t, depth, base, eave, slope, shed));
      final roof:Array<RoofPrism> = [];
      if (form == "gable") {
        shell.push(transverse(0, t, gable));
        shell.push(transverse(depth - t, depth, gable));
        for (side in [-1, 1]) {
          shell.push(transverse(t, depth - t, [
            {u: side * half, z: eave},
            {u: side * inner, z: eave},
            {u: side * inner, z: eave + rise * t / half}
          ]));
        }
        final path = [{u: -half, z: eave}, {u: 0.0, z: eave + rise}, {u: half, z: eave}];
        roof.push(transverse(0, depth, Roof.band(path, 0, cover.thickness)));
      } else {
        roof.push(lengthwise(-half, half, 0, depth, eave, eave + cover.thickness, shed, shed));
      }
      part("", "walls", walls, shell);
      part("roof", "roof", cover, roof);
    }
    part("frame", "frame", frame, [
      lengthwise(-w, f - w, 0, t, sill, head, 0, 0), lengthwise(w - f, w, 0, t, sill, head, 0, 0),
      lengthwise(f - w, w - f, 0, t, sill, sill + f, 0, 0), lengthwise(f - w, w - f, 0, t, head - f, head, 0, 0)
    ]);
    final inset = (t - glass.thickness) / 2;
    part("glass", "glazing", glass, [lengthwise(f - w, w - f, inset, t - inset, sill + f, head - f, 0, 0)]);
    return Ok();
  }
}
