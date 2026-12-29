import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cad.modeling.AssemblyState;
import materia.machine.motion.GuideSupport;
import materia.machine.motion.GuideSupport.GuideSupportWrench;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact.SceneArtifactData;

/** Reference guide admission at the drive acceleration limits and travel corners.
 * Cutting load is an assumed envelope of 500 N per world axis, with a static
 * safety factor of two. Equal block stiffness is assumed; this is not a life calculation. */
class BenchMillGuideLoads {
  static inline final CUTTING_FORCE:Float = 500;
  static inline final SAFETY_FACTOR:Float = 2;

  public static function run(mill:BenchMill, scene:SceneArtifactData, prefix:String):Void {
    final assemblyDefinition = scene.assemblyDefinition;
    if (assemblyDefinition == null) throw "Guide study requires an assembly definition";
    final physicalView = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = AssemblySimulationBridge.toRobotModel(assemblyDefinition, physicalView, scene.assemblyState).model;
    // Check the generated assembly-to-SI boundary against the physical shaft+nut+bearing
    // load path, not against the resolver's own value: an extra conversion makes it 1000x stiff.
    final initial = AssemblyState(assemblyDefinition, scene.assemblyState);
    final geometry = AssemblyState(assemblyDefinition, scene.assemblyState);
    for (drive in mill.axisDrives) {
      final spec = drive.spec;
      final axis = spec.id.toUpperCase();
      final screwId = prefix + "screw" + axis;
      final couplings = [for (coupling in model.couplings) if (coupling.id == screwId + "-lead") coupling];
      if (couplings.length != 1 || couplings[0].stiffnessLaw == null)
        throw 'Screw $axis must retain its position-dependent stiffness law in the SI model';
      final law = couplings[0].stiffnessLaw;
      var lowestExpected = Math.POSITIVE_INFINITY;
      for (bound in [spec.lower, spec.upper]) {
        geometry.setJoint(prefix + spec.id, bound);
        geometry.forwardKinematics();
        final inverse = AssemblyFrames.inverse(geometry.worldPose(screwId));
        final fixed = geometry.worldConnector(screwId + "Fixed", "axis");
        final nutPose = geometry.worldConnector(screwId + "Nut", "bore");
        final bearingStation = AssemblyFrames.transformPoint(inverse, fixed.x, fixed.y, fixed.z).z;
        final nutStation = AssemblyFrames.transformPoint(inverse, nutPose.x, nutPose.y, nutPose.z).z;
        final shaft = drive.screw.axialComplianceBetween(bearingStation, nutStation);
        final expectedNPerM = (1.0 / (shaft + 1.0 / 200000.0 + 1.0 / 300000.0)) / scene.metresPerUnit;
        final actualNPerM = law.at(id -> (geometry.joint(id) - initial.joint(id)) * scene.metresPerUnit);
        if (!(Math.abs(actualNPerM / expectedNPerM - 1) <= 1e-9))
          throw 'Screw $axis must retain physical stiffness after assembly length conversion';
        lowestExpected = Math.min(lowestExpected, expectedNPerM);
      }
      if (!(couplings[0].stiffness > 0 && couplings[0].stiffness <= lowestExpected * (1 + 1e-9)))
        throw 'Screw $axis planning stiffness must remain conservative over its travel envelope';
    }
    // Independently validate the encoder datum against the assembled SI model,
    // including guide blocks upstream of the head in the moving subtree.
    final gravity = materia.robot.model.DriveLoads.basicForAxis(model,
      prefix + "z",
      materia.robot.model.SteadyLoads(0, materia.robot.model.DriveLoads.GRAVITY));
    final vertical = [for (coupling in model.couplings) if (coupling.id == prefix + "screwZ-lead") coupling];
    if (gravity == null || vertical.length != 1 || !(vertical[0].stiffness > 0))
      throw "Loaded datum check lost its assembled gravity load or screw stiffness";
    final expectedDatumM = gravity.gravityForce / vertical[0].stiffness;
    if (Math.abs(mill.gravityDatumCorrectionMm() * scene.metresPerUnit - expectedDatumM) > 1e-12)
      throw "Loaded encoder datum must equal the assembled gravity force divided by physical screw stiffness";
    final physicalParts:Map<String, materia.assembly.AssemblyPhysical.AssemblyPhysicalPart> = [];
    for (part in physicalView.parts) physicalParts.set(part.id, part);
    final definitions:Map<String, String> = [];
    for (occurrence in assemblyDefinition.occurrences) definitions.set(occurrence.id, occurrence.definition);
    final lengthScale = scene.metresPerUnit;
    final volumeScale = lengthScale * lengthScale * lengthScale;
    final state = AssemblyState(assemblyDefinition, scene.assemblyState);
    final parents = mill.mateParents();
    final studies = [
      {
        axis: "x",
        root: "blockXFront",
        rail: "railXFront",
        blocks: ["blockXFront", "blockXFrontRear", "blockXBack", "blockXBackRear"]
      },
      {
        axis: "y",
        root: "blockYLeft",
        rail: "railYLeft",
        blocks: ["blockYLeft", "blockYLeftRear", "blockYRight", "blockYRightRear"]
      },
      {
        axis: "z",
        root: "blockZLeft",
        rail: "railZLeft",
        blocks: ["blockZLeft", "blockZLeftTop", "blockZRight", "blockZRightTop"]
      }
    ];
    final accelerations:Array<{x:Float, y:Float, z:Float}> = [];
    for (i in 0...studies.length) {
      final study = studies[i];
      final spec = mill.specs[i];
      final limit = model.coupledLimits(prefix + study.axis).requireAcceleration();
      if (!Math.isFinite(limit) || !(limit > 0)) throw '${study.axis} guide study requires an acceleration limit';
      final original = state.joint(prefix + study.axis);
      state.setJoint(prefix + study.axis, spec.lower);
      state.forwardKinematics();
      final firstPose = state.worldPose(prefix + study.root);
      final first = {x: firstPose.x, y: firstPose.y, z: firstPose.z};
      state.setJoint(prefix + study.axis, spec.lower + 1);
      state.forwardKinematics();
      final second = state.worldPose(prefix + study.root);
      final dx = second.x - first.x;
      final dy = second.y - first.y;
      final dz = second.z - first.z;
      final distance = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (!Math.isFinite(distance)
        || !(distance > 0)) {
        throw '${study.axis} guide study has no measured motion direction';
      }
      accelerations.push({x: dx * limit / distance, y: dy * limit / distance, z: dz * limit / distance});
      state.setJoint(prefix + study.axis, original);
    }
    var stockTop = 0.0;
    for (entry in mill.components()) {
      if (entry.id == "stock") {
        final solid = entry.component.geometry();
        stockTop = solid.shape.bounds().get_max().get_z();
        solid.close();
      }
    }
    if (!(stockTop > 0)) throw "Guide study requires the actual stock top";
    final worst:Map<String, Float> = [];
    var overloadRejected = false;
    for (x in [mill.specs[0].lower,
      mill.specs[0].upper]) {
      for (y in [mill.specs[1].lower, mill.specs[1].upper]) {
        for (z in [
          mill.specs[2].lower,
          mill.specs[2].upper
        ]) {
          state.setJoint(prefix + "x", x);
          state.setJoint(prefix + "y", y);
          state.setJoint(prefix + "z", z);
          state.forwardKinematics();
          for (study in studies) {
            final inverse = AssemblyFrames.inverse(state.worldPose(prefix + study.rail));
            final centres:Array<{x:Float, y:Float, z:Float}> = [];
            for (id in study.blocks) {
              var cx = 0.0;
              var cy = 0.0;
              var cz = 0.0;
              for (i in 1...5) {
                final mount = state.worldConnector(prefix + id, 'mount$i');
                cx += mount.x / 4;
                cy += mount.y / 4;
                cz += mount.z / 4;
              }
              centres.push(AssemblyFrames.transformPoint(inverse, cx, cy, cz));
            }
            var centreX = 0.0;
            var centreY = 0.0;
            var centreZ = 0.0;
            var minX = centres[0].x;
            var maxX = minX;
            var minZ = centres[0].z;
            var maxZ = minZ;
            for (point in centres) {
              centreX += point.x / 4;
              centreY += point.y / 4;
              centreZ += point.z / 4;
              minX = Math.min(minX, point.x);
              maxX = Math.max(maxX, point.x);
              minZ = Math.min(minZ, point.z);
              maxZ = Math.max(maxZ, point.z);
            }
            final screw = state.worldPose(prefix + "screw" + study.axis.toUpperCase());
            final drive = AssemblyFrames.transformPoint(inverse, screw.x, screw.y, screw.z);
            final support = GuideSupport((maxX - minX) * lengthScale,
              (maxZ - minZ) * lengthScale,
              (drive.x - centreX) * lengthScale,
              (drive.y - centreY) * lengthScale);
            final masses:Array<{mass:Float, x:Float, y:Float, z:Float, mask:Int}> = [];
            for (entry in mill.components()) {
              if (descends(entry.id, study.root, parents)) {
                final definition = definitions.get(prefix + entry.id);
                if (definition == null) throw 'Guide study has no occurrence for "${entry.id}"';
                final physical = physicalParts.get(definition);
                if (physical == null) throw 'Guide study has no physical part for "$definition"';
                final local = physical.centerOfMass;
                final world = AssemblyFrames.transformPoint(state.worldPose(prefix + entry.id), local[0], local[1],
                  local[2]);
                final point = AssemblyFrames.transformPoint(inverse, world.x, world.y, world.z);
                var mask = 0;
                for (i in 0...studies.length) {
                  if (descends(entry.id, studies[i].root, parents)) mask |= 1 << i;
                }
                masses.push({
                  mass: physical.volume * physical.density * volumeScale,
                  x: (point.x - centreX) * lengthScale,
                  y: (point.y - centreY) * lengthScale,
                  z: (point.z - centreZ) * lengthScale,
                  mask: mask
                });
              }
            }
            final toolFrame = state.worldConnector(prefix + "tool", "tip");
            final cutting:{x:Float, y:Float, z:Float} = study.axis == "z" ? {
              x: toolFrame.x, y: toolFrame.y, z: toolFrame.z
            }
              : AssemblyFrames.transformPoint(state.worldPose(prefix + "stock"), 0, 0, stockTop);
            final tip = AssemblyFrames.transformPoint(inverse, cutting.x, cutting.y, cutting.z);
            for (accelerationCase in 0...8) {
              for (cuttingCase in 0...8) {
                var wrench:GuideSupportWrench = GuideSupportWrench(fx: 0, fy: 0, fz: 0, mx: 0, my: 0, mz: 0);
                for (mass in masses) {
                  var ax = 0.0;
                  var ay = 0.0;
                  var az = 0.0;
                  for (i in 0...accelerations.length) {
                    if ((mass.mask & (1 << i)) != 0) {
                      final sign = (accelerationCase & (1 << i)) == 0 ? -1.0 : 1.0;
                      ax += sign * accelerations[i].x;
                      ay += sign * accelerations[i].y;
                      az += sign * accelerations[i].z;
                    }
                  }
                  final force = AssemblyFrames.transformVector(inverse,
                    -mass.mass * ax,
                    -mass.mass * ay,
                    mass.mass * (-materia.robot.model.DriveLoads.GRAVITY - az));
                  wrench = add(wrench, force.x, force.y, force.z, mass.x, mass.y, mass.z);
                }
                final force = AssemblyFrames.transformVector(inverse,
                  (cuttingCase & 1) == 0 ? -CUTTING_FORCE : CUTTING_FORCE,
                  (cuttingCase & 2) == 0 ? -CUTTING_FORCE : CUTTING_FORCE,
                  (cuttingCase & 4) == 0 ? -CUTTING_FORCE : CUTTING_FORCE);
                wrench = add(wrench,
                  force.x,
                  force.y,
                  force.z,
                  (tip.x - centreX) * lengthScale,
                  (tip.y - centreY) * lengthScale,
                  (tip.z - centreZ) * lengthScale);
                final used = support.requireCapacity(wrench,
                  materia.machine.motion.LinearRailSystem.rating(mill.guideBlock.spec).staticLoad,
                  SAFETY_FACTOR);
                final previous = worst.get(study.axis);
                worst.set(study.axis, previous == null ? used : Math.max(previous, used));
                if (!overloadRejected) {
                  try {
                    support.requireCapacity(wrench, 1, SAFETY_FACTOR);
                  } catch (error:Exception) overloadRejected = '$error'.contains("static capacity exceeded");
                }
              }
            }
          }
        }
      }
    }
    if (!overloadRejected) throw "Guide admission accepted a one-newton bearing under the actual assembled load";
    for (study in studies)
      trace('Mill ${study.axis} guide static utilization: ${worst.get(study.axis)} (assumed capacity, cutting envelope and safety factor)');
  }

  static function descends(id:String, root:String, parents:Map<String, String>):Bool {
    final seen:Array<String> = [];
    while (true) {
      if (id == root) return true;
      if (seen.contains(id)) throw "Guide study found a cyclic mate tree";
      seen.push(id);
      final parent = parents.get(id);
      if (parent == null) return false;
      id = parent;
    }
  }

  static function add(wrench:GuideSupportWrench,
      fx:Float, fy:Float, fz:Float, x:Float, y:Float, z:Float):GuideSupportWrench {
    return GuideSupportWrench(fx: wrench.fx + fx,
      fy: wrench.fy + fy,
      fz: wrench.fz + fz,
      mx: wrench.mx + y * fz - z * fy,
      my: wrench.my + z * fx - x * fz,
      mz: wrench.mz + x * fy - y * fx);
  }
}
