package materia.machine.structural;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.design.DesignChecks;
import materia.machine.design.DesignGeometry;
import materia.machine.design.DesignInterfaces;
import materia.machine.design.DesignInterfaces.HoleInterface;
import materia.machine.design.DesignRequirement;
import materia.machine.design.DesignRequirement.DesignEnvelope;
import materia.machine.design.DesignRequirement.DesignReference;
import materia.machine.design.DesignRequirements;
import materia.machine.design.InterfaceSourceSupport;
import materia.machine.standard.ScrewFastener;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

private typedef DesignCheckContext = {
  var out:Diagnostics;
  var members:Map<String, MachineComponent>;
  var state:AssemblyState;
  var cache:PosedParts;
}

/** No machine names, dimensions or member IDs: evaluates component facets and
 * portable assembly requirements. Assembly phases explicitly name installed
 * parts; service requirements see the entire containing machine by default.
 */
class AssemblyDesignChecks {
  public static function check(assembly:MachineAssembly):Diagnostics {
    final out = Diagnostics();
    final cache = PosedParts();
    {
      defer cache.close();
      run(assembly, out, cache);
    }
    return out;
  }
  static function run(a:MachineAssembly, out:Diagnostics, cache:PosedParts):Void {
    final members:Map<String, MachineComponent> = [];
    for (m in a.components()) {
      members.set(m.id, m.component);
      final interfaces = DesignInterfaces.of(m.component);
      if (interfaces == null) continue;
      interfaces.check(m.component);
      final host = cache.local(m.component);
      for (e in interfaces.material) material(out, m.id + "/" + e.id, e, host);
      for (h in interfaces.holes) hole(out, m.id, h, host);
    }
    final model = AssemblyModel("mm");
    a.addTo(model, "");
    final definition = model.definition("assembly-design");
    final initial = AssemblyState(definition);
    initial.forwardKinematics();
    final requirements = a.designRequirements();
    for (member in a.components()) {
      final interfaces = DesignInterfaces.of(member.component);
      if (interfaces == null) continue;
      for (source in interfaces.precisionRequirements()) {
        for (definitionId in source.relationshipIds) {
          var found = false;
          for (requirement in requirements) {
            if (requirement is InterfaceAlignment(_, relationship)) {
              if (relationship.id == definitionId) {
                for (reference in relationship.members) {
                  if (reference is ComponentInterface(part, face)) {
                    if (part == member.id && face == source.id) found = true;
                  }
                }
              }
            }
          }
          if (!found) {
            out.error("design.interface.relationship-reference",
              member.id + "/" + source.id,
              "Source interface references an unknown or unrelated relationship: " + definitionId);
          }
        }
      }
    }
    for (r in requirements) {
      final id = DesignRequirements.id(r);
      try switch (r) {
        case InterfaceAlignment(_, relationship):
          interfaceAlignment(out, id, relationship, members, definition);
        case FoundationConnection(_, joint):
          FoundationJointDesignChecks.check(out, id, joint, members, initial);
        case ServiceRemoval(_, _, _, _, _), GuardedChannel(_, _, _, _):
        // Swept by AssemblyIntegrity, which has the sweep machinery.
        case Coaxial(_, first, second, tolerance):
          if (!Math.isFinite(tolerance) || tolerance <= 0) throw "Invalid nominal coaxial tolerance";
          nominalCoaxial(out, id, axisPose(first, members, initial), axisPose(second, members, initial), tolerance);
        case FastenerJoint(_, screw, target, through):
          fastener({out: out, members: members, state: initial, cache: cache}, id, screw, target, through);
        case AccessPath(_, anchor, envelopes, pose, selection):
          final state = AssemblyState(definition);
          for (j in pose) state.setJoint(j.joint, j.value);
          state.forwardKinematics();
          if (envelopes.length == 0) throw "Access requirement has no envelopes";
          final origin = featurePose(anchor, members, state);
          final ids = switch (selection) {
            case WholeAssembly:
              [for (m in a.components()) m.id];
            case InstalledMembers(parts):
              if (parts.length == 0) throw "Assembly phase has no installed members";
              parts;
          };
          final obstacles:Array<{id:String, part:Part}> = [];
          defer {
            for (p in obstacles) p.part.close();
          }
          for (partId in ids) {
            final component = members.get(partId);
            if (component == null) throw 'Unknown installed member "$partId"';
            try obstacles.push({id: partId,
              part: cache.posed(component, state.worldPose(partId))}) catch (_:materia.machine.component.NoGeometry) {
              // Logical endpoints have no physical obstacle.
            }
          }
          if (obstacles.length == 0) throw "Access requirement has no physical obstacles to assess";
          for (e in envelopes) {
            final shape = DesignGeometry.envelope({id: e.id, frame: F.compose(origin, e.frame), volume: e.volume});
            defer shape.close();
            DesignChecks.access(out, id + "/" + e.id, shape, obstacles);
          }
      } catch (error:Exception) out.error("design.invalid-requirement", id, '$error');
    }
  }

