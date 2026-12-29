package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.Opening;
import materia.bim.core.Wall;
import std.text.StringBuilder;

/** Sweeps in wall coordinates. Plan profiles use along/depth and rise from station.
    Section profiles use depth/elevation and run along the wall from station.
    Depth increases from the outside finish towards the room. All values in mm. */
struct InstallationPart {
  public final id:String;
  public final role:String;
  public final material:String;
  public final plan:Bool;
  public final station:Float;
  public final length:Float;
  public final outline:Array<Array<Float>>;

  public function signedArea():Float {
    var sum = 0.0;
    var a = outline[outline.length - 1];
    for (b in outline) {
      sum += a[0] * b[1] - b[0] * a[1];
      a = b;
    }
    return sum / 2;
  }
  public function volume():Float return Math.abs(signedArea()) * length;
}

/** Coordination components only. No holes or machining instructions are inferred. */
class OpeningInstallation {
  public static function problem(w:Wall, o:Opening):Null<String> {
    if (o.bracketPitch == 0) return null;
    if (w.neighbor != "" || w.independent() || w.assembly.wallContribution != SteelFraming.ID
      || w.assembly.openingLiner == null) {
      return "Expected an exterior steel wall with lined returns";
    }
    if (o.bracketPitch < 80 || o.height < 300 || o.width < 100 || o.installationGap < 8)
      return "Check pitch, frame size and fitting space for the trial clips and tray";
    if (o.kind == "door" ? o.trim?.threshold != "flush" : o.sillThickness <= 0 || o.sillProjection <= 0)
      return "Expected a flush threshold or projecting sill";
    final a = w.assembly;
    final front = o.exteriorReveal(a.thickness);
    final back = front + o.depthIn(a.thickness);
    if ((o.kind == "door" && a.coreThickness <= 30) || front < 1 || back > a.thickness
      || Math.min(back, a.exteriorFinish + a.coreThickness)
      - Math.max(front, a.exteriorFinish) < 52) {
      return "Insufficient shared frame and liner depth";
    }
    if (o.cutBase() < o.installationGap + (a.openingLiner?.thickness ?? 0) || o.cutBase() < 18)
      return "No room for a supported base and drip";
    return null;
  }

  public static function parts(w:Wall, o:Opening):Array<InstallationPart> {
    final out:Array<InstallationPart> = [];
    if (o.bracketPitch == 0) return out;
    final error = problem(w, o);
    if (error != null) throw Exception(error);
    final a = w.assembly;
    final start = o.along - w.startTrim;
    final end = start + o.width;
    final gap = o.installationGap * 1.0;
    final front = o.exteriorReveal(a.thickness);
    final back = front + o.depthIn(a.thickness);
    final core = a.exteriorFinish;
    final inner = core + a.coreThickness;
    final mid = (Math.max(front, core) + Math.min(back, inner)) / 2;
    final base = o.cutBase();
    final head = 1.0 * o.sill + o.height;
    function add(role:String, key:String, material:String, plan:Bool, at:Float, length:Float,
        outline:Array<Array<Float>>):Void {
      out.push(InstallationPart('installation/${o.id}/$role/$key', role, material, plan, at, length, outline));
    }
    function strip(role:String, material:String, low:Float, high:Float):Void {
      for (side in ["start", "end"]) {
        final x = side == "start" ? start - gap : end;
        add(role, side, material, true, base, head - base,
          [[x, low], [x + gap, low], [x + gap, high], [x, high]]);
      }
      add(role, "head", material, false, start - gap, o.width + 2 * gap,
        [[low, head], [high, head], [high, head + gap], [low, head + gap]]);
    }
    strip("reveal", "Insulated return", 0, front);
    strip("weather-seal", "Exterior joint tape", front, front + 4);
    strip("air-seal", "Interior joint tape", back - 4, back);

    // One folded Z section per position. Its legs meet the liner and frame side.
    final inset = Math.min(150, o.height / 4);
    final run = o.height - 2 * inset;
    final intervals = Math.ceil(run / o.bracketPitch);
    for (i in 0...intervals + 1) {
      for (side in ["start", "end"]) {
        final x = side == "start" ? start : end;
        final sign = side == "start" ? -1 : 1;
        final profile:Array<Array<Float>> = [
          [0, -20], [2, -20], [2, -1], [gap, -1], [gap, 20], [gap - 2, 20], [
            gap - 2,
            1
          ], [
            0,
            1
          ]
        ];
        add("bracket", '$side/$i', "Folded steel", true, o.sill + inset + i * run / intervals - 20, 40,
          [for (q in profile) [x + sign * q[0], mid + q[1]]]);
      }
    }

    // The full-depth product stays nominal. Reserve the lined core for a bearing strip.
    final door = o.kind == "door";
    final edge = door ? -25.0 : -1.0 * o.sillProjection;
    final metal = "Formed flashing";
    final datum = door ? base - 1 : base;
    if (door) {
      // Rebate the strip for a 30 mm tray lap under the membrane.
      add("threshold-support", "base", "Thermal support block", false, start, o.width, [
        [core, base - gap], [
          inner,
          base - gap
        ], [
          inner,
          datum
        ], [
          core + 30,
          datum
        ],
        [core + 30, datum - 1], [core, datum - 1]
      ]);
      add("threshold-membrane", "base", "Flexible waterproof sheet", false, start, o.width,
        [[core, datum], [inner, datum], [inner, base], [core, base]]);
    } else {
      add("sill-support", "base", "Thermal support block", false, start, o.width,
        [[core, base - gap], [inner, base - gap], [inner, base], [core, base]]);
    }
    final tray:Array<Array<Float>> = [
      [core, datum], [edge, datum - 5], [edge, datum - 18], [edge + 1, datum - 18],
      [edge + 1, datum - 6], [core, datum - 1]
    ];
    if (door) {
      tray.push([core + 30, datum - 1]);
      tray.push([core + 30, datum]);
    }
    add("drain-tray", "base", metal, false, start, o.width, tray);
    for (side in ["start", "end"]) {
      add("end-dam", side, metal, false, side == "start" ? start : end - 1, 1,
        [[core, datum], [edge, datum - 5], [edge, datum]]);
    }
    return out;
  }

  public static function csv(building:Building):String {
    final out = StringBuilder();
    out.append("storey,wall,opening,part,role,material,axis,station_mm,length_mm,volume_mm3,status\n");
    for (level in building.storeys) {
      for (w in level.walls) {
        for (o in w.openings) {
          for (p in parts(w, o)) {
            final axis = p.plan ? "up" : "along";
            out.append('${level.id},${w.id},${o.id},${w.id}/${p.id},${p.role},${p.material},$axis,${p.station},${p.length},${p.volume()},REVIEW\n');
          }
        }
      }
    }
    return out.toString();
  }
}
