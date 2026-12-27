import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.BomLine;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.PurePartComponent;
import std.expression.Value;
import std.test.Expect;

/**
 * Pure-data Host + Wasm-GC configurator gate for the 4 robotic arm machines:
 *   1. machines/robot-arm     (6-axis industrial serial arm on welded pedestal)
 *   2. machines/cobot-arm     (Reach850 collaborative 6-axis arm on slotted bench)
 *   3. machines/overhead-arm  (inverted Reach900 arm suspended from 4040 gantry frame)
 *   4. machines/track-arm     (6-axis serial arm riding on a 1500mm 7th-axis linear track)
 *
 * Zero OCCT / native CAD dependencies — runs identically on Host and `--target wasm-gc`.
 */
class RoboticsMachinesTests {
  static final ROBOT_ARM_PROJECT = Embed.text("../../../robot-arm/materia.project.hxon");
  static final ROBOT_ARM_ASSEMBLY = Embed.text("../../../robot-arm/robot-arm.assembly.hxon");
  static final ROBOT_ARM_PEDESTAL = Embed.text("../../../robot-arm/parts/robot-pedestal.part.hxon");
  static final ROBOT_ARM_LOCK = Embed.text("../../../robot-arm/materia.lock.hxon");

  static final COBOT_ARM_PROJECT = Embed.text("../../../cobot-arm/materia.project.hxon");
  static final COBOT_ARM_ASSEMBLY = Embed.text("../../../cobot-arm/cobot-arm.assembly.hxon");
  static final COBOT_ARM_LOCK = Embed.text("../../../cobot-arm/materia.lock.hxon");

  static final OVERHEAD_ARM_PROJECT = Embed.text("../../../overhead-arm/materia.project.hxon");
  static final OVERHEAD_ARM_ASSEMBLY = Embed.text("../../../overhead-arm/overhead-arm.assembly.hxon");
  static final OVERHEAD_ARM_PLATE = Embed.text("../../../overhead-arm/parts/overhead-mount-plate.part.hxon");
  static final OVERHEAD_ARM_LOCK = Embed.text("../../../overhead-arm/materia.lock.hxon");

  static final TRACK_ARM_PROJECT = Embed.text("../../../track-arm/materia.project.hxon");
  static final TRACK_ARM_ASSEMBLY = Embed.text("../../../track-arm/track-arm.assembly.hxon");
  static final TRACK_ARM_RISER = Embed.text("../../../track-arm/parts/track-riser-plate.part.hxon");
  static final TRACK_ARM_LOCK = Embed.text("../../../track-arm/materia.lock.hxon");

  static function main():Void {
    final registry = buildRegistry();
    testRobotArm(registry);
    testCobotArm(registry);
    testOverheadArm(registry);
    testTrackArm(registry);
    println("Robotic arm machines pure-data gate PASSED (robot-arm, cobot-arm, overhead-arm, track-arm)");
  }

