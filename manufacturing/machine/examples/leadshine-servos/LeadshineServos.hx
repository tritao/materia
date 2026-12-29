import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.motion.LeadshineServo;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Small and large frames, without and with brake, in separate rows. */
class LeadshineServos {
  public static function assembly():MachineAssembly {
    final result = MachineAssembly();
    result.group("Servo samples");
    final names = ["0050MA40", "0100MA40", "0200MA60", "0400MA60", "0750MA80", "1000MA80"];
    for (brake in [false, true]) {
      for (i in 0...names.length) {
        final motor = LeadshineServo.model('ELM1H-${names[i]}${brake ? "E" : "F"}');
        final id = 'motor${i}${brake ? "E" : "F"}';
        final pose = AssemblyFrames.translation(i * 120, brake ? 150 : 0, 0);
        result.addComponent(id, motor, pose);
        result.addComponent(id + "-shaft", motor.shaft(), pose);
        result.addMate(id + "-shaft-seat", "fixed", id, "shaftAxis", id + "-shaft", "input");
      }
    }
    final largeNames = [
      "ELM2L-1500LA100FT-H",
      "ELM2H-1800LD130F-HD",
      "ELM2M-2000LB130F-H",
      "ELM2M-2900LD180FT-H",
      "ELM2M-4400LD180FT-H",
      "ELM2M-5500LD180FT-H",
      "ELM2M-7500LD180FT-H"
    ];
    for (brake in [false, true]) {
      for (i in 0...largeNames.length) {
        var name = largeNames[i];
        if (brake) name = name.replace("FT-H", "ET-H").replace("F-H", "E-H");
        final motor = LeadshineServo.model(name);
        final id = 'large${i}${brake ? "E" : "F"}';
        final pose = AssemblyFrames.translation(i * 250, brake ? 780 : 480, 0);
        result.addComponent(id, motor, pose);
        result.addComponent(id + "-shaft", motor.shaft(), pose);
        result.addMate(id + "-shaft-seat", "fixed", id, "shaftAxis", id + "-shaft", "input");
      }
    }
    return result;
  }
  public static function preview():Bytes return SceneArtifact.encode(AssemblyPreview.scene(assembly(),
    "leadshine-servos"));
  public static function main():Void {
    final scene = SceneArtifact.decode(preview());
    if (scene.assemblyDefinition == null || scene.assemblyDefinition.occurrences.length
      != 52) {
      throw "Leadshine gallery is missing motor or shaft occurrences";
    }
    final directory = std.process.Environment.variable("LEADSHINE_STEP_DIR");
    if (directory != null) {
      if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
      for (name in LeadshineServo.catalog().designations()) {
        final motor = LeadshineServo.model(name);
        final housing = motor.geometry();
        final shaft = motor.shaft().geometry();
        housing.exportStep(directory + "/" + name + "-housing.step");
        shaft.exportStep(directory + "/" + name + "-shaft.step");
        housing.close();
        shaft.close();
      }
    }
    println('Leadshine gallery: ${scene.parts.length} motor and shaft parts');
  }
}
