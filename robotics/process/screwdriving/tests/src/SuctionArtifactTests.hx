import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.process.SceneArtifactSuction;
import materia.process.SceneArtifactSuction.SuctionModels;
import materia.process.SuctionArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactRobotTool;

/** Suction tools carry their seal model and cups in the extension `materia.process` owns. */
class SuctionArtifactTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function rejects(tool:SceneArtifactRobotTool, diagnostic:String):Void {
    var error = "";
    try SuctionArtifact.validate(scene(tool)) catch (value:Exception) error = '$value';
    check(error.contains(diagnostic), 'Expected "$diagnostic", got "$error"');
  }

  static function scene(tool:SceneArtifactRobotTool):SceneArtifactData {
    final assembly:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "suction-test",
      lengthUnit: "mm",
      definitions: [{id: "cup", connectors: [{name: "tcp", frame: AssemblyFrames.identity()}]}],
      joints: [],
      occurrences: [{id: "cup", definition: "cup", initialPose: AssemblyFrames.identity()}]
    };
    return {metresPerUnit: 0.001, parts: [], assemblyDefinition: assembly, robotTools: [tool]};
  }

  static function tool(?model:SceneArtifactSuction, ?connector:String, ?member:String,
      kind:String = "suction"):SceneArtifactRobotTool return {
        kind: kind,
        members: ["cup"],
        contact: {occurrence: "cup", connector: "tcp"},
        channel: "cup.enable",
        extensions: [SuctionArtifact.toolExtension(model ?? SuctionModels.standard(),
          [{occurrence: member ?? "cup", connector: connector ?? "tcp"}])]
      };

  public static function run():Void {
    final model = SuctionModels.ideal(60, 40, 0);
    SuctionArtifact.validate(scene(tool(model)));
    final restored = SuctionArtifact.suction(tool(model));
    check(restored != null && restored.model.sealedVacuumKpa == 60 && restored.model.pickupPressDepthMetres == 0
      && restored.contacts[0].occurrence == "cup", "suction record round trip");
    rejects(tool({sealedVacuumKpa: 60, graspThresholdKpa: 60, pickupPressDepthMetres: 0}), "Suction model");
    rejects(tool({sealedVacuumKpa: 60, graspThresholdKpa: 40, pickupPressDepthMetres: -0.001}), "Suction model");
    rejects(tool(null, "nowhere"), "without its CAD contact connector");
    rejects(tool(null, null, "outside"), "cup outside its mounted tool");
    rejects(tool(null, null, null, "gripper"), "suction assumptions on another tool kind");
    rejects({kind: "suction", members: ["cup"], contact: {occurrence: "cup", connector: "tcp"}, channel: "c"},
      "needs its suction model");
    final base = tool();
    rejects({
      kind: base.kind,
      members: base.members,
      contact: base.contact,
      channel: base.channel,
      extensions: base.extensions,
      torch: {
        wireSpeedChannel: "wire",
        voltageChannel: "volts",
        groundedWork: ["cup"],
        maxCurrentA: 350,
        efficiency: 0.88,
        wireDiameterMm: 1.2,
        stickoutMm: 15,
        maxWireSpeedMPerMin: 20,
        depositionEfficiency: 0.95
      }
    }, "another tool description");
    println('Suction artifact: $checks checks passed');
  }
}