  static function buildRegistry():ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
    registry.register(PurePartComponent.describe("machines.robot-arm.robot-pedestal", ROBOT_ARM_PEDESTAL,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.overhead-arm.overhead-mount-plate",
      OVERHEAD_ARM_PLATE, "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.track-arm.track-riser-plate", TRACK_ARM_RISER,
      "1.0.0").unwrap()).unwrap();
    return registry;
  }

  static function findBomLine(lines:Array<BomLine>, partNumber:String):Null<BomLine> {
    for (line in lines) {
      if (line.partNumber == partNumber) return line;
    }
    return null;
  }

  static function promotedPortNames(evaluated:EvaluatedAssembly):Array<String>
    return [for (p in evaluated.ports) p.name];

  static function testRobotArm(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/robot-arm/materia.project.hxon", ROBOT_ARM_PROJECT).unwrap();
    Expect.equal(project.name, "6-Axis Industrial Robot Arm");

    final evaluated = ComponentAssembly.open(ROBOT_ARM_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 3);
    Expect.equal(evaluated.mates.length, 2);
    Expect.equal(evaluated.connections.length, 4);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 4);

    // Promoted ports required for Batch 5 robotic workcell sub-assembly composition.
    final ports = promotedPortNames(evaluated);
    Expect.that(ports.contains("base"));
    Expect.that(ports.contains("flange"));
    Expect.that(ports.contains("tcp"));
    Expect.that(ports.contains("power_in"));

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, ROBOT_ARM_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (pedestal + serial arm + electric gripper + controller + teach pendant + dress-pack + anchors).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 7);
    Expect.that(findBomLine(bom, "MK-RA-PED-700-S355") != null);
    Expect.that(findBomLine(bom, "MK-ARM-SER-900-10KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-GRP-ELC-60MM-200N") != null);
    Expect.that(findBomLine(bom, "MK-CTRL-6AX-400V") != null);
    Expect.that(findBomLine(bom, "MK-TP-10IN-ESTOP") != null);
    Expect.that(findBomLine(bom, "MK-DRESS-900-ELC") != null);
    final anchors = findBomLine(bom, "MK-ANC-M16-140");
    Expect.that(anchors != null && anchors.quantity == 4.0);

    // Verify power + tool-IO connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.io"));

    // Live setInput edit on #arm payloadKg and #gripper openingMm updates blueprint hashes and detects drift.
    final beforeArmHash = evaluated.hash("arm") ?? "";
    final beforeGripperHash = evaluated.hash("gripper") ?? "";
    var edited = ComponentAssembly.setInput(ROBOT_ARM_ASSEMBLY, "arm", "payloadKg", Number(16.0, "mass")).unwrap();
    edited = ComponentAssembly.setInput(edited, "gripper", "openingMm", Number(45.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("arm") ?? "") != beforeArmHash);
    Expect.that((editedEval.hash("gripper") ?? "") != beforeGripperHash);
    final drift = ComponentLockfile.verify(editedEval, ROBOT_ARM_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testCobotArm(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/cobot-arm/materia.project.hxon", COBOT_ARM_PROJECT).unwrap();
    Expect.equal(project.name, "Reach850 Collaborative Robot Arm");

    final evaluated = ComponentAssembly.open(COBOT_ARM_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 3);
    Expect.equal(evaluated.mates.length, 2);
    Expect.equal(evaluated.connections.length, 4);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 4);

    // Promoted ports required for Batch 5 workcell sub-assembly composition.
    final ports = promotedPortNames(evaluated);
    Expect.that(ports.contains("base"));
    Expect.that(ports.contains("flange"));
    Expect.that(ports.contains("tcp"));
    Expect.that(ports.contains("work_surface"));

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, COBOT_ARM_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (slotted bench + Reach850 cobot + electric gripper + F/T sensor + cobot controller + teach pendant).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 7);
    Expect.that(findBomLine(bom, "MK-TBL-SLT-1200X800X850") != null);
    Expect.that(findBomLine(bom, "MK-ARM-COB-850-5KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-GRP-ELC-50MM-140N") != null);
    Expect.that(findBomLine(bom, "MK-FT-ISO50-200N") != null);
    Expect.that(findBomLine(bom, "MK-COBOT-CTRL-48V") != null);
    Expect.that(findBomLine(bom, "MK-COBOT-TP-8IN") != null);
    final tnuts = findBomLine(bom, "MK-KIT-TBN-M10");
    Expect.that(tnuts != null && tnuts.quantity == 4.0);

    // Verify power + safety-IO connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.io.safety"));

    // Live setInput edit on #cobot j1Deg + #gripper gripForceN updates blueprints cleanly.
    final beforeCobotHash = evaluated.hash("cobot") ?? "";
    final beforeGripperHash = evaluated.hash("gripper") ?? "";
    var edited = ComponentAssembly.setInput(COBOT_ARM_ASSEMBLY, "cobot", "j1Deg", Number(30.0, "angle")).unwrap();
    edited = ComponentAssembly.setInput(edited, "gripper", "gripForceN", Number(180.0, "force")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("cobot") ?? "") != beforeCobotHash);
    Expect.that((editedEval.hash("gripper") ?? "") != beforeGripperHash);
    final drift = ComponentLockfile.verify(editedEval, COBOT_ARM_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testOverheadArm(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/overhead-arm/materia.project.hxon", OVERHEAD_ARM_PROJECT).unwrap();
    Expect.equal(project.name, "Overhead Inverted Robot Arm");

    final evaluated = ComponentAssembly.open(OVERHEAD_ARM_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 4);
    Expect.equal(evaluated.mates.length, 3);
    Expect.equal(evaluated.connections.length, 4);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 4);

    // Verify promoted ports.
    final ports = promotedPortNames(evaluated);
    Expect.that(ports.contains("base"));
    Expect.that(ports.contains("flange"));
    Expect.that(ports.contains("tcp"));
    Expect.that(ports.contains("cabinet_in"));

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, OVERHEAD_ARM_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (4040 frame + overhead mount plate + inverted serial arm + gripper + festoon + controller + gussets).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 8);
    Expect.that(findBomLine(bom, "MK-FRM-4040-1600X1400X1900-FT-CB") != null);
    Expect.that(findBomLine(bom, "MK-OHA-PLT-260X260X20") != null);
    Expect.that(findBomLine(bom, "MK-ARM-SER-900-10KG-INV") != null);
    Expect.that(findBomLine(bom, "MK-GRP-ELC-60MM-200N") != null);
    Expect.that(findBomLine(bom, "MK-FEST-C30-1600") != null);
    Expect.that(findBomLine(bom, "MK-CTRL-6AX-400V") != null);
    final gussets = findBomLine(bom, "MK-GUS-4040-HVY");
    Expect.that(gussets != null && gussets.quantity == 16.0);

    // Verify power + tool-IO connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.io"));

    // Live setInput edit on #mount_plate plate_thickness + #arm j2Deg updates blueprints cleanly.
    final beforePlateHash = evaluated.hash("mount_plate") ?? "";
    final beforeArmHash = evaluated.hash("arm") ?? "";
    var edited = ComponentAssembly.setInput(OVERHEAD_ARM_ASSEMBLY, "mount_plate", "plate_thickness",
      Number(25.0, "length")).unwrap();
    edited = ComponentAssembly.setInput(edited, "arm", "j2Deg", Number(-20.0, "angle")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("mount_plate") ?? "") != beforePlateHash);
    Expect.that((editedEval.hash("arm") ?? "") != beforeArmHash);
    final drift = ComponentLockfile.verify(editedEval, OVERHEAD_ARM_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testTrackArm(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/track-arm/materia.project.hxon", TRACK_ARM_PROJECT).unwrap();
    Expect.equal(project.name, "7-Axis Track-Mounted Robot Arm");

    final evaluated = ComponentAssembly.open(TRACK_ARM_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 5);
    Expect.equal(evaluated.mates.length, 4);
    Expect.equal(evaluated.connections.length, 5);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 4);

    // Verify promoted ports.
    final ports = promotedPortNames(evaluated);
    Expect.that(ports.contains("base"));
    Expect.that(ports.contains("flange"));
    Expect.that(ports.contains("tcp"));
    Expect.that(ports.contains("carriage"));

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, TRACK_ARM_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (4040 base frame + 1500mm 80mm track + riser plate + serial arm + gripper + drag chain + anchors).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 9);
    Expect.that(findBomLine(bom, "MK-FRM-4040-2000X600X450-FT-CB") != null);
    Expect.that(findBomLine(bom, "MK-LIN-BLT-80MM-1500") != null);
    Expect.that(findBomLine(bom, "MK-TRA-RISER-220X220X24") != null);
    Expect.that(findBomLine(bom, "MK-ARM-SER-900-10KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-GRP-ELC-60MM-200N") != null);
    Expect.that(findBomLine(bom, "MK-ECHAIN-1500-55X75") != null);
    final anchors = findBomLine(bom, "MK-ANC-M12-120");
    Expect.that(anchors != null && anchors.quantity == 8.0);
    Expect.that(findBomLine(bom, "MK-CTRL-7AX-400V") != null);

    // Verify track servo + robot power + energy-chain IO connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical"));
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.io"));

    // Live setInput edit on #track payloadKg + #riser_plate plate_thickness updates blueprints cleanly.
    final beforeTrackHash = evaluated.hash("track") ?? "";
    final beforeRiserHash = evaluated.hash("riser_plate") ?? "";
    var edited = ComponentAssembly.setInput(TRACK_ARM_ASSEMBLY, "track", "payloadKg",
      Number(75.0, "mass")).unwrap();
    edited = ComponentAssembly.setInput(edited, "riser_plate", "plate_thickness", Number(30.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("track") ?? "") != beforeTrackHash);
    Expect.that((editedEval.hash("riser_plate") ?? "") != beforeRiserHash);
    final drift = ComponentLockfile.verify(editedEval, TRACK_ARM_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }
}
