package materia.cam.additive;

import materia.cad.Geometry;
import materia.cad.PlanarRegion;
import materia.cad.PlanarRegion.PlanarLoop;
import materia.cad.PlanarRegion.PlanarSegment;
import materia.cad.modeling.Part;
import materia.cam.CamContour;
import materia.cam.CamPocketPlanner;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.PrintFeature;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.tool.ToolLibrary;

/** What a slice came to, for reports and tests. Lengths in metres, volumes in m^3. */
class SliceReport {
  public var layers:Int = 0;
  public var moves:Int = 0;
  public var retractions:Int = 0;
  public var extrudedLength:Float = 0.0;
  public var travelLength:Float = 0.0;
  /** Seconds the slice took. */
  public var seconds:Float = 0.0;
  public var depositedVolume:Float = 0.0;

  public function new() {}
}

class SliceResult {

  public function new(public final program:ToolpathProgram, public final report:SliceReport) {}
}

/**
 * Slices a part into a toolpath program, from the B-rep: each layer is a planar section of the solid,
 * perimeters are offsets of it, top and bottom skins are what the layers above and below do not cover,
 * and infill is scanlines across the rest. Boundaries stay exact lines and arcs, so a circle is an arc.
 *
 * The part is placed on the bed at z = 0, centred on the profile's bed centre. Geometry is in the
 * part's millimetres; the program is in metres.
 */
class Slicer {
  public static function slice(part:Part,
      settings:SlicerSettings, ?profile:PrinterProfile, objectName:String = "part"):SliceResult {
    if (part == null || settings == null) throw "slicing needs a part and settings";
    settings.validate();
    final began = std.time.Clock.unixTime();
    final machine = profile ?? PrinterProfile.bed220();
    final run = SliceRun(part, settings, machine, objectName);
    defer run.close();
    final program = run.run();
    run.report.seconds = std.time.Clock.unixTime() - began;
    return SliceResult(program, run.report);
  }
}

private typedef FillPassSpec = {
  angle:Float,
  spacing:Float,
  top:Float,
  thickness:Float,
  feature:PrintFeature,
  layer:Int,
  name:String,
  speed:Float
}

/** One slice in progress: owns the regions it makes and closes them. */
private class SliceRun implements std.Disposable {
  public final report:SliceReport = SliceReport();
  final regions:Array<PlanarRegion> = [];
  var placed:Null<materia.cad.Shape> = null;
  final ops:Array<ToolpathOp> = [];
  // Nozzle and extruder state; the nozzle starts where homing leaves it.
  var x = 0.0;
  var y = 0.0;
  var z = 0.0;
  var retracted = false;
  var hasDeposited = false;
  var beadWidth = 0.0;
  var beadHeight = 0.0;
  var fan = 0.0;
  // The layer being printed: its section as polygons, for deciding whether a travel stays inside the part.
  var inside:Array<Array<Float>> = [];

  public function new(@:borrowed final part:Part, final settings:SlicerSettings, final profile:PrinterProfile,
      final objectName:String) {
    x = profile.home.x;
    y = profile.home.y;
    z = profile.home.z;
  }

  public function close():Void {
    for (region in regions) region.close();
    regions.truncate(0);
    placed?.close();
    placed = null;
  }

  public function dispose():Void {
    close();
  }

  @:borrowed function keep(region:PlanarRegion):PlanarRegion {
    regions.push(region);
    return region;
  }

  // ---- the run ----------------------------------------------------------------------------

