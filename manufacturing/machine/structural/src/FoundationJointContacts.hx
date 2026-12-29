package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.casting.FoundationJoint;
import materia.casting.FoundationJointAnalysis as J;
import materia.casting.FoundationJointSources;
import materia.machine.assembly.PosedParts;

/** Finite tip-bearing coverage from actual source components. */
class FoundationJointContacts {
  public static function contacts(source:FoundationJointSources,
      joint:FoundationJoint,
      local:(String) -> Part,
      pose:(String) -> AssemblyFrame):Array<{
        id:String,
        report:PlanarContactCad.PlanarCoverage
      }> {
    final result:Array<{id:String, report:PlanarContactCad.PlanarCoverage}> = [];
    final locals:Map<String, Part> = [];
    function at(id:String):Part {
      var part = locals.get(id);
      if (part == null) {
        part = local(id);
        locals.set(id, part);
      }
      return PosedParts.moved(part, pose(id));
    }
    {
      defer {
        for (part in locals) part.close();
      }
      for (jack in joint.jacks) {
        final fastener = J.screw(source, jack.screw), frame = J.plane(source, jack.bearing);
        final tip = F.compose(fastener.bearingFrame, F.translation(0, 0, fastener.shankLength));
        final parts:Array<Part> = [];
        defer {
          for (part in parts) part.close();
        }
        final support = at(jack.bearing.member);
        parts.push(support);
        final screw = at(jack.screw);
        parts.push(screw);
        result.push({id: jack.id, report: PlanarContactCad.coverage(support, frame, screw, tip)});
      }
    }
    return result;
  }
}
