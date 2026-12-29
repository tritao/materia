package materia.machine.tooling;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.tooling.SweptRemoval.RemovalMember;
import materia.machine.tooling.SweptRemoval.RemovalReport;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingProfileGeometry;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord;
import materia.tooling.panel.PanelContours;

class PanelKit {
  public static function presentation(plan:PanelAssemblyRecord,
      definition:materia.assembly.AssemblyDefinition):materia.presentation.AssemblyPresentation {
    PanelAssemblyPlan.validate(plan);
    var low = Vector(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
    var high = Vector(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
    for (m in plan.members) {
      final b = CastingProfileGeometry.bounds(PanelContours.outside(m.panel));
      for (x in [b.x,
        b.x + b.width]) {
        for (y in [b.y, b.y + b.height]) {
          for (z in [0.0, m.panel.stock.measuredThickness]) {
            final p = F.transformPoint(m.pose, x, y, z);
            low = Vector(Math.min(low.x, p.x), Math.min(low.y, p.y), Math.min(low.z, p.z));
            high = Vector(Math.max(high.x, p.x), Math.max(high.y, p.y), Math.max(high.z, p.z));
          }
        }
      }
    }
    final separation = high.subtract(low).length() + 1;
    final offsets = Map<String, AssemblyVector>();
    for (i in 0...plan.members.length) {
      final m = plan.members[i];
      final d = (i + 1) * separation;
      offsets.set(m.panel.id, AssemblyVector(m.withdrawal.x * d, m.withdrawal.y * d, m.withdrawal.z * d));
    }
    return ToolingExplode.presentation(definition, "panel-tooling", offsets);
  }

  public static function assembly(plan:PanelAssemblyRecord,
      material:String = "birch plywood",
      ?finishedComponents:Map<String, materia.machine.component.MachineComponent>):MachineAssembly {
    PanelAssemblyPlan.validate(plan);
    final assembly = MachineAssembly();
    assembly.group("Panels");
    if (finishedComponents != null) {
      for (id in finishedComponents.keys()) {
        if (plan.members.count(member -> member.panel.id
          == id) != 1) {
          throw "Unknown finished panel component: " + id;
        }
      }
    }
    for (m in plan.members) {
      var component:materia.machine.component.MachineComponent;
      if (finishedComponents == null) {
        component = ToolingPanel.fromPlan(m.panel, material);
      }
      else {
        final found = finishedComponents.get(m.panel.id);
        if (found == null) throw "Missing finished panel component: " + m.panel.id;
        component = found;
      }
      assembly.addComponent(m.panel.id, component, m.pose);
    }
    // The portable assembly is a placement tree; all physical contact joints
    // remain in the validated neutral panel plan and shop records.
    final parented = Map<String, Bool>();
    final joints = plan.joints.copy();
    joints.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (j in joints) {
      if (parented.exists(j.movingId)) continue;
      parented.set(j.movingId, true);
      assembly.addMemberConnector(j.fixedId, materia.tooling.ToolingIds.derive("", j.id, "-fixed"), j.fixedFrame);
      assembly.addMemberConnector(j.movingId, materia.tooling.ToolingIds.derive("", j.id, "-moving"), j.movingFrame);
      assembly.addMate(j.id,
        "fixed",
        j.fixedId,
        materia.tooling.ToolingIds.derive("", j.id, "-fixed"),
        j.movingId,
        materia.tooling.ToolingIds.derive("", j.id, "-moving"));
    }
    return assembly;
  }

  static function placedPanel(panel:materia.tooling.panel.PanelPlan,
      pose:materia.assembly.AssemblyRecord.AssemblyFrame):Part {
    final cache = PosedParts();
    defer cache.close();
    return cache.posed(ToolingPanel.fromPlan(panel), pose);
  }

  public static function check(plan:PanelAssemblyRecord):RemovalReport {
    PanelAssemblyPlan.validate(plan);
    final parts:Array<Part> = [];
    final members:Array<RemovalMember> = [];
    defer {
      for (p in parts) p.close();
    }
    for (m in plan.members) {
      final world = placedPanel(m.panel, m.pose);
      parts.push(world);
      members.push({
        id: m.panel.id,
        part: world,
        direction: Vector(m.withdrawal.x, m.withdrawal.y, m.withdrawal.z)
      });
    }
    final report = SweptRemoval.analyze(members);
    return report;
  }

  /** Borrowed free-approach tool envelopes; contact/engagement belongs outside them. */
  public static function checkToolAccess(plan:PanelAssemblyRecord,
      accesses:Array<{id:String, clearance:Part}>,
      contactVolumeToleranceMm3:Float = 1e-5):Void {
    PanelAssemblyPlan.validate(plan);
    if (accesses == null || accesses.length > 128 || !Math.isFinite(contactVolumeToleranceMm3)
      || contactVolumeToleranceMm3 < 0) {
      throw "Invalid tool access records";
    }
    for (m in plan.members) {
      final world = placedPanel(m.panel, m.pose);
      defer world.close();
      for (access in accesses) {
        final volume = SweptRemoval.intersectionVolume(world, access.clearance);
        if (volume > contactVolumeToleranceMm3) throw 'Blocked tool access ${access.id}/${m.panel.id}';
      }
    }
  }
}