  public function run():ToolpathProgram {
    final bounds = part.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    final millimetres = 1000.0;
    final placedShape = part.shape.translate(Geometry.vec3(profile.bedCenterX * millimetres
      - (low.get_x() + high.get_x()) * 0.5,
      profile.bedCenterY * millimetres - (low.get_y() + high.get_y()) * 0.5,
      -low.get_z()));
    placed = placedShape;
    final height = (high.get_z() - low.get_z()) / millimetres;
    final layers = Math.max(1, Math.round((height - settings.firstLayerHeight) / settings.layerHeight) + 1).toInt();
    report.layers = layers;

    final s = settings;
    final perimeterCount = s.perimeters;
    final sections:Array<PlanarRegion> = [];
    final cores:Array<PlanarRegion> = [];
    for (layer in 0...layers) {
      final top = layerTop(layer);
      final thickness = layer == 0 ? s.firstLayerHeight : s.layerHeight;
      final section = keep(PlanarRegion.section(placedShape, (top - thickness / 2.0) * millimetres));
      sections.push(section);
      // The infill region starts where the last perimeter's share of the layer ends, at this layer's bead spacing
      // (a first layer of its own height has its own).
      final spacing = s.beadSpacing(thickness);
      final coreInset = s.lineWidth / 2.0 + (perimeterCount - 1) * spacing + spacing / 2.0;
      cores.push(perimeterCount == 0 || section.isEmpty() ? section : keep(section.offset(-coreInset * millimetres)));
    }

    startSequence();
    for (layer in 0...layers) printLayer(layer, sections, cores);
    ops.push(ToolpathOp.PrintObject(objectName, false, Provenance.cam(layers, "object")));
    endSequence();
    final program = ToolpathProgram(ops, ToolLibrary(), [Setup("1", Vec3(0, 0, 0))]);
    report.depositedVolume = program.depositedVolume();
    return program;
  }

  function layerTop(layer:Int):Float return settings.firstLayerHeight + layer * settings.layerHeight;

  // ---- start and end -----------------------------------------------------------------------

  function startSequence():Void {
    final start = Provenance.cam(0, "start");
    ops.push(ToolpathOp.Heat("bed", materia.toolpath.path.HeatSetpoint.Temperature(settings.bedTemperature), false,
      start));
    ops.push(ToolpathOp.Heat("hotend",
      materia.toolpath.path.HeatSetpoint.Temperature(settings.hotendTemperature),
      false,
      start));
    ops.push(ToolpathOp.Heat("bed", materia.toolpath.path.HeatSetpoint.Temperature(settings.bedTemperature), true,
      start));
    ops.push(ToolpathOp.Heat("hotend",
      materia.toolpath.path.HeatSetpoint.Temperature(settings.hotendTemperature),
      true,
      start));
    // A purge line along the front of the bed: one bead, laid at the purge height.
    final from = profile.purgeStart;
    final to = profile.purgeEnd;
    travelTo(from.x, from.y, from.z, start);
    unretract(start);
    if (profile.purgePrimeLength > 0.0) {
      ops.push(ToolpathOp.FilamentMove(profile.purgePrimeLength,
        settings.retractSpeed,
        start));
    }
    final purgeWidth = profile.purgeWidth;
    final purgeHeight = profile.purgeHeight;
    final area = materia.toolpath.path.BeadSection.area(purgeWidth, purgeHeight);
    ops.push(ToolpathOp.Deposit(area, purgeWidth, purgeHeight, start));
    ops.push(ToolpathOp.Feature(Skirt, start));
    ops.push(ToolpathOp.Move(Cut, PathGeometry.Line(from, to), profile.purgeSpeed, settings.pathTolerance, start));
    hasDeposited = true;
    report.moves += 1;
    report.extrudedLength += from.distanceTo(to);
    x = to.x;
    y = to.y;
    z = to.z;
    beadWidth = 0.0;
    beadHeight = 0.0;
    retract(start);
  }

  function endSequence():Void {
    final end = Provenance.cam(report.layers, "end");
    ops.push(ToolpathOp.DepositOff(end));
    beadWidth = 0.0;
    beadHeight = 0.0;
    retract(end);
    ops.push(ToolpathOp.Fan("part", 0.0, end));
    ops.push(ToolpathOp.Heat("hotend", materia.toolpath.path.HeatSetpoint.Temperature(0.0), false, end));
    ops.push(ToolpathOp.Heat("bed", materia.toolpath.path.HeatSetpoint.Temperature(0.0), false, end));
    final lifted = Vec3(x, y, z + profile.parkLift);
    ops.push(ToolpathOp.Move(Rapid, PathGeometry.Line(Vec3(x, y, z), lifted), settings.travelSpeed, 0.0, end));
    ops.push(ToolpathOp.Move(Rapid,
      PathGeometry.Line(lifted, Vec3(profile.home.x, profile.home.y, lifted.z)),
      settings.travelSpeed,
      0.0,
      end));
    ops.push(ToolpathOp.End(end));
    report.moves += 2;
  }

