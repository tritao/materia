package materia.machine.structural;

import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.machine.component.Solids;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;

typedef SectionBounds = {
  var minX:Float;
  var maxX:Float;
  var minY:Float;
  var maxY:Float;
}

/** A cross-section factory for `FrameAssembly` members: `geometry(length)` extrudes the section
 * along local +Z from z=0 to z=length, matching every other machinekit generator's axis
 * convention. `RectTube`, `RoundTube`, `Angle`, `Channel`, and `FlatBar` implement this.
 */
interface StructuralProfile {
  function profileDesignation():String;
  function profileDescription():String;
  function sectionBounds():SectionBounds;
  function geometry(length:Float):Part;
  /** Saint-Venant torsion constant, mm⁴ (`Sections.of` measures the rest from the geometry). */
  function torsionConstant():Float;
}

/** A profile a recording can extrude: `record` adds the same body as `geometry(length)` to `b` and returns it. */
interface RecordedProfile extends StructuralProfile {
  function record(b:materia.cad.parametric.recording.DocumentBuilder, length:Float):materia.cad.parametric.Feature;
}

/** Where a member's stock sits: its length node to node, the stock added for mitres, and the plane its section is placed in. */
private typedef MemberPlacement = {
  var length:Float;
  var startExtension:Float;
  var endExtension:Float;
  var section:SectionBounds;
  var plane:Plane;
}

/** End treatment for one structural member. A mitre's `setback` is the axial difference between
 * the short and long points across the section; its plane passes through the frame node. The long
 * point is on local -X at either end. A cope's
 * `setback` is the radius of a cylindrical tool whose axis follows the mating member through the
 * shared node.
 */
enum FrameEndCut {
  Square;
  Mitre(setback:Float);
  Cope(setback:Float);
}

/** Lengths of one profile aggregated across every member that uses it. `totalLength` sums the
 * members' cut lengths after their explicit end setbacks.
 */
typedef CutListLine = {
  var designation:String;
  var description:String;
  var quantity:Int;
  var totalLength:Float;
}

/** Builds a structural frame from named 3D points and members that extrude a `StructuralProfile`
 * between two points. A frame is one rigid weldment, not a kinematic mechanism, so members carry
 * no assembly joints: `geometry(name)` returns the member's `Part` already placed in world space.
 *
 * Members are placed by their centreline nodes. Square and coped members keep node-to-node stock;
 * mitre planes pass through the nodes and add stock to reach the long points. `length` is the
 * node-to-node distance, while `cutLength` and `cutList` report stock lengths including mitres.
 *
 * Section orientation: the profile's local +Z runs from `start` to `end`, its local +Y (a
 * channel's `height`, an angle's `legB`, a tube's `height`) follows `reference` projected
 * perpendicular to the member's axis, and its local +X is +Y x +Z. `reference` defaults to +Z,
 * or +Y when the member is nearly vertical, matching the axis-picking convention CadKit's own
 * examples use for arbitrary-direction placement; a `reference` parallel to the member is an
 * error.
 */
typedef FrameMember = {
  var name:String;
  var start:String;
  var end:String;
  var profile:StructuralProfile;
  var reference:Null<Vector>;
  var startCut:FrameEndCut;
  var endCut:FrameEndCut;
}

class FrameAssembly {
  final points:Map<String, Vector> = Map();
  final members:Array<FrameMember> = [];

  public function new() {}

  /** The frame's nodes by name. */
  public function pointList():ReadonlyMap<String, Vector> return points;

  /** The frame's members. */
  public function memberList():ReadonlyArray<FrameMember> return members;

  public function point(name:String, x:Float, y:Float, z:Float):Void {
    if (name == null || name == "" || points.exists(name)) throw 'Duplicate frame point "$name"';
    points.set(name, Vector(x, y, z));
  }

