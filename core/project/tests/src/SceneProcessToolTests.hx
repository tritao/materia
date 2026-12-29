import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import std.bytes.Bytes;
import std.wire.JsonWire;

/** Process tools in a scene artifact: contact registration and the tool changer. */
class SceneProcessToolTests {
  /** Contact registration probes with a mounted torch; the welder behind it is its owner's to check. */
  public static function torchTool():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final frame = AssemblyFrames.identity();
    final cell:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "tcp", frame: frame}]
      }],
      occurrences: [for (id in [
        "torch",
        "plate",
        "upright"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: []
    };
    function torch():materia.project.SceneArtifact.SceneArtifactRobotTool return {
      kind: "torch",
      members: ["torch"],
      contact: {occurrence: "torch", connector: "tcp"},
      channel: "tool/torch.arc",
      sensor: "tool/torch.weld"
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: cell,
      robotTools: [torch()]
    };
    ContactWorkTests.run(data, torch());
  }

  /** A tool changer's CAD interfaces and measured identities are plain mission data. */
  public static function toolChangerWire():Void {
    final toolChanger:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "robot/master", connector: "tool"},
      lockOutput: "changer.lock",
      lockedInput: "changer.locked",
      identityInputs: ["changer.id0", "changer.id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip.close",
          occurrence: "robot/gripper",
          connector: "mount",
          dock: {occurrence: "dock/gripper", connector: "seat"},
          identityCode: 1
        },
        {
          id: "screwdriver",
          channel: "driver.start",
          occurrence: "robot/driver",
          connector: "mount",
          dock: {occurrence: "dock/driver", connector: "seat"},
          identityCode: 2
        }
      ]
    };
    final changerMission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "changeTool", targetToolId: "screwdriver"}],
      toolChanger: toolChanger
    };
    final changerBytes = @:privateAccess SceneArtifact.encodeMission(changerMission);
    final changerDecoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(changerBytes);
    check(changerDecoded.toolChanger != null && changerDecoded.toolChanger.initialToolId == "gripper"
      && changerDecoded.toolChanger.identityInputs[1] == "changer.id1"
      && changerDecoded.toolChanger.tools[1].identityCode == 2 && changerDecoded.steps[0].targetToolId == "screwdriver",
      "tool changer CAD interfaces, measured identity and change step round trip independently");
    final changerJson = JsonWire.encode(changerMission);
    rejects(() -> JsonWire.decode<materia.project.SceneArtifact.SceneArtifactMission>(changerJson.replace('"6:identityCode",2',
      '"6:identityCode",2.5')).unwrap(),
      "tool changer decoder rejects fractional physical identity codes");
  }
}
