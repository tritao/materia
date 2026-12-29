import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;

/** A world frame as a plain record, millimetres and a unit quaternion. */
typedef MillFrameRecord = {
  x:Float,
  y:Float,
  z:Float,
  qx:Float,
  qy:Float,
  qz:Float,
  qw:Float
}

/** One member's placed CAD volume, component mass, centre of mass and bounding box. */
typedef MillReferencePart = {
  id:String,
  volumeMm3:Float,
  massKg:Float,
  centreOfMassMm:{x:Float, y:Float, z:Float},
  boundsMm:{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  }
}

/** Every member and the key datums at one X/Y/Z pose. */
typedef MillReferencePose = {
  jointsMm:{x:Float, y:Float, z:Float},
  parts:Array<MillReferencePart>,
  keyDatums:{toolTipMm:MillFrameRecord, tableTopMm:MillFrameRecord, workpieceReferenceMm:MillFrameRecord}
}

typedef MillPhysicalReference = {
  schemaVersion:Int,
  units:String,
  poses:Array<MillReferencePose>
}

/** Independent physical records in the concept report for checking the FEM export. */
class MillFemReference {
  public static function capture(assembly:MachineAssembly,
      frame:BenchMillFrame,
      ?extraPose:{x:Float, y:Float, z:Float}):MillPhysicalReference {
    final xy = frame.xyAxis;
    final z = frame.zAxis;
    if (xy == null || z == null) throw "FEM reference capture requires XY and Z axis layouts";
    final poses = [{x: 0.0, y: 0.0, z: 0.0}, {x: 0.0, y: 0.0, z: z.lower / 2}];
    for (x in [-xy.xHalfTravel, xy.xHalfTravel]) {
      for (y in [-xy.yHalfTravel, xy.yHalfTravel]) {
        for (height in [
          z.lower,
          0.0
        ]) {
          poses.push({
            x: x,
            y: y,
            z: height
          });
        }
      }
    }
    if (extraPose != null) {
      final requested:{x:Float, y:Float, z:Float} = extraPose;
      var duplicate = false;
      for (pose in poses) {
        if (Math.abs(pose.x - requested.x) < 1e-6
          && Math.abs(pose.y - requested.y) < 1e-6 && Math.abs(pose.z - requested.z) < 1e-6) {
          duplicate = true;
        }
      }
      if (!duplicate) poses.push(requested);
    }
    final members = assembly.components();
    members.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final records:Array<MillReferencePose> = [];
    // Physical preview records must build without importing the optional FEM exporter.
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("mill-physical-reference");
    PosedParts.scope(cache -> {
      for (pose in poses) {
        final state = AssemblyState(definition), parts:Array<MillReferencePart> = [];
        state.setJoint("xyStage/x", pose.x);
        state.setJoint("xyStage/y", pose.y);
        state.setJoint("zAxis/z", pose.z);
        state.forwardKinematics();
        for (member in members) {
          final world = state.worldPose(member.id),
            physical = member.component.massProperties(),
            c = physical.centreOfMass;
          final shape = cache.posed(member.component, world);
          defer shape.close();
          final b = PosedParts.boxOf(shape);
          parts.push({
            id: member.id,
            volumeMm3: shape.volume(),
            massKg: physical.mass,
            centreOfMassMm: F.transformPoint(world, c.x, c.y, c.z),
            boundsMm: {minX: b.minX, minY: b.minY, minZ: b.minZ, maxX: b.maxX, maxY: b.maxY, maxZ: b.maxZ}
          });
        }
        final table = state.worldConnector("xyStage/table", "top");
        final offset = F.transformVector(state.worldPose("xyStage/table"), 0, 0, 50);
        records.push({
          jointsMm: pose,
          parts: parts,
          keyDatums: {
            toolTipMm: F.record(state.worldConnector("spindle/tool", "tip")),
            tableTopMm: F.record(table),
            workpieceReferenceMm: F.record(F.translation(table.x + offset.x, table.y + offset.y, table.z + offset.z))
          }
        });
      }
    });
    return {schemaVersion: 1, units: "mm kg", poses: records};
  }
}