  public function member(name:String,
      start:String,
      end:String,
      profile:StructuralProfile,
      ?reference:Vector,
      ?startCut:FrameEndCut,
      ?endCut:FrameEndCut):Void {
    if (name == null || name == "") throw "Frame member needs a name";
    for (existing in members) {
      if (existing.name == name) throw 'Duplicate frame member "$name"';
    }
    if (!points.exists(start)) throw 'Unknown frame point "$start"';
    if (!points.exists(end)) throw 'Unknown frame point "$end"';
    if (start == end) throw 'Member "$name" needs distinct endpoints';
    if (reference != null && !(reference.length() > 1e-9)) throw 'Member "$name" reference has zero length';
    final resolvedStartCut = startCut ?? Square;
    final resolvedEndCut = endCut ?? Square;
    validateCut(resolvedStartCut);
    validateCut(resolvedEndCut);
    members.push({
      name: name,
      start: start,
      end: end,
      profile: profile,
      reference: reference,
      startCut: resolvedStartCut,
      endCut: resolvedEndCut
    });
  }

  /** Copies of authored centreline data; does not expose mutable frame internals. */
  public function analysisMembers():Array<{
    name:String,
    start:Vector,
    end:Vector,
    reference:Vector,
    profile:StructuralProfile
  }> {
    final result:Array<{name:String, start:Vector, end:Vector, reference:Vector, profile:StructuralProfile}> = [];
    for (m in members) {
      final a:Vector = requirePoint(m.start);
      final b:Vector = requirePoint(m.end);
      final direction:Vector = b.subtract(a).normalized();
      final ref:Vector = m.reference ?? (if (Math.abs(direction.z) < 0.9) Vector(0,
        0, 1) else Vector(0, 1, 0));
      result.push({
        name: m.name,
        start: Vector(a.x, a.y, a.z),
        end: Vector(b.x, b.y, b.z),
        reference: Vector(ref.x, ref.y, ref.z),
        profile: m.profile
      });
    }
    return result;
  }

  /** Straight-line distance between the frame nodes on a member's centreline. */
  public function length(name:String):Float {
    final m = find(name);
    return requirePoint(m.end).subtract(requirePoint(m.start)).length();
  }

  /* Stock length between the mitre long points; square and coped ends remain node-to-node. */
  /** Exact end-cut inputs for a member's manufacturing revision. */
  public function cutRevisionKey(name:String):String {
    final member = find(name);
    function key(cut:FrameEndCut):String return switch cut {
      case Square: "square";
      case Mitre(setback): "mitre:" + materia.machine.component.ComponentNumberKey.encode(setback);
      case Cope(setback): "cope:" + materia.machine.component.ComponentNumberKey.encode(setback);
    };
    return key(member.startCut) + "|" + key(member.endCut);
  }

  public function cutLength(name:String):Float {
    final m = find(name);
    return length(name) + mitreLongPoint(m.profile, m.startCut) + mitreLongPoint(m.profile, m.endCut);
  }

  function placement(m:FrameMember):MemberPlacement {
    final start = requirePoint(m.start);
    final end = requirePoint(m.end);
    final axis = end.subtract(start);
    final len = axis.length();
    if (!(len > 1e-9)) throw 'Member "${m.name}" has coincident endpoints';
    final direction = axis.scale(1 / len);
    final reference = m.reference ?? (if (Math.abs(direction.dot(Vector.Z())) < 0.9) Vector.Z() else Vector.Y());
    // Local X = reference x direction makes local Y = direction x X the reference's
    // component perpendicular to the member.
    var sideways = reference.cross(direction);
    if (!(sideways.length() > 1e-6 * reference.length()))
      throw 'Member "${m.name}" reference is parallel to its axis; pick a reference across the member';
    sideways = sideways.normalized();
    final startExtension = mitreLongPoint(m.profile, m.startCut);
    return {
      length: len,
      startExtension: startExtension,
      endExtension: mitreLongPoint(m.profile, m.endCut),
      section: m.profile.sectionBounds(),
      plane: Plane(start.subtract(direction.scale(startExtension)), sideways, direction)
    };
  }

