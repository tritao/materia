package materia.toolpath.setup;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.ToolLibrary;

/** Stock, clearance and clamp checks in the same work coordinates as CAM IR. */
class Setup {
  /** Translation from work coordinates to machine coordinates, in metres. */
  public final workOrigin:Vec3;
  public final stock:Null<SetupStock>;
  public final wireFrame:Null<WireFrame>;
  public final wireSet:Null<WireSet>;

  public function new(public final id:String, workOrigin:Vec3, ?stock:SetupStock, ?wireFrame:WireFrame,
      ?wireSet:WireSet) {
    if (id == null || id == "") throw "setup needs an ID";
    if (workOrigin == null || !Math.isFinite(workOrigin.x)
      || !Math.isFinite(workOrigin.y) || !Math.isFinite(workOrigin.z)) {
      throw "setup needs a finite work origin";
    }
    this.workOrigin = workOrigin;
    this.stock = stock;
    this.wireFrame = wireFrame;
    if (wireSet != null && wireFrame == null) throw "An installed wire set needs a wire frame";
    this.wireSet = wireSet;
  }

  /**
    Rejects a program before export. The cutter clearance column and finite
    shank/holder bands are swept at the physical tip, after the active G43 length.
   **/
  public function validate(ops:Array<ToolpathOp>, tools:ToolLibrary):Void {
    if (ops == null || tools == null) throw "CAM export needs a program and machine";
    if (stock == null) throw "CAM validation needs stock and clearance bounds";
    final frame = ToolpathFrame(tools, [this]);
    var radius = 0.0;
    var profile:Null<CutterProfile> = null;
    for (op in ops) {
      frame.advance(op);
      switch op {
        case ToolChange(number, span):
          final tool = tools.tool(number);
          if (tool.diameter <= 0.0) fail(span, 'tool $number needs a positive diameter');
          radius = tool.diameter * 0.5;
          profile = tool.profile();
        case Move(Rapid, geometry, _, _, span), Move(Link, geometry, _, _, span), Move(Retract, geometry, _, _, span):
          checkPath(GeometryOffset.translate(geometry, frame.toTip()), span, radius, false, profile);
        case Move(_, geometry, _, _, span):
          checkPath(GeometryOffset.translate(geometry, frame.toTip()), span, radius, true, profile);
        case _:
      }
    }
  }

  function checkPath(geometry:PathGeometry,
      span:Provenance, radius:Float, cutting:Bool, profile:Null<CutterProfile>):Void {
    if (geometry is Ruled(_, _)) {
      throw "Wire stock and clearance need wire process checks";
    }
    final stock = this.stock;
    if (stock == null) throw "CAM validation needs stock and clearance bounds";
    final length = GeometryTools.length(geometry);
    final start = GeometryTools.pointAt(geometry, 0.0);
    final end = GeometryTools.pointAt(geometry, length);
    if (cutting && Math.min(start.z, end.z) < stock.bottom - stock.breakthroughAllowance - 1e-9) {
      fail(span,
        'cut goes below stock bottom/spoilboard allowance ${stock.bottom - stock.breakthroughAllowance}');
    }
    if (!cutting && (Math.abs(start.x - end.x) > 1e-9 || Math.abs(start.y - end.y) > 1e-9) && Math.min(start.z,
      end.z) < stock.safeZ - 1e-9) {
      fail(span,
        'rapid traverse is below safe Z ${stock.safeZ}');
    }
    // Short chords plus their maximum arc sagitta conservatively cover a curved path.
    var segments = switch geometry {
      case Ruled(_, _):
        throw "Wire stock and clearance need wire process checks";
      case Line(_, _):
        1;
      case Arc(_, arcRadius, _, sweep), Circular(_, arcRadius, _, sweep, _, _):
        Math.ceil(Math.max(length / 0.00025, Math.abs(sweep) * Math.sqrt(arcRadius / 0.000001) / 4.0));
    };
    segments = Math.max(1, segments).toInt();
    var previous = start;
    for (index in 1...(segments + 1)) {
      final current = GeometryTools.pointAt(geometry, index == segments ? length : length * index / segments);
      final margin = switch geometry {
        case Ruled(_, _):
          throw "Wire stock and clearance need wire process checks";
        case Line(_, _):
          0.0;
        case Arc(_, arcRadius, _, sweep), Circular(_, arcRadius, _, sweep, _, _):
          arcRadius * (1.0 - Math.cos(Math.abs(sweep) / segments / 2.0));
      };
      for (fixture in stock.fixtures) {
        if (intersectsFixture(previous, current, radius + margin, fixture)) {
          fail(span,
            'cutter intersects fixture "${fixture.name}"');
        }
        if (profile != null) {
          for (segment in profile.segments) {
            if (CutterProfile.zoneOf(segment) != Cutting) {
              final a = CutterProfile.startOf(segment);
              final b = CutterProfile.endOf(segment);
              final outer = switch segment {
                case Line(r0, _, r1, _, _):
                  Math.max(r0, r1);
                case Arc(cr, cz, r0, z0, _, _, _):
                  cr + Math.sqrt((r0 - cr) * (r0 - cr) + (z0 - cz) * (z0 - cz));
              };
              if (outer > radius && intersectsFixture(previous,
                current,
                outer + margin,
                fixture,
                Math.min(a.z, b.z),
                Math.max(a.z, b.z))) {
                fail(span,
                  'non-cutting tool profile intersects fixture "${fixture.name}"');
              }
            }
          }
        }
      }
      previous = current;
    }
  }

  static function intersectsFixture(a:Vec3,
      b:Vec3,
      radius:Float,
      fixture:Fixture,
      lowZ:Float = 0,
      highZ:Float = Math.POSITIVE_INFINITY):Bool {
    // A cutter tip below the clamp can still leave its shank inside it.
    if (Math.min(a.z, b.z) > fixture.maxZ) return false;
    var lo = 0.0;
    var hi = 1.0;
    // Clip the segment to the fixture's vertical range, then to its expanded XY box.
    for (bound in [
      {origin: a.z, delta: b.z - a.z, min: fixture.minZ - highZ, max: fixture.maxZ - lowZ},
      {origin: a.x, delta: b.x - a.x, min: fixture.minX - radius, max: fixture.maxX + radius},
      {origin: a.y, delta: b.y - a.y, min: fixture.minY - radius, max: fixture.maxY + radius}
    ]) {
      if (Math.abs(bound.delta) < 1e-14) {
        if (bound.origin < bound.min || bound.origin > bound.max) return false;
      } else {
        final first = (bound.min - bound.origin) / bound.delta;
        final last = (bound.max - bound.origin) / bound.delta;
        lo = Math.max(lo, Math.min(first, last));
        hi = Math.min(hi, Math.max(first, last));
        if (lo > hi) return false;
      }
    }
    return true;
  }

  static function fail(span:Provenance, detail:String):Void throw 'CAM setup line ${span.line}: $detail';
}