  // ---- layers ---------------------------------------------------------------------------------

  function printLayer(layer:Int, sections:Array<PlanarRegion>, cores:Array<PlanarRegion>):Void {
    final s = settings;
    final section = sections[layer];
    final top = layerTop(layer);
    final thickness = layer == 0 ? s.firstLayerHeight : s.layerHeight;
    final marker = Provenance.cam(layer + 1, "layer");
    ops.push(ToolpathOp.Layer(layer, top, marker));
    final duty = layer >= s.fanFromLayer ? s.fanDuty : 0.0;
    if (duty != fan) {
      ops.push(ToolpathOp.Fan("part", duty, marker));
      fan = duty;
    }
    if (section.isEmpty()) {
      if (layer == 0) ops.push(ToolpathOp.PrintObject(objectName, true, marker));
      return;
    }
    inside = polygons(section.loops(), 0.00005);
    final millimetres = 1000.0;
    final spacing = s.beadSpacing(thickness);

    if (layer == 0 && s.skirtLoops > 0) {
      final skirt:Array<PlanarLoop> = [];
      for (k in 0...s.skirtLoops) {
        final grown = keep(section.offset((s.skirtDistance + s.lineWidth / 2.0 + k * spacing) * millimetres));
        for (loop in grown.loops()) {
          if (loop.outer) skirt.push(loop);
        }
      }
      printLoops(skirt, top, thickness, PrintFeature.Skirt, layer, "skirt", s.skirtSpeed);
    }
    // The skirt belongs to no object: cancelling the part must leave it.
    if (layer == 0) ops.push(ToolpathOp.PrintObject(objectName, true, Provenance.cam(1, "object")));

    // Perimeters from the outside in.
    for (k in 0...s.perimeters) {
      final offset = s.lineWidth / 2.0 + k * spacing;
      final ring = keep(section.offset(-offset * millimetres));
      if (ring.isEmpty()) break;
      printLoops(ring.loops(),
        top,
        thickness,
        k == 0 ? PrintFeature.ExternalPerimeter : PrintFeature.Perimeter,
        layer,
        k == 0 ? "external-perimeter" : "perimeter",
        if (layer == 0) s.firstLayerSpeed else if (k == 0) s.externalPerimeterSpeed else s.perimeterSpeed);
    }

    // What is inside the perimeters: solid where the layers above or below do not cover it, sparse elsewhere.
    final core = cores[layer];
    if (core.isEmpty()) return;
    var covered:Null<PlanarRegion> = null;
    final allSolid = s.infillDensity >= 0.999;
    if (!allSolid) covered = coveredByNeighbours(layer, cores);
    final solid = if (allSolid) core else if (covered == null) core else keep(core.cut(covered));
    var sparse:Null<PlanarRegion> = null;
    if (!allSolid && covered != null && s.infillDensity > 0.0) sparse = keep(core.common(covered));
    final angle = s.infillAngles[layer % s.infillAngles.length];
    if (!solid.isEmpty()) {
      final topmost = isTop(layer, cores);
      printFill(solid, {
        angle: angle,
        spacing: spacing,
        top: top,
        thickness: thickness,
        feature: topmost ? PrintFeature.TopSolidInfill : PrintFeature.SolidInfill,
        layer: layer,
        name: "solid-infill",
        speed: if (layer == 0) s.firstLayerSpeed else if (topmost) s.topSolidInfillSpeed else s.solidInfillSpeed
      });
    }
    if (sparse != null && !sparse.isEmpty()) {
      printFill(sparse, {
        angle: angle,
        spacing: s.lineWidth / s.infillDensity,
        top: top,
        thickness: thickness,
        feature: PrintFeature.Infill,
        layer: layer,
        name: "infill",
        speed: layer == 0 ? s.firstLayerSpeed : s.infillSpeed
      });
    }
  }