  /** The member's `Part` placed in world space along its endpoints and extended to mitre long points. */
  public function geometry(name:String):Part {
    final ownedParts:Array<Part> = [];
    return Solids.building(ownedParts, tracked -> {
      final m = find(name), at = placement(m);
      var body = m.profile.geometry(at.length + at.startExtension + at.endExtension);
      tracked.push(body);
      body = applyEndCut(body, m.startCut, true, at.length, at.startExtension, at.section);
      tracked.push(body);
      body = applyEndCut(body, m.endCut, false, at.length, at.startExtension, at.section);
      tracked.push(body);
      final placed = body.placed(Location(at.plane));
      body.close();
      body = placed;
      tracked.push(body);
      for (atStart in [true, false]) {
        if (isCope(atStart ? m.startCut : m.endCut)) {
          final c = cope(m, atStart, at.section);
          final raw = Part.cylinderSpan(c.radius, -c.length / 2, c.length / 2);
          tracked.push(raw);
          final tool = raw.placed(Location(Plane(c.node, c.xDirection, c.axis)));
          tracked.push(tool);
          body = Solids.cut(body, [tool]);
          tracked.push(body);
        }
      }
      return body;
    });
  }

  /** What `geometry(name)` builds, recorded in `b`: the member's profile, its mitres, placed, then its copes. */
  public function recordMember(b:materia.cad.parametric.recording.DocumentBuilder,
      name:String):materia.cad.parametric.Feature {
    final m = find(name);
    final at = placement(m);
    final profile = m.profile as? RecordedProfile ?? throw 'Member "$name" has a profile a recording cannot extrude';
    var body = profile.record(b, at.length + at.startExtension + at.endExtension);
    for (atStart in [true, false]) {
      if ((atStart ? m.startCut : m.endCut) is Mitre(setback)) {
        final tool = mitre(at.length, at.startExtension, at.section, atStart, setback);
        body = b.label(b.intersect(body, b.extrude(b.polygon(tool.points, tool.plane), tool.depth)),
          atStart ? "Start mitre" : "End mitre");
      }
    }
    body = b.placeIn(body, at.plane);
    for (atStart in [true, false]) {
      if (isCope(atStart ? m.startCut : m.endCut)) {
        final c = cope(m, atStart, at.section);
        body = b.label(b.cutAll(body, [b.cylinderAlong(c.node, c.axis, c.radius, -c.length / 2, c.length / 2)],
          [atStart ? "Start cope" : "End cope"]),
          atStart ? "Start coped" : "End coped");
      }
    }
    return body;
  }

  /** The members `names` recorded in `b` and joined into one body labelled `label`, each member's steps grouped under its name. */
  public function recordMembers(b:materia.cad.parametric.recording.DocumentBuilder, names:Array<String>,
      label:String):materia.cad.parametric.Feature {
    final bodies:Array<materia.cad.parametric.Feature> = [];
    for (name in names) b.group(name, () -> bodies.push(b.label(recordMember(b, name), "Member")));
    return bodies.length == 1 ? bodies[0] : b.label(b.unionAll(bodies), label);
  }

  /** Cut lengths aggregated by profile designation, in first-used order. */
  public function cutList():Array<CutListLine> {
    final byDesignation:Map<String, CutListLine> = Map();
    final order:Array<String> = [];
    for (m in members) {
      final designation = m.profile.profileDesignation();
      final len = cutLength(m.name);
      final line = byDesignation.get(designation);
      if (line == null) {
        byDesignation.set(designation,
          {designation: designation, description: m.profile.profileDescription(), quantity: 1, totalLength: len});
        order.push(designation);
      } else {
        byDesignation.set(designation, {
          designation: line.designation,
          description: line.description,
          quantity: line.quantity + 1,
          totalLength: line.totalLength + len
        });
      }
    }
    final lines:Array<CutListLine> = [];
    for (designation in order) {
      final line = byDesignation.get(designation);
      if (line != null) lines.push(line);
    }
    return lines;
  }

  function requirePoint(name:String):Vector {
    final point = points.get(name);
    if (point == null) throw 'Unknown frame point "$name"';
    return point;
  }

  function find(name:String):FrameMember {
    for (m in members) {
      if (m.name == name) return m;
    }
    throw 'Unknown frame member "$name"';
  }

  static function validateCut(cut:FrameEndCut):Void {
    switch cut {
      case Square:
      case Mitre(setback) | Cope(setback):
        if (!(setback > 0) || !Math.isFinite(setback)) throw "Frame end-cut setback must be positive";
    }
  }

