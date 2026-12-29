package materia.machine.screwdriving;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.threads.Threads;
import materia.cad.threads.Threads.ResolvedThread;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.screwdriving.FastenedAssembly.FasteningPolicy;
import materia.machine.standard.FastenerTightening.TighteningTableRow;
import materia.machine.standard.ScrewFastener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Every seated screw yields either a connection or a diagnostic naming the failure. */
class FasteningsResult {
  public function new(public final fastenings:Array<Fastening>, public final diagnostics:Diagnostics) {}
  public function require():Array<Fastening> {
    diagnostics.throwIfErrors();
    return fastenings;
  }
  public function named(name:String):Null<Fastening> {
    for (fastening in fastenings) {
      if (fastening.name() == name) return fastening;
    }
    return null;
  }
}

private typedef Bore = {
  var index:Int;
  var name:String;
  var radius:Float;
  var minimum:Float;
  var maximum:Float;
}
private typedef ThreadCandidate = {
  var member:String;
  var thread:ResolvedThread;
  var minimum:Float;
  var maximum:Float;
  var bore:Bore;
}

/** Seat mates select the clamped occurrence; semantic named threads select the threaded occurrence. */
class Fastenings {
  public static inline final TOLERANCE:Float = 1e-4;

  public static function find(assembly:MachineAssembly, policies:Map<String, FasteningPolicy> = null):FasteningsResult {
    final diagnostics = Diagnostics();
    var fastenings:Array<Fastening> = [];
    final parts:Map<String, Part> = [];
    final components:Map<String, MachineComponent> = [];
    final threads:Map<String, Array<ResolvedThread>> = [];
    try {
      final poses = assembly.solvedPoses();
      for (entry in assembly.components()) {
        components.set(entry.id, entry.component);
        if (!entry.component.hasGeometry()) continue;
        try {
          final pose = poses.get(entry.id);
          if (pose == null) throw 'Missing solved pose for "${entry.id}"';
          final part = posed(entry.component.geometry(ComponentDetail.Preview), pose);
          parts.set(entry.id, part);
          threads.set(entry.id, Threads.of(part));
        } catch (error:Exception) {
          diagnostics.error("fastening.thread-reference", entry.id, '${entry.id}: $error');
        }
      }
      final memberIds = [for (member in components.keys()) member];
      std.Comparison.sort(memberIds);
      final visited:Map<String, Bool> = [];
      final ambiguousSeats:Map<String, Bool> = [];
      for (joint in assembly.definition().joints) {
        if (joint.type != "fixed") continue;
        final parent = components.get(joint.parent);
        final child = components.get(joint.child);
        var screwId:Null<String> = null;
        var clampedId:Null<String> = null;
        if ((child is ScrewFastener) && joint.childConnector == "head") {
          screwId = joint.child;
          clampedId = joint.parent;
        } else if ((parent is ScrewFastener) && joint.parentConnector == "head") {
          screwId = joint.parent;
          clampedId = joint.child;
        } else {
          continue;
        }
        final id = screwId;
        final clamp = clampedId;
        if (id == null || clamp == null) continue;
        if (visited.exists(id)) {
          ambiguousSeats.set(id, true);
          diagnostics.error("fastening.ambiguous-seat", id, '$id has more than one fixed head seat');
          continue;
        }
        visited.set(id, true);
        final screw = components.get(id) as? ScrewFastener;
        if (screw == null) continue;
        final screwThreads = threads.get(id);
        final clampPart = parts.get(clamp);
        if (screwThreads == null || screwThreads.length != 1 || clampPart == null) {
          diagnostics.error("fastening.missing-geometry",
            id,
            '$id or its clamped member $clamp has no unique thread geometry');
          continue;
        }
        final external = screwThreads[0];
        final component = components.get(id);
        if (component == null) continue;
        final pose = poses.get(id);
        if (pose == null) throw "Missing pose for fastening " + id;
        final head = AssemblyFrames.compose(pose, component.connector("head").frame);
        final origin = Vector(head.x, head.y, head.z);
        final axis = external.frame.normal;
        final clearances:Array<Bore> = [];
        for (index in 0...clampPart.shape.subshapeCount(CadKit.ShapeKind.Face)) {
          final bore = boreOnAxis(clampPart.shape, index, origin, axis);
          if (bore != null && bore.minimum <= TOLERANCE && bore.maximum > TOLERANCE && inward(clampPart.shape,
            index)) {
            clearances.push(bore);
          }
        }
        if (clearances.length != 1) {
          diagnostics.error("fastening.clearance",
            id,
            '$id seat on $clamp has ${clearances.length} clearance faces on its axis');
          continue;
        }
        final clearance = clearances[0];
        if (2 * clearance.radius + TOLERANCE < screw.threadSpec().majorDiameter) {
          diagnostics.error("fastening.clearance-small",
            id,
            '$id clearance $clamp/${clearance.name} is ${2 * clearance.radius} mm, below ${screw.threadSpec().majorDiameter} mm');
          continue;
        }
        final candidates:Array<ThreadCandidate> = [];
        for (member in memberIds) {
          if (member == id || member == clamp || (components.get(member) is ScrewFastener)) continue;
          final memberThreads = threads.get(member);
          if (memberThreads == null) continue;
          for (thread in memberThreads) {
            if (!thread.attribute.spec.internal || !coaxial(thread.frame.origin,
              thread.frame.normal, origin, axis)) {
              continue;
            }
            final first = projection(thread.frame.origin, origin, axis);
            final last = projection(thread.frame.toWorld(Vector(0, 0, thread.length)), origin, axis);
            final low = Math.min(first, last);
            final high = Math.max(first, last);
            if (low < clearance.maximum - TOLERANCE) continue;
            final memberPart = parts.get(member);
            if (memberPart == null) continue;
            final bore = boreOnAxis(memberPart.shape, thread.faceIndex, origin, axis, true);
            if (bore != null) {
              candidates.push({member: member,
                thread: thread, minimum: low, maximum: high, bore: bore});
            }
          }
        }
        candidates.sort((a, b) -> if (a.bore.minimum
          < b.bore.minimum)
          -1 else if (a.bore.minimum > b.bore.minimum) 1 else if (a.member != b.member) std.Comparison.compare(a.member,
          b.member) else std.Comparison.compare(a.thread.attribute.faceName,
          b.thread.attribute.faceName));
        if (candidates.length == 0) {
          diagnostics.error("fastening.no-thread",
            id,
            '$id through $clamp/${clearance.name} has no named internal thread on its axis');
          continue;
        }
        final target = candidates[0];
        if (candidates.length > 1 && Math.abs(candidates[1].bore.minimum - target.bore.minimum) < TOLERANCE) {
          diagnostics.error("fastening.ambiguous-thread",
            id,
            '$id has ambiguous threads ${target.member}/${target.thread.attribute.faceName} and ${candidates[1].member}/${candidates[1].thread.attribute.faceName}');
          continue;
        }
        final subject = '$id -> ${target.member}/${target.thread.attribute.faceName}';
        if (!external.attribute.spec.matches(target.thread.attribute.spec)) {
          diagnostics.error("fastening.thread-mismatch",
            id,
            '$subject: ${external.attribute.spec.designation} does not match ${target.thread.attribute.spec.designation} (diameter, pitch, starts, hand or profile)');
          continue;
        }
        final start = projection(external.frame.origin, origin, axis);
        final end = start + external.length;
        final actualScrew = parts.get(id);
        if (actualScrew == null) continue;
        final tip = axialEnd(actualScrew, origin, external.frame.xDirection, axis);
        var intervening = false;
        for (member in memberIds) {
          if (member == id || member == clamp || member == target.member
            || (components.get(member) is ScrewFastener)) {
            continue;
          }
          final other = parts.get(member);
          if (other == null) continue;
          for (index in 0...other.shape.subshapeCount(CadKit.ShapeKind.Face)) {
            final bore = boreOnAxis(other.shape, index, origin, axis, false, true);
            if (bore != null && bore.minimum >= clearance.maximum - TOLERANCE
              && bore.minimum < target.bore.minimum - TOLERANCE && inward(other.shape,
              index)) {
              diagnostics.error("fastening.no-thread",
                id,
                '$id meets ${member}/${bore.name} before $subject; the next part has no matching named coaxial thread');
              intervening = true;
              break;
            }
          }
          if (occupied(other,
            origin,
            axis,
            clearance.maximum,
            Math.min(tip, target.bore.minimum),
            Math.min(clearance.radius, target.bore.radius))) {
            diagnostics.error("fastening.blocked-path",
              id,
              '$id path from $clamp/${clearance.name} to $subject crosses solid member $member');
            intervening = true;
          }
        }
        if (intervening) continue;
        final engagement = Math.max(0, Math.min(end, target.maximum) - Math.max(start, target.minimum));
        final policy = policies?.get(id);
        final targetComponent = components.get(target.member);
        if (targetComponent == null) continue;
        final diameters = (policy != null
          && policy.minimumDiameters != null) ? policy.minimumDiameters : defaultMinimum(targetComponent,
          diagnostics,
          id);
        if (diameters == null) continue;
        final minimum:Float = screw.threadSpec().majorDiameter * diameters;
        var valid = true;
        if (engagement + TOLERANCE < minimum) {
          diagnostics.error("fastening.under-engagement",
            id,
            '$subject: engagement $engagement mm is below $minimum mm');
          valid = false;
        }
        if (start > target.bore.minimum + TOLERANCE) {
          diagnostics.error("fastening.plain-shank", id, '$subject: plain shank enters the threaded bore');
          valid = false;
        }
        final targetPart = parts.get(target.member);
        if (targetPart != null && bottoms(targetPart, target.bore, origin, axis, tip)) {
          diagnostics.error("fastening.blind-bottom",
            id,
            '$subject: screw tip at $tip mm exceeds blind bore end ${target.bore.maximum} mm');
          valid = false;
        }
        var tightening:Null<TighteningTableRow> = null;
        try tightening = screw.tightening() catch (error:Exception) {
          diagnostics.error("fastening.tightening-data", id, '$subject: $error');
          valid = false;
        }
        var torqueTarget:Null<Fastening.TighteningTorqueTarget> = null;
        try torqueTarget = Fastening.copyTorqueTarget(policy?.torqueTarget)
        catch (error:Exception) {
          diagnostics.error("fastening.torque-target", id, '$subject: $error');
          valid = false;
        }
        if (valid && tightening != null) {
          fastenings.push(Fastening({
            screw: {member: id, faceName: external.attribute.faceName},
            clamped: {member: clamp, faceName: clearance.name},
            threaded: {member: target.member, faceName: target.thread.attribute.faceName}
          },
            {
              frame: Plane(origin.add(axis.scale(target.bore.minimum)), external.frame.xDirection, axis),
              tip: origin.add(axis.scale(tip)),
              length: engagement,
              minimumLength: minimum,
              thread: external.attribute.spec
            },
            {tightening: tightening, angleWindow: policy?.angleWindow, torqueTarget: torqueTarget}));
        }
      }
      if (policies != null) {
        for (id in policies.keys()) {
          if (!visited.exists(id)) {
            diagnostics.error("fastening.missing-seat",
              id,
              'Declared fastening $id has no fixed head seat');
          }
        }
      }
      for (part in parts) part.close();
      fastenings = [for (fastening in fastenings) if (!ambiguousSeats.exists(fastening.screw.member)) fastening];
      fastenings.sort((a, b) -> std.Comparison.compare(a.name(), b.name()));
      return FasteningsResult(fastenings, diagnostics);
    } catch (error:Exception) {
      for (part in parts) part.close();
      throw error;
    }
  }

