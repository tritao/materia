package camkit.foam;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import camkit.foam.RuledProfiles.ProfileSync;
import camkit.foam.Ruledness.RulednessReport;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.HeatSetpoint;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.RuledGeometry.StationPoints;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.setup.WireFrame;
import toolpathkit.setup.WireSweptClearance;
import toolpathkit.tool.ToolLibrary;

/** Closed-profile hot-wire CAM. All authored geometry is local to the setup's
    wire frame, in metres. Initial points are measured station coordinates in
    that same frame; setup.workOrigin places the program in machine space.
    Failed operations leave the job unchanged. Returned programs keep exact
    paired lines/arcs, with cold traverses, power waits and heated leads. */
class FoamJob {
  public final setup:Setup;
  public final settings:FoamCutSettings;
  public final reports:Array<RulednessReport> = [];
  public final heater:String;
  final stock:SetupStock;
  final frame:WireFrame;
  final block:Fixture;
  final offsets:ReadonlyArray<Vec3>;
  final protectedParts:Array<Array<Fixture>>;
  var current:StationPoints;
  var ops:Array<ToolpathOp> = [];
  var operations = 0;

  public function new(setup:Setup, initial:StationPoints, settings:FoamCutSettings, heater:String = "wire",
      ?protectedParts:Array<Array<Fixture>>) {
    if (heater.length == 0) {
      throw "Foam job needs setup, initial stations, settings and a heater channel";
    }
    var stock = setup.stock;
    var frame = setup.wireFrame;
    if (stock == null || frame == null || Math.abs(frame.direction.z) > 1e-10) {
      throw "Foam job needs stock and a horizontal wire frame";
    }
    this.setup = setup;
    this.settings = settings;
    this.heater = heater;
    this.stock = stock;
    this.frame = frame;
    offsets = setup.wireSet == null ? [new Vec3(0, 0, 0)] : setup.wireSet.offsets;
    if (protectedParts != null && protectedParts.length != offsets.length) {
      throw "Protected parts need one list per installed wire";
    }
    this.protectedParts = protectedParts == null ? [for (_ in offsets)[]] : [
      for (parts in protectedParts) parts.copy()
    ];
    block = new Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top);
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        for (z in [stock.bottom, stock.top]) {
          var w = frame.local(new Vec3(x, y, z)).z;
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
    return ruled(new FoamProfile([
      for (curve in profile.segments) GeometryOffset.translate(curve, [0.0, 0, frame.stationA - profile.station])
    ]), new FoamProfile([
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
    var field = settings.kerfField;
    if (field == null) {
      var compensated = new FoamCompensation(a, b, settings.kerfA / 2, settings.kerfB / 2, syncPoints,
        settings.tolerance / 8, settings.maxSegments);
      compensatedA = compensated.a;
      compensatedB = compensated.b;
      compensatedSync = compensated.syncPoints;
      curves = compensated.curves;
    } else {
      var compensated = new FoamVariableCompensation(a, b, field, settings.feed, syncPoints, settings.tolerance,
        settings.maxSegments, settings.maxCalculations);
      compensatedA = compensated.a;
      compensatedB = compensated.b;
      compensatedSync = compensated.syncPoints;
      curves = compensated.curves;
    }
    sections(compensatedA, compensatedB, compensatedSync);
    var route = new FoamLeadRoute(curves, a.signedArea, setup, settings, protectedParts);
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
    var first = RuledGeometry.pointsAt(curves[0], 0);
    var pending:Array<ToolpathOp> = [];
    var cursor = current;
    var source = Provenance.cam(operations, featureRef);
    function move(kind:MoveKind, to:StationPoints, heated:Bool):Void {
      if (cursor.a.distanceTo(to.a) <= 1e-12 && cursor.b.distanceTo(to.b) <= 1e-12) return;
      var geometry = Ruled(Line(cursor.a, to.a), Line(cursor.b, to.b));
      clearance(geometry, heated);
      pending.push(Move(kind, geometry, heated ? settings.feed : 0, 0, source));
      cursor = to;
    }
    var height = Math.max(safeHeight, Math.max(frame.point(current.a).z, frame.point(current.b).z));
    var raised:StationPoints = {
      a: FoamLeadRoute.raised(current.a, height, frame),
      b: FoamLeadRoute.raised(current.b, height, frame)
    };
    var above:StationPoints = {
      a: FoamLeadRoute.raised(outsideStart.a, height, frame),
      b: FoamLeadRoute.raised(outsideStart.b, height, frame)
    };
    var exitAbove:StationPoints = {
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
      pending.push(Move(Cut, geometry, settings.feed, 0, source));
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
    var plane = new Plane(new Vector(frame.origin.x * 1000, frame.origin.y * 1000, frame.origin.z * 1000),
      new Vector(frame.u.x, frame.u.y, frame.u.z),
      new Vector(frame.direction.x, frame.direction.y, frame.direction.z));
    var solid = RuledSolid.fromPart(part, plane, frame.stationA, frame.stationB, settings.tolerance, 9,
      settings.maxSegments);
    ruled(solid.a, solid.b, null, featureRef);
    reports.push(solid.report);
    return this;
  }

  public function finish():ToolpathProgram {
    if (operations == 0) throw "Foam job has no cutting operations";
    var program = new ToolpathProgram(ops.concat([End(Provenance.cam(operations))]), new ToolLibrary(), [setup]);
    return program;
  }

  function clearance(geometry:PathGeometry, heated:Bool):Void {
    // Power-off does not instantly cool a wire. Preserve clearance for the
    // supplied thermal kerf throughout approach and retraction too.
    var radius = settings.radius();
    for (i in 0...offsets.length) {
      var offset = offsets[i];
      var shifted = GeometryOffset.translate(geometry, [offset.x, offset.y, 0.0]);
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
    return new FoamProfile([for (curve in profile.segments) GeometryOffset.translate(curve,
      [offset.x, offset.y, 0.0])]);

  /** Simplicity at checked sections is separate from the CAD surface
      comparison in fromSolid and the continuous lead certificate. */
  function sections(a:FoamProfile, b:FoamProfile, syncPoints:Null<Array<ProfileSync>>):Void {
    new RuledCurves(a, b, syncPoints, settings.maxSegments);
    var left = a.sample(settings.tolerance / 8, settings.maxSegments);
    var right = b.sample(settings.tolerance / 8, settings.maxSegments);
    var sync = syncPoints == null ? (a.segments.length == b.segments.length ? [
      for (i in 0...a.segments.length) new ProfileSync(i, i)
    ] : [new ProfileSync(0, 0)]) : syncPoints;
    var paired = new RuledProfiles(left.contour, right.contour, [
      for (point in sync) new ProfileSync(left.knots[point.a], right.knots[point.b])
    ]);
    for (i in 1...10) paired.section(i / 10);
  }

  function withinStock(profile:FoamProfile):Void {
    var lows = [stock.minX, stock.minY, stock.bottom];
    var highs = [stock.maxX, stock.maxY, stock.top];
    var u = [frame.u.x, frame.u.y, frame.u.z];
    var v = [frame.v.x, frame.v.y, frame.v.z];
    for (curve in profile.segments) {
      var values = [GeometryTools.pointAt(curve, 0), GeometryTools.pointAt(curve, GeometryTools.length(curve))];
      switch curve {
        case Arc(c, r, start, sweep):
          for (axis in 0...3) {
            var phase = Math.atan2(v[axis], u[axis]);
            var end = start + sweep;
            var first = Math.ceil((Math.min(start, end) - phase) / Math.PI);
            var last = Math.floor((Math.max(start, end) - phase) / Math.PI);
            for (i in 0...(last - first + 1)) {
              var angle = phase + (first + i) * Math.PI;
              values.push(new Vec3(c.x + r * Math.cos(angle), c.y + r * Math.sin(angle), c.z));
            }
          }
        case _:
      }
      for (point in values) {
        var world = frame.point(point);
        var coords = [world.x, world.y, world.z];
        for (axis in 0...3) {
          if (coords[axis] < lows[axis] - settings.tolerance || coords[axis] > highs[axis] + settings.tolerance) {
            throw 'Foam target profile lies outside stock on coordinate $axis';
          }
        }
      }
    }
  }
}
