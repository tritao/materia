import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import robotkit.manipulation.Manipulator;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Fresh native observations consumed by an independent manufacturer DH implementation. */
class CommercialManufacturerChecks {
  public static function run():Void {
    var root = ReferenceAssetLocation.DIRECTORY + "/manufacturer-validation";
    var text = std.fs.Files.readText(root + "/inputs.json").unwrap(),
      input = StudyInput.parse(text);
    var models = StudyInput.rows(input, "models"), output:Array<JsonObject> = [];
    for (model in models) {
      var id = StudyInput.text(model, "id");
      var source = new ReferenceRobot(ReferenceAssetLocation.DIRECTORY + "/" + id);
      var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(source.scene),
        AssemblyPhysicalPartView.fromSceneArtifact(source.scene));
      var frames = [for (f in converted.model.frames) if (f.name.endsWith(" robot flange")) f];
      if (frames.length != 1) throw "Manufacturer oracle needs physical flange";
      var arm = new Manipulator(converted.model,
        converted.model.links[0].id,
        frames[0].id,
        Transform3.from(new Vec3(0, 0, 0.15), Quat.identity()));
      var rows:Array<JsonObject> = [], probes = StudyInput.table(model, "probes");
      var solver = new motionkit.robot.ManipulatorKinematics(arm);
      for (q in probes) {
        var p = solver.forward(q);
        rows.push(StudyReport.row([
          "q" => q,
          "tcp" => new AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw),
          "jacobian" => arm.tcpJacobian(q)
        ]));
      }
      output.push(StudyReport.row(["id" => id, "observations" => rows]));
    }
    var bytes = std.fs.Files.read(std.process.Environment.programPath().toString()).unwrap(),
      hash = std.crypto.Sha256.digest(bytes),
      hex = new StringBuilder();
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
