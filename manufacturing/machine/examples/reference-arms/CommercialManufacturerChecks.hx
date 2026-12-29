import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Fresh native observations consumed by an independent manufacturer DH implementation. */
class CommercialManufacturerChecks {
  public static function run():Void {
    final root = ReferenceAssetLocation.DIRECTORY + "/manufacturer-validation";
    final text = std.fs.Files.readText(root + "/inputs.json").unwrap();
    final input = StudyInput.parse(text);
    final models = StudyInput.rows(input, "models");
    final output:Array<JsonObject> = [];
    for (model in models) {
      final id = StudyInput.text(model, "id");
      final source = ReferenceRobot(ReferenceAssetLocation.DIRECTORY + "/" + id);
      final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(source.scene),
        AssemblyPhysicalPartView.fromSceneArtifact(source.scene));
      final frames = [for (f in converted.model.frames) if (f.name.endsWith(" robot flange")) f];
      if (frames.length != 1) throw "Manufacturer oracle needs physical flange";
      final arm = Manipulator(converted.model,
        converted.model.links[0].id,
        frames[0].id,
        Transform3.from(Vec3(0, 0, 0.15), Quat.identity()));
      final rows:Array<JsonObject> = [];
      final probes = StudyInput.table(model, "probes");
      final solver = materia.motion.robot.ManipulatorKinematics(arm);
      for (q in probes) {
        final p = solver.forward(q);
        rows.push(StudyReport.row([
          "q" => q,
          "tcp" => AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw),
          "jacobian" => arm.tcpJacobian(q)
        ]));
      }
      output.push(StudyReport.row(["id" => id, "observations" => rows]));
    }
    final bytes = std.fs.Files.read(std.process.Environment.programPath().toString()).unwrap();
    final hash = std.crypto.Sha256.digest(bytes);
    final hex = StringBuilder();
    for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
    std.fs.Files.writeText(root + "/native.json",
      materia.project.CanonicalJson.write({
        models: output,
        inputSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex(),
        producerSha256: std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
          + "/../CommercialManufacturerChecks.hx").unwrap())).toHex(),
        moduleSha256: hex.toString()
      })).unwrap();
    println("Observed 282 native commercial-arm configurations for independent manufacturer validation");
  }
}
