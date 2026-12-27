import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadkit.modeling.AssemblyState;
import machinekit.motion.GuideSupport;
import machinekit.motion.GuideSupport.GuideSupportWrench;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact.SceneArtifactData;

/** Reference guide admission at the drive acceleration limits and travel corners.
 * Cutting load is an assumed envelope of 500 N per world axis, with a static
 * safety factor of two. Equal block stiffness is assumed; this is not a life calculation. */
class BenchMillGuideLoads {
  static inline final CUTTING_FORCE:Float = 500;
  static inline final SAFETY_FACTOR:Float = 2;

  public static function run(mill:BenchMill, scene:SceneArtifactData, prefix:String):Void {
    var assemblyDefinition = scene.assemblyDefinition;
    if (assemblyDefinition == null) throw "Guide study requires an assembly definition";
    var physicalView = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    var model = AssemblySimulationBridge.toRobotModel(assemblyDefinition, physicalView, scene.assemblyState).model;
    // Check the generated assembly-to-SI boundary against the physical shaft+nut+bearing
    // load path, not against the resolver's own value: an extra conversion makes it 1000x stiff.
    var initial = new AssemblyState(assemblyDefinition, scene.assemblyState);
    var geometry = new AssemblyState(assemblyDefinition, scene.assemblyState);
    for (drive in mill.axisDrives) {
      var spec = drive.spec, axis = spec.id.toUpperCase();
      var screwId = prefix + "screw" + axis;
      var couplings = [for (coupling in model.couplings) if (coupling.id == screwId + "-lead") coupling];
      if (couplings.length != 1 || couplings[0].stiffnessLaw == null)
        throw 'Screw $axis must retain its position-dependent stiffness law in the SI model';
      var law = couplings[0].stiffnessLaw;
      var lowestExpected = Math.POSITIVE_INFINITY;
      for (bound in [spec.lower, spec.upper]) {
        geometry.setJoint(prefix + spec.id, bound);
        geometry.forwardKinematics();
        var inverse = AssemblyFrames.inverse(geometry.worldPose(screwId));
        var fixed = geometry.worldConnector(screwId + "Fixed", "axis");
        var nutPose = geometry.worldConnector(screwId + "Nut", "bore");
        var bearingStation = AssemblyFrames.transformPoint(inverse, fixed.x, fixed.y, fixed.z).z;
        var nutStation = AssemblyFrames.transformPoint(inverse, nutPose.x, nutPose.y, nutPose.z).z;
        var shaft = drive.screw.axialComplianceBetween(bearingStation, nutStation);
        var expectedNPerM = (1.0 / (shaft + 1.0 / 200000.0 + 1.0 / 300000.0)) / scene.metresPerUnit;
        var actualNPerM = law.at(id -> (geometry.joint(id) - initial.joint(id)) * scene.metresPerUnit);
        if (!(Math.abs(actualNPerM / expectedNPerM - 1) <= 1e-9))
          throw 'Screw $axis must retain physical stiffness after assembly length conversion';
        lowestExpected = Math.min(lowestExpected, expectedNPerM);
      }
      if (!(couplings[0].stiffness > 0 && couplings[0].stiffness <= lowestExpected * (1 + 1e-9)))
        throw 'Screw $axis planning stiffness must remain conservative over its travel envelope';
    }
    // Independently validate the encoder datum against the assembled SI model,
    // including guide blocks upstream of the head in the moving subtree.
    var gravity = robotkit.model.DriveLoads.basicForAxis(model,
      prefix + "z",
      new robotkit.model.SteadyLoads(0, robotkit.model.DriveLoads.GRAVITY));
    var vertical = [for (coupling in model.couplings) if (coupling.id == prefix + "screwZ-lead") coupling];
    if (gravity == null || vertical.length != 1 || !(vertical[0].stiffness > 0))
      throw "Loaded datum check lost its assembled gravity load or screw stiffness";
    var expectedDatumM = gravity.gravityForce / vertical[0].stiffness;
    if (Math.abs(mill.gravityDatumCorrectionMm() * scene.metresPerUnit - expectedDatumM) > 1e-12)
      throw "Loaded encoder datum must equal the assembled gravity force divided by physical screw stiffness";
    var physicalParts:Map<String, materia.assembly.AssemblyPhysical.AssemblyPhysicalPart> = [];
    for (part in physicalView.parts) physicalParts.set(part.id, part);
    var definitions:Map<String, String> = [];
    for (occurrence in assemblyDefinition.occurrences) definitions.set(occurrence.id, occurrence.definition);
    var lengthScale = scene.metresPerUnit;
    var volumeScale = lengthScale * lengthScale * lengthScale;
    var state = new AssemblyState(assemblyDefinition, scene.assemblyState);
    var parents = mill.mateParents();
    var studies = [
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
    var accelerations:Array<{x:Float, y:Float, z:Float}> = [];
    for (i in 0...studies.length) {
      var study = studies[i], spec = mill.specs[i];
      var limit = model.coupledLimits(prefix + study.axis).requireAcceleration();
      if (!Math.isFinite(limit) || !(limit > 0)) throw '${study.axis} guide study requires an acceleration limit';
      var original = state.joint(prefix + study.axis);
      state.setJoint(prefix + study.axis, spec.lower);
      state.forwardKinematics();
      var firstPose = state.worldPose(prefix + study.root);
      var first = {x: firstPose.x, y: firstPose.y, z: firstPose.z};
      state.setJoint(prefix + study.axis, spec.lower + 1);
      state.forwardKinematics();
      var second = state.worldPose(prefix + study.root);
      var dx = second.x - first.x, dy = second.y - first.y, dz = second.z - first.z;
      var distance = Math.sqrt(dx * dx + dy * dy + dz * dz);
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
        var solid = entry.component.geometry();
        stockTop = solid.shape.bounds().get_max().get_z();
        solid.close();
      }
    }
    if (!(stockTop > 0)) throw "Guide study requires the actual stock top";
    var worst:Map<String, Float> = [];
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
            var inverse = AssemblyFrames.inverse(state.worldPose(prefix + study.rail));
            var centres:Array<{x:Float, y:Float, z:Float}> = [];
            for (id in study.blocks) {
              var cx = 0.0, cy = 0.0, cz = 0.0;
              for (i in 1...5) {
                var mount = state.worldConnector(prefix + id, 'mount$i');
                cx += mount.x / 4;
                cy += mount.y / 4;
                cz += mount.z / 4;
              }
              centres.push(AssemblyFrames.transformPoint(inverse, cx, cy, cz));
            }
            var centreX = 0.0, centreY = 0.0, centreZ = 0.0;
            var minX = centres[0].x, maxX = minX, minZ = centres[0].z, maxZ = minZ;
            for (point in centres) {
              centreX += point.x / 4;
              centreY += point.y / 4;
              centreZ += point.z / 4;
              minX = Math.min(minX, point.x);
              maxX = Math.max(maxX, point.x);
              minZ = Math.min(minZ, point.z);
              maxZ = Math.max(maxZ, point.z);
            }
            var screw = state.worldPose(prefix + "screw" + study.axis.toUpperCase());
            var drive = AssemblyFrames.transformPoint(inverse, screw.x, screw.y, screw.z);
            var support = new GuideSupport((maxX - minX) * lengthScale,
              (maxZ - minZ) * lengthScale,
              (drive.x - centreX) * lengthScale,
              (drive.y - centreY) * lengthScale);
            var masses:Array<{mass:Float, x:Float, y:Float, z:Float, mask:Int}> = [];
            for (entry in mill.components()) {
              if (descends(entry.id, study.root, parents)) {
                var definition = definitions.get(prefix + entry.id);
                if (definition == null) throw 'Guide study has no occurrence for "${entry.id}"';
                var physical = physicalParts.get(definition);
                if (physical == null) throw 'Guide study has no physical part for "$definition"';
                var local = physical.centerOfMass;
                var world = AssemblyFrames.transformPoint(state.worldPose(prefix + entry.id), local[0], local[1],
                  local[2]);
                var point = AssemblyFrames.transformPoint(inverse, world.x, world.y, world.z);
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
            var toolFrame = state.worldConnector(prefix + "tool", "tip");
            var cutting:{x:Float, y:Float, z:Float} = study.axis == "z" ? {
              x: toolFrame.x, y: toolFrame.y, z: toolFrame.z
            }
              : AssemblyFrames.transformPoint(state.worldPose(prefix + "stock"), 0, 0, stockTop);
            var tip = AssemblyFrames.transformPoint(inverse, cutting.x, cutting.y, cutting.z);
            for (accelerationCase in 0...8) {
              for (cuttingCase in 0...8) {
                var wrench:GuideSupportWrench = new GuideSupportWrench(fx: 0, fy: 0, fz: 0, mx: 0, my: 0, mz: 0);
                for (mass in masses) {
                  var ax = 0.0, ay = 0.0, az = 0.0;
                  for (i in 0...accelerations.length) {
                    if ((mass.mask & (1 << i)) != 0) {
                      var sign = (accelerationCase & (1 << i)) == 0 ? -1.0 : 1.0;
                      ax += sign * accelerations[i].x;
                      ay += sign * accelerations[i].y;
                      az += sign * accelerations[i].z;
                    }
                  }
                  var force = AssemblyFrames.transformVector(inverse,
                    -mass.mass * ax,
                    -mass.mass * ay,
                    mass.mass * (-robotkit.model.DriveLoads.GRAVITY - az));
                  wrench = add(wrench, force.x, force.y, force.z, mass.x, mass.y, mass.z);
                }
                var force = AssemblyFrames.transformVector(inverse,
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
                var used = support.requireCapacity(wrench,
                  machinekit.motion.LinearRailSystem.rating(mill.guideBlock.spec).staticLoad,
                  SAFETY_FACTOR);
                var previous = worst.get(study.axis);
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
    var seen:Array<String> = [];
    while (true) {
      if (id == root) return true;
      if (seen.contains(id)) throw "Guide study found a cyclic mate tree";
      seen.push(id);
      var parent = parents.get(id);
      if (parent == null) return false;
      id = parent;
    }
  }

  static function add(wrench:GuideSupportWrench,
      fx:Float, fy:Float, fz:Float, x:Float, y:Float, z:Float):GuideSupportWrench {
    return new GuideSupportWrench(fx: wrench.fx + fx,
      fy: wrench.fy + fy,
      fz: wrench.fz + fz,
      mx: wrench.mx + y * fz - z * fy,
      my: wrench.my + z * fx - x * fz,
      mz: wrench.mz + x * fy - y * fx);
  }
}