  /** Is layer `layer` the last of its stack, with nothing above it? */
  function isTop(layer:Int,
      cores:Array<PlanarRegion>):Bool return layer + 1 >= cores.length || cores[layer + 1].isEmpty();

  /** The part of the core that the `topLayers` above and the `bottomLayers` below all cover; null when none of it is. */
  function coveredByNeighbours(layer:Int, cores:Array<PlanarRegion>):Null<PlanarRegion> {
    final windowStart = layer - settings.bottomLayers;
    final windowEnd = layer + settings.topLayers;
    if (windowStart < 0 || windowEnd >= cores.length) return null;
    var common:Null<PlanarRegion> = null;
    for (other in windowStart...windowEnd + 1) {
      if (other == layer) continue;
      if (cores[other].isEmpty()) return null;
      final next = common == null ? cores[other] : keep(common.common(cores[other]));
      if (next.isEmpty()) return null;
      common = next;
    }
    return common;
  }

  // ---- printing paths --------------------------------------------------------------------------

  function printLoops(loops:Array<PlanarLoop>,
      top:Float,
      thickness:Float,
      feature:PrintFeature,
      layer:Int,
      name:String,
      speed:Float):Void {
    if (loops.length == 0) return;
    final pending = loops.copy();
    final scale = 0.001;
    ops.push(ToolpathOp.Feature(feature, Provenance.cam(layer + 1, name)));
    final tag = Provenance.cam(layer + 1, name);
    while (pending.length > 0) {
      // The loop with a vertex nearest the nozzle, entered at that vertex.
      var best = -1;
      var bestIndex = 0;
      var bestDistance = Math.POSITIVE_INFINITY;
      for (index in 0...pending.length) {
        final loop = pending[index];
        for (at in 0...loop.segments.length) {
          final d = distance2(loop.segments[at].x0 * scale, loop.segments[at].y0 * scale);
          if (d < bestDistance) {
            bestDistance = d;
            best = index;
            bestIndex = at;
          }
        }
      }
      final loop = pending.splice(best, 1)[0].startingAt(bestIndex);
      if (loop.length() * scale < 2.0 * settings.lineWidth) continue;
      final first = loop.segments[0];
      travelTo(first.x0 * scale, first.y0 * scale, top, tag);
      extrude(loop.segments, top, thickness, speed, tag, scale);
    }
  }

  function printFill(region:PlanarRegion, spec:FillPassSpec):Void {
    final scale = 0.001;
    final tag = Provenance.cam(spec.layer + 1, spec.name);
    final lines = fillLines(region, spec.angle, spec.spacing, spec.top);
    if (lines.length == 0) return;
    ops.push(ToolpathOp.Feature(spec.feature, tag));
    final pending = lines;
    while (pending.length > 0) {
      var best = -1;
      var bestEnd = false;
      var bestDistance = Math.POSITIVE_INFINITY;
      for (index in 0...pending.length) {
        final line = pending[index];
        final d0 = distance2(line[0], line[1]);
        final d1 = distance2(line[2], line[3]);
        if (d0 < bestDistance) {
          bestDistance = d0;
          best = index;
          bestEnd = false;
        }
        if (d1 < bestDistance) {
          bestDistance = d1;
          best = index;
          bestEnd = true;
        }
      }
      final line = pending.splice(best, 1)[0];
      final a = bestEnd ? [line[2], line[3]] : [line[0], line[1]];
      final b = bestEnd ? [line[0], line[1]] : [line[2], line[3]];
      travelTo(a[0], a[1], spec.top, tag);
      final segment = PlanarSegment({
        arc: false,
        x0: a[0] / scale,
        y0: a[1] / scale,
        x1: b[0] / scale,
        y1: b[1] / scale
      });
      extrude([segment], spec.top, spec.thickness, spec.speed, tag, scale);
    }
  }