  static function interfaceAlignment(out:Diagnostics,
      id:String,
      authored:materia.casting.InterfaceRelationship,
      members:Map<String, MachineComponent>,
      definition:materia.assembly.AssemblyDefinition):Void {
    final relationship = materia.casting.InterfaceRelationship.InterfaceRelationships.copy([authored])[0];
    for (member in relationship.members) {
      switch member {
        case ComponentInterface(partId, interfaceId):
          InterfaceSourceSupport.precision(members, partId, interfaceId, relationship.id);
        case MachineAxis(axisId):
          InterfaceSourceSupport.axis(definition, axisId);
      }
    }
    final margin = materia.casting.InterfaceRelationship.InterfaceRelationships.uncertaintyMargin(relationship);
    if (margin == null || margin < 0 || !materia.casting.CastingInput.CastingInputs
      .textIsKnown(relationship.metrology.instrumentReference)) {
      out.warning("design.interface.metrology",
        id,
        "Relationship metrology is absent or its uncertainty exceeds the design tolerance.");
    }
    out.warning("design.interface.qualification",
      id,
      "Relationship references resolve; geometry, replication jig and measured alignment remain unqualified.");
  }
  static function nominalCoaxial(out:Diagnostics, id:String, a:AssemblyFrame, b:AssemblyFrame, tolerance:Float):Void {
    final u = F.transformVector(a, 0, 0, 1);
    final v = F.transformVector(b, 0, 0, 1);
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;
    final x = dy * u.z - dz * u.y;
    final y = dz * u.x - dx * u.z;
    final z = dx * u.y - dy * u.x;
    final offset = Math.sqrt(x * x + y * y + z * z);
    final ax = u.y * v.z - u.z * v.y;
    final ay = u.z * v.x - u.x * v.z;
    final az = u.x * v.y - u.y * v.x;
    final angular = Math.sqrt(ax * ax + ay * ay + az * az);
    // Numerical coincidence of nominal axes, not a physical metrology claim.
    if (offset > tolerance || angular > 1e-9) {
      out.error("design.fastener-axis",
        id,
        "Nominal axes differ: offset=" + offset + " mm; sin(angle)=" + angular);
    }
  }