  static function defaultMinimum(component:MachineComponent, diagnostics:Diagnostics, id:String):Null<Float> {
    final material = component.materialSpec();
    if (material.contains("aluminium")) return 1.5;
    if (material.contains("steel")) return 1;
    diagnostics.error("fastening.engagement-material",
      id,
      '$id needs an explicit engagement minimum for threaded material $material');
    return null;
  }
  static function projection(point:Vector, origin:Vector, axis:Vector):Float return point.subtract(origin).dot(axis);
  static function coaxial(point:Vector, direction:Vector, origin:Vector, axis:Vector):Bool {
    final delta = point.subtract(origin);
    return Math.abs(direction.dot(axis)) > 1 - 1e-6
      && delta.subtract(axis.scale(delta.dot(axis))).length() <= TOLERANCE;
  }
  static function boreOnAxis(shape:Shape,
      index:Int,
      origin:Vector,
      axis:Vector,
      namedThread:Bool = false,
      containsAxis:Bool = false):Null<Bore> {
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    try {
      final kind = face.surfaceKind();
      if (kind != CadKit.SurfaceKind.Cylinder && !(namedThread && kind == CadKit.SurfaceKind.Cone)) {
        face.close();
        return null;
      }
      final geometry = face.faceAxis();
      final point = Vector.fromNative(geometry.get_origin());
      final direction = Vector.fromNative(geometry.get_direction());
      var radius = geometry.get_radius();
      if (containsAxis) {
        final delta = point.subtract(origin);
        if (Math.abs(direction.dot(axis)) < 1 - 1e-6
          || delta.subtract(axis.scale(delta.dot(axis))).length() > radius + TOLERANCE) {
          face.close();
          return null;
        }
      } else if (!coaxial(point, direction, origin, axis)) {
        face.close();
        return null;
      }
      if (kind == CadKit.SurfaceKind.Cone) {
        radius = Math.POSITIVE_INFINITY;
        for (edgeIndex in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
          final edge = face.subshape(CadKit.ShapeKind.Edge, edgeIndex);
          defer edge.close();
          if (edge.curveKind() == CadKit.CurveKind.Circle) radius = Math.min(radius, edge.edgeAxis().get_radius());
        }
        if (radius == Math.POSITIVE_INFINITY || radius
          <= 0) {
          throw 'Named conical thread ${shape.elementName(CadKit.ShapeKind.Face, index)} has no circular bore boundary';
        }
      }
      final extent = Threads.extent(face);
      final first = projection(point.add(direction.scale(extent.minimum)), origin, axis);
      final last = projection(point.add(direction.scale(extent.maximum)), origin, axis);
      face.close();
      return {
        index: index,
        name: shape.elementName(CadKit.ShapeKind.Face, index),
        radius: radius,
        minimum: Math.min(first, last),
        maximum: Math.max(first, last)
      };
    } catch (error:Exception) {
      face.close();
      throw error;
    }
  }
  /** Normals only distinguish a bore from an outside cylinder; they never select a thread. */
  static function inward(shape:Shape, index:Int):Bool {
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    final axis = face.faceAxis();
    final mesh = face.tessellate();
    final point = Vector(mesh.vertices.getDouble(0), mesh.vertices.getDouble(8), mesh.vertices.getDouble(16));
    final normal = Vector(mesh.normals.getDouble(0), mesh.normals.getDouble(8), mesh.normals.getDouble(16));
    final delta = point.subtract(Vector.fromNative(axis.get_origin()));
    final direction = Vector.fromNative(axis.get_direction());
    final result = normal.dot(delta.subtract(direction.scale(delta.dot(direction)))) < 0;
    return result;
  }
  /** Tip depth comes from the current solid in the screw-axis frame, not a nominal length cache. */
  static function axialEnd(part:Part, origin:Vector, x:Vector, axis:Vector):Float {
    final local = Location(Plane(origin, x, axis)).inverse().apply(part.shape);
    defer local.close();
    final end = local.bounds().get_max().get_z();
    return end;
  }
  static function bottoms(part:Part, bore:Bore, origin:Vector, axis:Vector, tip:Float):Bool {
    return occupied(part, origin, axis, bore.maximum, tip, bore.radius);
  }
  /** Query only the solid: manufacturing attributes do not participate in a volume probe. */
  static function occupied(part:Part, origin:Vector, axis:Vector, start:Float, end:Float, radius:Float):Bool {
    if (end <= start + TOLERANCE) return false;
    final placed = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(origin, axis,
      radius - Math.min(TOLERANCE, radius * 1e-4), start + TOLERANCE, end));
    final solid = part.shape.cloneShape();
    solid.setThreadedFaces([]);
    defer {
      solid.close();
      placed.close();
    }
    final overlap = solid.common(placed.shape);
    final result = overlap.volume() > 1e-8;
    overlap.close();
    return result;
  }
  static function posed(local:Part, pose:AssemblyFrame):Part {
    defer local.close();
    final x = AssemblyFrames.transformVector(pose, 1, 0, 0);
    final z = AssemblyFrames.transformVector(pose, 0, 0, 1);
    final result = local.placed(Location(Plane(Vector(pose.x, pose.y, pose.z),
      Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z))));
    return result;
  }
}