  /** Scanline passes across every face of the region, as [x0, y0, x1, y1] in metres. */
  function fillLines(region:PlanarRegion, angle:Float, spacing:Float, _top:Float):Array<Array<Float>> {
    final cosine = Math.cos(angle);
    final sine = Math.sin(angle);
    final faces = Map<Int, Array<PlanarLoop>>();
    final order:Array<Int> = [];
    for (loop in region.loops(0.01)) {
      var list = faces.get(loop.face);
      if (list == null) {
        list = [];
        faces.set(loop.face, list);
        order.push(loop.face);
      }
      list.push(loop);
    }
    final lines:Array<Array<Float>> = [];
    final minimum = settings.lineWidth * 0.5;
    for (face in order) {
      var outer:Null<CamContour> = null;
      final holes:Array<CamContour> = [];
      final faceLoops = faces.get(face);
      if (faceLoops == null) continue;
      for (loop in faceLoops) {
        // Rotate so the scanlines run along x: x' = x cos + y sin, y' = -x sin + y cos.
        final points = [for (point in sample(loop, 0.00001)) Vec3(point[0] * cosine + point[1] * sine,
          -point[0] * sine + point[1] * cosine,
          0.0)];
        final contour = CamContour(points, true);
        if (loop.outer) outer = contour;
        else holes.push(contour);
      }
      if (outer == null) continue;
      for (pass in CamPocketPlanner.fill(outer, spacing, holes)) {
        if (pass.right - pass.left < minimum) continue;
        // Back to the bed's frame, in metres.
        lines.push([
          pass.left * cosine - pass.y * sine,
          pass.left * sine + pass.y * cosine,
          pass.right * cosine - pass.y * sine,
          pass.right * sine + pass.y * cosine
        ]);
      }
    }
    return lines;
  }

  /** Vertices (metres) of a loop, arcs cut into chords within `tolerance` millimetres of the arc. */
  static function sample(loop:PlanarLoop, tolerance:Float):Array<Array<Float>> {
    final points:Array<Array<Float>> = [];
    final scale = 0.001;
    for (segment in loop.segments) {
      points.push([segment.x0 * scale, segment.y0 * scale]);
      if (!segment.arc) continue;
      final steps = Math.max(2,
        Math.ceil(Math.abs(segment.sweep) / (2.0 * Math.acos(Math.max(0.0,
        1.0 - tolerance / (segment.radius * scale)))))).toInt();
      for (step in 1...steps) {
        final angle = segment.startAngle + segment.sweep * step / steps;
        points.push([
          (segment.cx + segment.radius * Math.cos(angle)) * scale,
          (segment.cy + segment.radius * Math.sin(angle)) * scale
        ]);
      }
    }
    return points;
  }

  static function polygons(loops:Array<PlanarLoop>, tolerance:Float):Array<Array<Float>> {
    final result:Array<Array<Float>> = [];
    for (loop in loops) {
      final flat:Array<Float> = [];
      for (point in sample(loop, tolerance)) {
        flat.push(point[0]);
        flat.push(point[1]);
      }
      result.push(flat);
    }
    return result;
  }

  /** Is the point inside the section, by the even-odd rule over all its loops? */
  function contains(px:Float, py:Float):Bool {
    var odd = false;
    for (polygon in inside) {
      final count = (polygon.length / 2).toInt();
      var j = count - 1;
      for (i in 0...count) {
        final xi = polygon[2 * i];
        final yi = polygon[2 * i + 1];
        final xj = polygon[2 * j];
        final yj = polygon[2 * j + 1];
        if ((yi > py) != (yj > py) && px < (xj - xi) * (py - yi) / (yj - yi) + xi) odd = !odd;
        j = i;
      }
    }
    return odd;
  }

