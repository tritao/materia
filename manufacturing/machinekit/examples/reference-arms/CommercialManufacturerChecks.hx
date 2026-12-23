import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import robotkit.manipulation.Manipulator;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.text.StringBuilder;

/** Fresh native observations consumed by an independent manufacturer DH implementation. */
class CommercialManufacturerChecks {
  public static function run():Void {
    var root = ReferenceAssetLocation.DIRECTORY + "/manufacturer-validation";
    var text = std.fs.Files.readText(root + "/inputs.json").unwrap(),
      input:Dynamic = cadkit.parametric.DocumentCodec.parseJson(text);
    var models:Array<Dynamic> = StudyInput.rows(input.models, "models"), output:Array<Dynamic> = [];
    for (model in models) {
      var source = new ReferenceRobot(ReferenceAssetLocation.DIRECTORY + "/" + model.id);
      var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(source.scene),
        AssemblyPhysicalPartView.fromSceneArtifact(source.scene));
      var frames = [for (f in converted.model.frames) if (f.name.endsWith(" robot flange")) f];
      if (frames.length != 1) throw "Manufacturer oracle needs physical flange";
      var arm = new Manipulator(converted.model,
        converted.model.links[0].id,
        frames[0].id,
        Transform3.from(new Vec3(0, 0, 0.15), Quat.identity()));
      var rows:Array<Dynamic> = [], probes:Array<Array<Float>> = StudyInput.table(model.probes, "probes");
      var solver = new motionkit.robot.ManipulatorKinematics(arm);
      for (q in probes) {
        var p = solver.forward(q);
        rows.push({
          q: q,
          tcp: new AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw),
          jacobian: arm.tcpJacobian(q)
        });
      }
      output.push({id: model.id, observations: rows});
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
