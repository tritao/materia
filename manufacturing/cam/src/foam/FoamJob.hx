package materia.cam.foam;

import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cam.foam.RuledProfiles.ProfileSync;
import materia.cam.foam.Ruledness.RulednessReport;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.HeatSetpoint;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSweptClearance;
import materia.toolpath.tool.ToolLibrary;

/** Closed-profile hot-wire CAM. All authored geometry is local to the setup's
    wire frame, in metres. Initial points are measured station coordinates in
    that same frame; setup.workOrigin places the program in machine space.
    Failed operations leave the job unchanged. Returned programs keep exact
    paired lines/arcs, with cold traverses, power waits and heated leads. */
class FoamJob {
  public final reports:Array<RulednessReport> = [];
  final stock:SetupStock;
  final frame:WireFrame;
  final block:Fixture;
  final offsets:ReadonlyArray<Vec3>;
  final protectedParts:Array<Array<Fixture>>;
  var current:StationPoints;
  var ops:Array<ToolpathOp> = [];
  var operations = 0;

  public function new(public final setup:Setup, initial:StationPoints, public final settings:FoamCutSettings,
      public final heater:String = "wire",
      ?protectedParts:Array<Array<Fixture>>) {
    if (heater == "") {
      throw "Foam job needs setup, initial stations, settings and a heater channel";
    }
    final stock = setup.stock;
    final frame = setup.wireFrame;
    if (stock == null || frame == null || Math.abs(frame.direction.z) > 1e-10) {
      throw "Foam job needs stock and a horizontal wire frame";
    }
    this.stock = stock;
    this.frame = frame;
    offsets = setup.wireSet?.offsets ?? [Vec3(0, 0, 0)];
    if (protectedParts != null && protectedParts.length != offsets.length) {
      throw "Protected parts need one list per installed wire";
    }
    this.protectedParts = protectedParts == null ? [for (_ in offsets) []] : [
      for (parts in protectedParts) parts.copy()
    ];
    block = Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top);
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        for (z in [stock.bottom, stock.top]) {
          final w = frame.local(Vec3(x, y, z)).z;
          if (w < frame.stationA - settings.tolerance || w > frame.stationB + settings.tolerance) {
            throw "Foam material stations must enclose the block along the wire";
          }
        }
      }
    }
    current = {a: initial.a, b: initial.b};
    clearance(Ruled(Line(initial.a, initial.a), Line(initial.b, initial.b)), false);
  }

  /** A constant section between the setup's two material stations. */
  public function profile(profile:FoamProfile, ?featureRef:String):FoamJob {
    return ruled(FoamProfile([
      for (curve in profile.segments) GeometryOffset.translate(curve, [0.0, 0, frame.stationA - profile.station])
    ]), FoamProfile([
      for (curve in profile.segments) GeometryOffset.translate(curve, [0.0, 0, frame.stationB - profile.station])
    ]), null, featureRef);
  }

  /** Pair station profiles using original segment-start synchronization. */
  public function ruled(a:FoamProfile, b:FoamProfile, ?syncPoints:Array<ProfileSync>, ?featureRef:String):FoamJob {
    if (Math.abs(a.station - frame.stationA) > 1e-12 || Math.abs(b.station - frame.stationB) > 1e-12) {
      throw "Foam profiles must lie at the setup's ordered material stations";
    }
    for (offset in offsets) {
      withinStock(translated(a, offset));
      withinStock(translated(b, offset));
    }
    sections(a, b, syncPoints);
    var compensatedA:FoamProfile;
    var compensatedB:FoamProfile;
    var compensatedSync:Array<ProfileSync>;
    var curves:RuledCurves;
    final field = settings.kerfField;
    if (field == null) {
      final compensated = FoamCompensation(a, b, settings.kerfA / 2, settings.kerfB / 2, syncPoints,
        settings.tolerance / 8, settings.maxSegments);
      compensatedA = compensated.a;
      compensatedB = compensated.b;
      compensatedSync = compensated.syncPoints;
      curves = compensated.curves;
    } else {
      final compensated = FoamVariableCompensation(a, b, field, settings.feed, syncPoints, {
        tolerance: settings.tolerance,
        maxSegments: settings.maxSegments,
        maxCalculations: settings.maxCalculations
      });
      compensatedA = compensated.a;
      compensatedB = compensated.b;
      compensatedSync = compensated.syncPoints;
      curves = compensated.curves;
    }
    sections(compensatedA, compensatedB, compensatedSync);
    final route = FoamLeadRoute(curves, a.signedArea, setup, settings, protectedParts);
    emit(route.spans, route.outside, route.outside, frame.point(route.above.a).z, featureRef);
    return this;
  }

  /** An open straight cut whose ends are outside stock for every wire. */
  public function slice(start:StationPoints, end:StationPoints, ?featureRef:String):FoamJob {
    clearance(Ruled(Line(start.a, start.a), Line(start.b, start.b)), false);
    clearance(Ruled(Line(end.a, end.a), Line(end.b, end.b)), false);
    var height = stock.safeZ;
    for (offset in offsets) height = Math.max(height, stock.safeZ - frame.vector(offset).z);
    height = Math.max(height, Math.max(frame.point(start.a).z, frame.point(start.b).z)) + settings.clearance;
    emit([Ruled(Line(start.a, end.a), Line(start.b, end.b))], start, end, height, featureRef);
    return this;
  }

  public function position():StationPoints return {a: current.a, b: current.b};

  function emit(curves:Array<PathGeometry>, outsideStart:StationPoints, outsideEnd:StationPoints, safeHeight:Float,
      featureRef:Null<String>):Void {
    for (curve in curves) clearance(curve, true);
    final first = RuledGeometry.pointsAt(curves[0], 0);
    final pending:Array<ToolpathOp> = [];
    var cursor = current;
    final source = Provenance.cam(operations, featureRef);
    function move(kind:MoveKind, to:StationPoints, heated:Bool):Void {
      if (cursor.a.distanceTo(to.a) <= 1e-12 && cursor.b.distanceTo(to.b) <= 1e-12) return;
      final geometry = Ruled(Line(cursor.a, to.a), Line(cursor.b, to.b));
      clearance(geometry, heated);
      pending.push(Move(kind, geometry, heated ? settings.feed : 0, heated ? settings.blend : 0, source));
      cursor = to;
    }
    final height = Math.max(safeHeight, Math.max(frame.point(current.a).z, frame.point(current.b).z));
    final raised:StationPoints = {
      a: FoamLeadRoute.raised(current.a, height, frame),
      b: FoamLeadRoute.raised(current.b, height, frame)
    };
    final above:StationPoints = {
      a: FoamLeadRoute.raised(outsideStart.a, height, frame),
      b: FoamLeadRoute.raised(outsideStart.b, height, frame)
    };
    final exitAbove:StationPoints = {
      a: FoamLeadRoute.raised(outsideEnd.a, height, frame),
      b: FoamLeadRoute.raised(outsideEnd.b, height, frame)
    };
    pending.push(Heat(heater, Power(0), false, source));
    move(Rapid, raised, false);
    move(Rapid, above, false);
    move(Rapid, outsideStart, false);
    pending.push(Heat(heater, Power(settings.power), true, source));
    pending.push(Dwell(settings.warmupSeconds, source));
    move(Cut, first, true);
    for (geometry in curves) {
      pending.push(Move(Cut, geometry, settings.feed, settings.blend, source));
      cursor = RuledGeometry.pointsAt(geometry, RuledGeometry.length(geometry));
    }
    move(Cut, outsideEnd, true);
    pending.push(Heat(heater, Power(0), false, source));
    move(Rapid, exitAbove, false);
    ops = ops.concat(pending);
    current = cursor;
    operations++;
  }

  /** Borrow a CAD part in mm, independently check its ruledness, then emit. */
  public function fromSolid(part:Part, ?featureRef:String):FoamJob {
    final plane = Plane(Vector(frame.origin.x * 1000, frame.origin.y * 1000, frame.origin.z * 1000),
      Vector(frame.u.x, frame.u.y, frame.u.z),
      Vector(frame.direction.x, frame.direction.y, frame.direction.z));
    final solid = RuledSolid.fromPart(part, plane, frame.stationA, frame.stationB, {
      tolerance: settings.tolerance,
      intermediatePlanes: 9,
      maxSamples: settings.maxSegments
    });
    ruled(solid.a, solid.b, null, featureRef);
    reports.push(solid.report);
    return this;
  }

  public function finish():ToolpathProgram {
    if (operations == 0) throw "Foam job has no cutting operations";
    final program = ToolpathProgram(ops.concat([End(Provenance.cam(operations))]), ToolLibrary(), [setup]);
    return program;
  }

  function clearance(geometry:PathGeometry, heated:Bool):Void {
    // Power-off does not instantly cool a wire. Preserve clearance for the
    // supplied thermal kerf throughout approach and retraction too.
    final radius = settings.radius();
    for (i in 0...offsets.length) {
      final offset = offsets[i];
      final shifted = GeometryOffset.translate(geometry, [offset.x, offset.y, 0.0]);
      if (!heated && !WireSweptClearance.clear(shifted, frame, block, radius, settings.tolerance / 8,
        settings.maxSegments)) {
        throw 'Cold wire $i motion cannot be certified clear of the foam block';
      }
      for (fixture in stock.fixtures.concat(protectedParts[i])) {
        if (!WireSweptClearance.clear(shifted, frame, fixture, radius, settings.tolerance / 8, settings.maxSegments)) {
          throw 'Wire $i motion cannot be certified clear of fixture "${fixture.name}"';
        }
      }
    }
  }

  static function translated(profile:FoamProfile, offset:Vec3):FoamProfile
    return FoamProfile([for (curve in profile.segments) GeometryOffset.translate(curve,
      [offset.x, offset.y, 0.0])]);

  /** Simplicity at checked sections is separate from the CAD surface
      comparison in fromSolid and the continuous lead certificate. */
  function sections(a:FoamProfile, b:FoamProfile, syncPoints:Null<Array<ProfileSync>>):Void {
    RuledCurves(a, b, syncPoints, settings.maxSegments);
    final left = a.sample(settings.tolerance / 8, settings.maxSegments);
    final right = b.sample(settings.tolerance / 8, settings.maxSegments);
    final sync = syncPoints ?? (if (a.segments.length == b.segments.length) [
      for (i in 0...a.segments.length) ProfileSync(i, i)
    ] else [ProfileSync(0, 0)]);
    final paired = RuledProfiles(left.contour, right.contour, [
      for (point in sync) ProfileSync(left.knots[point.a], right.knots[point.b])
    ]);
    for (i in 1...10) paired.section(i / 10);
  }

  function withinStock(profile:FoamProfile):Void {
    final lows = [stock.minX, stock.minY, stock.bottom];
    final highs = [stock.maxX, stock.maxY, stock.top];
    final u = [frame.u.x, frame.u.y, frame.u.z];
    final v = [frame.v.x, frame.v.y, frame.v.z];
    for (curve in profile.segments) {
      final values = [GeometryTools.pointAt(curve, 0), GeometryTools.pointAt(curve, GeometryTools.length(curve))];
      if (curve is Arc(c, r, start, sweep)) {
        for (axis in 0...3) {
          final phase = Math.atan2(v[axis], u[axis]);
          final end = start + sweep;
          final first = Math.ceil((Math.min(start, end) - phase) / Math.PI);
          final last = Math.floor((Math.max(start, end) - phase) / Math.PI);
          for (i in 0...(last - first + 1)) {
            final angle = phase + (first + i) * Math.PI;
            values.push(Vec3(c.x + r * Math.cos(angle), c.y + r * Math.sin(angle), c.z));
          }
        }
      }
      for (point in values) {
        final world = frame.point(point);
        final coords = [world.x, world.y, world.z];
        for (axis in 0...3) {
          if (coords[axis] < lows[axis] - settings.tolerance || coords[axis] > highs[axis] + settings.tolerance) {
            throw 'Foam target profile lies outside stock on coordinate $axis';
          }
        }
      }
    }
  }
}