  static function mitreLongPoint(profile:StructuralProfile, cut:FrameEndCut):Float {
    return switch cut {
      case Mitre(setback):
        final bounds = profile.sectionBounds();
        final width = bounds.maxX - bounds.minX;
        setback * Math.max(Math.abs(bounds.minX), Math.abs(bounds.maxX)) / width;
      case Square | Cope(_):
        0;
    };
  }

  static function applyEndCut(body:Part,
      cut:FrameEndCut,
      atStart:Bool,
      length:Float,
      startOffset:Float,
      bounds:SectionBounds):Part {
    return switch (cut) {
      case Square:
        body;
      case Mitre(setback):
        final tool = mitreTool(length, startOffset, bounds, atStart, setback);
        intersectClosing(body, tool);
      case Cope(_):
        body;
    };
  }

  static function mitreTool(length:Float, startOffset:Float, bounds:SectionBounds, atStart:Bool, setback:Float):Part {
    final tool = mitre(length, startOffset, bounds, atStart, setback);
    final sketch = Sketch.polygon(tool.points, tool.plane);
    defer sketch.close();
    final result = sketch.extrude(tool.depth);
    return result;
  }

  /** The prism a mitre keeps of the stock: a polygon in `plane`, extruded `depth` along its normal. */
  static function mitre(length:Float, startOffset:Float, bounds:SectionBounds, atStart:Bool, setback:Float):{
    points:Array<Vector>,
    plane:Plane,
    depth:Float
  } {
    final xSpan = bounds.maxX - bounds.minX;
    final xMargin = Math.max(1, xSpan * 0.1);
    final x0 = bounds.minX - xMargin, x1 = bounds.maxX + xMargin;
    final z0 = startOffset + setback * x0 / xSpan;
    final z1 = startOffset + setback * x1 / xSpan;
    final endNode = startOffset + length;
    final far = endNode + Math.abs(setback) + 1;
    final points = atStart ? [Vector(x0, z0), Vector(x1, z1), Vector(x1, far), Vector(x0, far)] : [
      Vector(x0, -far),
      Vector(x1, -far),
      Vector(x1, endNode - (z1 - startOffset)),
      Vector(x0, endNode - (z0 - startOffset))
    ];
    final yMargin = Math.max(1, (bounds.maxY - bounds.minY) * 0.1);
    return {
      points: points,
      plane: Plane(Vector(0, bounds.maxY + yMargin, 0), Vector.X(), Vector.Y().scale(-1)),
      depth: bounds.maxY - bounds.minY + 2 * yMargin
    };
  }

  /** The cylinder a cope cuts: through the shared node along the mating member, `length` long. */
  function cope(member:FrameMember, atStart:Bool, bounds:SectionBounds):{
    node:Vector,
    axis:Vector,
    xDirection:Vector,
    radius:Float,
    length:Float
  } {
    final node = atStart ? member.start : member.end;
    var mating:Null<FrameMember> = null;
    for (candidate in members) {
      if (candidate.name != member.name
        && (candidate.start == node || candidate.end == node)) {
        mating = candidate;
        break;
      }
    }
    if (mating == null) throw 'Member "${member.name}" cope at "$node" needs a mating member';
    final mateDirection = requirePoint(mating.end).subtract(requirePoint(mating.start)).normalized();
    final memberDirection = requirePoint(member.end).subtract(requirePoint(member.start)).normalized();
    var xDirection = memberDirection.cross(mateDirection);
    if (!(xDirection.length()
      > 1e-8)) {
      throw 'Member "${member.name}" cope at "$node" needs a non-parallel mating member';
    }
    xDirection = xDirection.normalized();
    final setback = switch (atStart ? member.startCut : member.endCut) {
      case Cope(radius):
        radius;
      default:
        throw "Expected cope end cut";
    };
    final radius = Math.min(setback, Math.max(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY));
    return {
      node: requirePoint(node),
      axis: mateDirection,
      xDirection: xDirection,
      radius: radius,
      length: 2 * (Math.max(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY) + radius + 1)
    };
  }

  static function isCope(cut:FrameEndCut):Bool return switch cut {
    case Cope(_):
      true;
    case Square | Mitre(_):
      false;
  };

  static function intersectClosing(base:Part, tool:Part):Part {
    defer {
      base.close();
      tool.close();
    }
    final result = base.intersect(tool);
    return result;
  }
}
