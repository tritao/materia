import materia.cad.modeling.Part;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.assembly.PosedParts;
import materia.machine.control.power.BatteryPack;
import materia.machine.control.power.IsolatedDcConverter;
import materia.machine.testing.ArmWeldingToolFixture;
import materia.machine.testing.MobileBaseFixture;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.machine.testing.MobileWeldingRobotFixture;
import materia.machine.testing.RobotArmFixture;
import materia.process.SceneArtifactWelding.SceneArtifactTorch;
import materia.process.WeldingArtifact;
import materia.project.SceneArtifact;
class MobileWelderChecks {
  static function main():Void run();
  public static function run(checkDefault:Bool = true):Void {
    if (checkDefault) MobileBaseChecks.run();
    final defaultBase = MobileBaseFixture(RobotArmFixture(false));
    if (!defaultBase.hasPort("compressedAir")) throw "Suction tool services must still pass through";
    final welding = RobotArmFixture(false, ArmWeldingToolFixture());
    welding.replaceComponent("powerSupply", IsolatedDcConverter(48, 48, 75, 6, {
      width: 120,
      height: 60,
      depth: 30,
      efficiency: 0.95,
      massKg: 2,
      regenerativePower: 2500
    }));
    final robot = MobileBaseFixture(welding,
      48,
      {
        length: 2400,
        width: 1000,
        payloadX: 700,
        batteryX: -600,
        battery: BatteryPack(48, 25000, 1000, 600, 180, 230, 4)
      });
    if (robot.hasPort("compressedAir")
      || !robot.hasPort("torchPower")) {
      throw "Base must expose the actual tool services";
    }
    robot.connectPorts("arm-pack", "battery", "power3", "arm/powerSupply", "dc");
    if (robot.upstream("arm/driver1",
      "power").port.instanceId != "battery") {
      throw "Arm power must trace to the floating pack";
    }
    if (robot.length != 2400 || robot.width != 1000) throw "Payload platform dimensions were lost";
    if (Math.abs(robot.trackWidth() - defaultBase.trackWidth())
      > 1e-6) {
      throw "Changing deck dimensions must preserve the drive geometry";
    }
    final carrier = MobileWeldingRobotFixture();
    final diagnostics = carrier.check();
    diagnostics.throwIfErrors();
    if (carrier.upstream("source", "mains").port.instanceId != "battery") throw "Welding source is not battery fed";
    if (!carrier.upstreamChain("source", "mains").contains("inverter/mains")) throw "Welder bypasses inverter";
    for (driver in ["driverLeft", "driverRight"]) {
      final trace = carrier.upstreamChain(driver, "power");
      if (!trace.contains("driveSupply/dc")
        || !trace.contains("battery/power1")) {
        throw 'Wheel driver $driver bypasses the isolated drive supply';
      }
    }
    if (carrier.driveSupply == null
      || carrier.driveSupply.voltage.volts() != 48) {
      throw "Drive supply rating is missing";
    }
    final parents = carrier.mateParents();
    for (name in ["source",
      "inverter", "cylinder"]) {
      if (parents.get(name) != "deck") throw 'Equipment $name is not carried';
    }
    final poses = carrier.solvedPoses();
    final parts = PosedParts();
    final placed:Array<{id:String, part:Part, box:materia.machine.assembly.PosedParts.PartBox}> = [];
    {
      defer {
        for (entry in placed) entry.part.close();
        parts.close();
      }
      for (member in carrier.components()) {
        final pose = poses.get(member.id);
        if (pose == null) throw 'Missing pose for ${member.id}';
        final part = parts.posed(member.component, pose);
        placed.push({id: member.id, part: part, box: PosedParts.boxOf(part)});
      }
      for (equipment in placed) {
        if ((switch equipment.id {
          case "battery" | "source" | "inverter" | "cylinder" | "computerSupply" | "driveSupply": true;
          default: false;
        })) {
          if (equipment.box.minX < -carrier.length / 2 - 1e-6 || equipment.box.maxX > carrier.length / 2 + 1e-6
            || equipment.box.minY < -carrier.width / 2 - 1e-6 || equipment.box.maxY
            > carrier.width / 2 + 1e-6) {
            throw 'Equipment ${equipment.id} overhangs the platform footprint';
          }
          for (other in placed) {
            if (other.id != equipment.id && PosedParts.commonVolume(equipment.part,
              equipment.box,
              other.part,
              other.box) > 1) {
              throw 'Equipment ${equipment.id} intersects ${other.id}';
            }
          }
        }
      }
    }
    final mass = carrier.massProperties();
    if (mass.unaccounted.length != 0
      || mass.mass < 230 + 55 + 45 + 75) {
      throw "Carried equipment mass is not accounted for";
    }
    println('Carried mass ${mass.mass.roundTo(1)} kg; equipment footprint and clearance passed');
    final scene = SceneArtifact.decode(MobileWelderPreviewFixture.cell());
    final drive:materia.project.SceneArtifact.SceneArtifactMobileBase = scene.mobileBase
      ?? throw Exception("Missing mobile base");
    if (scene.mobileBase == null || scene.robotTools == null
      || scene.robotTools.length != 1 || scene.robotTools[0].kind != "torch" || scene.mobileBase.footprintLength
      != carrier.length / 1000) {
      throw "The mobile scene lost its CAD drive or torch";
    }
    final definition:materia.assembly.AssemblyDefinition = scene.assemblyDefinition
      ?? throw Exception("Missing assembly definition");
    final count = materia.assembly.AssemblyDefinitionFlattener.flatten(definition).occurrences.length;
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      physical,
      scene.assemblyState,
      {mobileBase: scene.mobileBase});
    if (converted.partLinks.exists("work/basePlate") || !converted.partLinks
      .exists("robot/basePlate")) {
      throw "Stationary welded surroundings must stay outside the mobile robot model";
    }
    if (materia.assembly.AssemblyDefinitionFlattener.flatten(definition).occurrences.length
      != count) {
      throw "Robot selection must not mutate the source CAD assembly";
    }
    var rejected = false;
    try AssemblySimulationBridge.toRobotModel(definition,
      physical,
      scene.assemblyState,
      {freeOccurrences: ["work/upright"], mobileBase: scene.mobileBase}) catch (_:Exception) rejected = true;
    if (!rejected) throw "A genuinely dynamic part must still reject a fixed joint";
    final baseMobile:materia.project.SceneArtifact.SceneArtifactMobileBase = scene.mobileBase
      ?? throw Exception("Missing mobile base");
    final wrong:materia.project.SceneArtifact.SceneArtifactMobileBase = {
      leftWheel: baseMobile.leftWheel,
      rightWheel: baseMobile.rightWheel,
      wheelRadius: baseMobile.wheelRadius,
      trackWidth: baseMobile.trackWidth,
      maxLinearSpeed: baseMobile.maxLinearSpeed,
      maxAngularSpeed: baseMobile.maxAngularSpeed,
      maxLinearAcceleration: baseMobile.maxLinearAcceleration,
      maxAngularAcceleration: baseMobile.maxAngularAcceleration,
      footprintLength: baseMobile.footprintLength,
      footprintWidth: baseMobile.footprintWidth,
      robot: "robot/arm",
      origin: baseMobile.origin,
      energy: baseMobile.energy
    };
    rejected = false;
    try AssemblySimulationBridge.toRobotModel(definition,
      physical, scene.assemblyState, {mobileBase: wrong}) catch (_:Exception) rejected = true;
    if (!rejected) throw "A robot selection must reject joints crossing its boundary";
    final robotTools = scene.robotTools;
    if (robotTools == null) throw "Missing robot tools";
    final torch:SceneArtifactTorch = WeldingArtifact.torch(robotTools[0])
      ?? throw Exception("Missing torch");
    if (!torch.groundedWork.contains("work/basePlate") || torch.groundedWork.contains("robot/basePlate"))
      throw "The work clamp must ground the work, not the floating chassis";
    if (drive.maxLinearAcceleration >= MobileBaseFixture.MAX_LINEAR_ACCELERATION)
      throw "Heavy payload acceleration must follow the available drive effort and carried mass";
    println('Mobile scene: ${drive.maxLinearAcceleration.roundTo(3)} m/s2, independently grounded work');
    println('Mobile payload layout and tool service checks passed; welding platform ${carrier.length} x ${carrier.width} mm');
  }
}