  static function axisPose(ref:DesignReference,
      members:Map<String, MachineComponent>, state:AssemblyState):AssemblyFrame {
    final member = members.get(ref.member);
    if (member == null) throw "Unknown coaxial member: " + ref.member;
    final interfaces = DesignInterfaces.of(member);
    if (interfaces != null) {
      for (hole in interfaces.holes) {
        if (hole.id == ref.feature) {
          return F.compose(state.worldPose(ref.member),
            hole.frame);
        }
      }
    }
    for (connector in member.connectors()) {
      if (connector.name == ref.feature) {
        // Component connector +Y is the axis; design-hole +Z enters steel.
        final axis = F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0]);
        return F.compose(state.worldPose(ref.member), F.compose(connector.frame, axis));
      }
    }
    throw "Coaxial reference needs a source hole or connector: " + ref.member + "/" + ref.feature;
  }

  static function facet(ref:DesignReference, members:Map<String, MachineComponent>):DesignInterfaces {
    final member = members.get(ref.member);
    if (member == null) throw 'Unknown design member "${ref.member}"';
    final result = DesignInterfaces.of(member);
    if (result == null) throw 'No design interfaces on "${ref.member}"';
    return result;
  }
  static function featurePose(ref:DesignReference,
      members:Map<String, MachineComponent>,
      state:AssemblyState):AssemblyFrame return F.compose(state.worldPose(ref.member),
    facet(ref, members).frame(ref.feature));
  static function material(out:Diagnostics, id:String, e:DesignEnvelope, host:Part):Void {
    final shape = DesignGeometry.envelope(e);
    defer shape.close();
    DesignChecks.material(out, id, shape, host);
  }
  static function clear(out:Diagnostics, id:String, e:DesignEnvelope, host:Part):Void {
    final shape = DesignGeometry.envelope(e);
    defer shape.close();
    DesignChecks.access(out, id, shape, [{id: "host", part: host}]);
  }
  static function hole(out:Diagnostics, member:String, h:HoleInterface, host:Part):Void {
    final id = member + "/" + h.id;
    clear(out, id + " drilling", {id: id, frame: h.frame, volume: CylinderVolume(h.radius, 0, h.depth)}, host);
    var start = 0.0;
    if (h.counterbore != null) {
      final c = h.counterbore;
      clear(out, id + " counterbore", {id: id, frame: h.frame, volume: CylinderVolume(c.radius, 0, c.depth)}, host);
      material(out,
        id + " counterbore minimum wall " + h.minWall,
        {id: id, frame: h.frame, volume: RingVolume(c.radius + h.minWall, c.radius, 0, c.depth)},
        host);
      start = c.depth;
    }
    material(out,
      id + " minimum wall " + h.minWall,
      {
        id: id,
        frame: h.frame,
        volume: RingVolume(h.radius + h.minWall, h.radius, start, h.relief?.start ?? h.depth)
      },
      host);
    if (h.relief != null) {
      final r = h.relief;
      final radius = r.diameter / 2;
      clear(out,
        id + " thread relief",
        {id: id, frame: h.frame, volume: CylinderVolume(radius, r.start, h.depth)},
        host);
      material(out,
        id + " relief minimum wall " + h.minWall,
        {id: id, frame: h.frame, volume: RingVolume(radius + h.minWall, radius, r.start, h.depth)},
        host);
    }
    if (h.thread != null) {
      final t = h.thread;
      if (Math.abs(t.tapDrill / 2 - h.radius) > 1e-6) {
        out.error("design.tap-size",
          id,
          "Tap drill does not match thread designation");
      }
      if (h.through != true) {
        DesignChecks.minimum(out, id + " tap runout", t.cylindricalDepth - t.usableDepth, 0.5);
        DesignChecks.minimum(out, id + " drill back wall", t.stock - h.depth, t.minBack);
        material(out,
          id + " actual back wall " + t.minBack,
          {
            id: id,
            frame: h.frame,
            volume: CylinderVolume(h.relief == null ? h.radius : h.relief.diameter / 2, h.depth, h.depth + t.minBack)
          },
          host);
      }
    }
    if (h.approach != null) {
      clear(out,
        id + " drill/tap approach",
        {id: id, frame: h.frame, volume: CylinderVolume(h.approach.radius, -h.approach.length, 0)},
        host);
    }
  }
  static function fastener(context:DesignCheckContext,
      id:String,
      screwId:String,
      target:DesignReference,
      through:Array<DesignReference>):Void {
    final out = context.out;
    final members = context.members;
    final state = context.state;
    final cache = context.cache;
    final component = members.get(screwId);
    final screw = component as? ScrewFastener ?? throw 'Unsupported screw "$screwId"';
    final h = facet(target, members).hole(target.feature);
    final t = h.thread;
    if (t == null) throw "Fastener target is not a tapped hole";
    if (!screw.threadSpec().matches(t.spec) || screw.threadSpec().internal) {
      out.error("design.fastener-size",
        id,
        "Screw and tapped hole thread specifications do not match");
    }
    final head = F.compose(state.worldPose(screwId), screw.bearingFrame());
    final tap = featurePose(target, members, state);
    DesignChecks.coaxial(out, id, head, tap);
    final shaft = F.transformVector(head, 0, 0, 1);
    final into = F.transformVector(tap, 0, 0, 1);
    if (shaft.x * into.x + shaft.y * into.y + shaft.z * into.z < 0.999999) {
      out.error("design.fastener-direction",
        id,
        "Screw points away from tapped hole");
    }
    final grip = (tap.x - head.x) * shaft.x + (tap.y - head.y) * shaft.y + (tap.z - head.z) * shaft.z;
    if (grip <= 0) throw "Fastener has no positive grip stack";
    final threadStart = h.counterbore?.depth ?? 0.0;
    final threadedGrip = grip + threadStart;
    final usable = t.usableDepth - threadStart;
    if (h.through == true) {
      DesignChecks.minimum(out,
        id + " thread engagement",
        Math.min(screw.shankLength() - threadedGrip, usable),
        t.minEngagement);
    }
    else {
      DesignChecks.blindFastener(out, id, {
        length: screw.shankLength(),
        grip: threadedGrip,
        threadDepth: usable,
        cylindricalDrillDepth: t.cylindricalDepth - threadStart,
        drillTip: t.point,
        thickness: t.stock - threadStart,
        minEngagement: t.minEngagement,
        minTipGap: t.minTipGap,
        minBack: t.minBack,
        reliefStart: h.relief == null ? null : h.relief.start - threadStart
      });
    }
    if (screw.shankLength() - screw.threadedLength() > threadedGrip + 1e-6) {
      out.error("design.unthreaded-shank",
        id,
        "Unthreaded shank enters tapped hole");
    }
    final intervals:Array<{start:Float, end:Float}> = [];
    for (ref in through) {
      final clearance = facet(ref, members).hole(ref.feature);
      final face = featurePose(ref, members, state);
      DesignChecks.coaxial(out, id + "/" + ref.member, head, face);
      final axis = F.transformVector(face, 0, 0, 1);
      final sign = axis.x * shaft.x + axis.y * shaft.y + axis.z * shaft.z;
      final faceDistance = (face.x - head.x) * shaft.x + (face.y - head.y) * shaft.y + (face.z - head.z) * shaft.z;
      final end = faceDistance + sign * clearance.depth;
      intervals.push({
        start: Math.min(faceDistance, end) + (clearance.counterbore?.depth ?? 0),
        end: Math.max(faceDistance, end)
      });
      DesignChecks.minimum(out,
        id + " diametral clearance",
        2 * clearance.radius - screw.threadSpec().majorDiameter,
        clearance.minClearance);
      if (clearance.counterbore != null) {
        final c = clearance.counterbore;
        DesignChecks.minimum(out, id + " head clearance", 2 * c.radius - 2 * screw.headClearanceRadius(), 0.5);
        final headLocal = F.compose(F.inverse(face), head);
        if (Math.abs(headLocal.z - c.depth) > 1e-6) {
          out.error("design.head-seat",
            id,
            "Screw bearing face is not at counterbore seat");
        }
        final e:DesignEnvelope = {
          id: id,
          frame: clearance.frame,
          volume: RingVolume(screw.headBearingRadius(), clearance.radius, c.depth, c.depth + c.bearingDepth)
        };
        final refMember = members.get(ref.member);
        if (refMember == null) throw 'Unknown assembly member "${ref.member}"';
        material(out, id + " head bearing", e, cache.local(refMember));
      }
    }
    intervals.sort((a, b) -> std.Comparison.compare(a.start, b.start));
    var covered = 0.0;
    for (interval in intervals) {
      if (Math.abs(interval.start - covered) > 0.01 || interval.end > grip + 0.01) {
        out.error("design.grip-stack",
          id,
          "Declared clamped parts have a gap, overlap or extend past the tapped face");
      }
      covered = interval.end;
    }
    if (Math.abs(covered - grip) > 0.01) {
      out.error("design.grip-stack",
        id,
        "Clamped interfaces do not cover the grip stack");
    }
  }
}