  // ---- moves ------------------------------------------------------------------------------------

  function distance2(px:Float, py:Float):Float return (px - x) * (px - x) + (py - y) * (py - y);

  /** A travel to (tx, ty) at height `tz`, retracting first when it is long and leaves the part. */
  function travelTo(tx:Float, ty:Float, tz:Float, tag:Provenance):Void {
    final length = Math.sqrt((tx - x) * (tx - x) + (ty - y) * (ty - y));
    if (length < 1e-9 && Math.abs(tz - z) < 1e-9) return;
    if (!retracted && length > settings.retractMinTravel && leavesPart(tx, ty)) retract(tag);
    final from = Vec3(x, y, z);
    final lift = retracted ? settings.zHop : 0.0;
    if (lift > 0.0) {
      final up = Vec3(x, y, z + lift);
      final across = Vec3(tx, ty, tz + lift);
      ops.push(ToolpathOp.Move(Rapid, PathGeometry.Line(from, up), settings.travelSpeed, 0.0, tag));
      ops.push(ToolpathOp.Move(Rapid,
        PathGeometry.Line(up, across), settings.travelSpeed, settings.pathTolerance, tag));
      ops.push(ToolpathOp.Move(Rapid,
        PathGeometry.Line(across, Vec3(tx, ty, tz)), settings.travelSpeed, 0.0, tag));
      report.moves += 3;
    } else {
      ops.push(ToolpathOp.Move(Rapid,
        PathGeometry.Line(from, Vec3(tx, ty, tz)),
        settings.travelSpeed,
        settings.pathTolerance,
        tag));
      report.moves += 1;
    }
    report.travelLength += length;
    x = tx;
    y = ty;
    z = tz;
  }

  /** Does the straight travel from the nozzle to (tx, ty) leave the printed section? */
  function leavesPart(tx:Float, ty:Float):Bool {
    final length = Math.sqrt((tx - x) * (tx - x) + (ty - y) * (ty - y));
    final steps = Math.max(2, Math.ceil(length / 0.0005)).toInt();
    for (step in 0...steps + 1) {
      final t = step / steps;
      if (!contains(x + (tx - x) * t, y + (ty - y) * t)) return true;
    }
    return false;
  }

  function retract(tag:Provenance):Void {
    if (!hasDeposited || retracted || settings.retractLength <= 0.0) return;
    ops.push(ToolpathOp.FilamentMove(-settings.retractLength, settings.retractSpeed, tag));
    retracted = true;
    report.retractions += 1;
  }

  function unretract(tag:Provenance):Void {
    if (retracted) {
      // A retraction made before a travel is undone where the next bead starts.
      ops.push(ToolpathOp.FilamentMove(settings.retractLength, settings.retractSpeed, tag));
      retracted = false;
    }
  }

  function extrude(segments:Array<PlanarSegment>,
      top:Float, thickness:Float, speed:Float, tag:Provenance, scale:Float):Void {
    unretract(tag);
    final width = settings.lineWidth;
    if (beadWidth != width || beadHeight != thickness) {
      ops.push(ToolpathOp.Deposit(settings.beadArea(thickness), width, thickness, tag));
      beadWidth = width;
      beadHeight = thickness;
    }
    for (segment in segments) {
      final a = Vec3(segment.x0 * scale, segment.y0 * scale, top);
      final b = Vec3(segment.x1 * scale, segment.y1 * scale, top);
      final geometry = segment.arc ? PathGeometry.Arc(Vec3(segment.cx * scale, segment.cy * scale, top),
        segment.radius * scale,
        segment.startAngle,
        segment.sweep) : PathGeometry.Line(a,
        b);
      final length = segment.length() * scale;
      if (length < 1e-9) continue;
      ops.push(ToolpathOp.Move(Cut, geometry, speed, settings.pathTolerance, tag));
      hasDeposited = true;
      report.moves += 1;
      report.extrudedLength += length;
      x = b.x;
      y = b.y;
      z = top;
    }
  }
}
