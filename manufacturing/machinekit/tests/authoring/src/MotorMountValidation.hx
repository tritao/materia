import componentkit.ComponentDiagnostic;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MotorMountChecks;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.RecipeContract;
import machinekit.authoring.RecipeDocument;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;

class MotorMountValidation {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function direct(screw:SocketHeadCapScrew, reverse:Bool):MachineAssembly {
    final motor = NemaStepper.model("17HS19-1684S1");
    final assembly = new MachineAssembly();
    assembly.addComponent("c1", motor);
    assembly.addComponent("c2", new MotorPlate(motor, 6));
    assembly.addComponent("c3", screw);
    if (reverse) {
      assembly.addMate("d2", "fixed", "c3", "head", "c2", "bolt1");
      assembly.addMate("d1", "fixed", "c2", "motor", "c1", "mountFace");
    } else {
      assembly.addMate("d1", "fixed", "c1", "mountFace", "c2", "motor");
      assembly.addMate("d2", "fixed", "c2", "bolt1", "c3", "head");
    }
    return assembly;
  }

  public static function run(binding:RecipeContract, source:String):Void {
    for (model in ["17HS19-1684S1", "23HS22-2804S"]) {
      final motor = NemaStepper.model(model);
      final plate = new MotorPlate(motor, 6);
      check(plate.boltBoreDiameter() == motor.mountScrew(10).clearanceDiameter(Medium),
        "Plate clearance disagrees with motor hardware for " + model);
    }
    final initial = RecipeDocument.load(binding, source).unwrap();
    function compare(size:String, length:Float, code:String):Void {
      final screw = SocketHeadCapScrew.metric(size, length);
      for (reverse in [true, false]) {
        final findings = MotorMountChecks.check(direct(screw, reverse));
        check(code == ""
          ? !findings.hasErrors() : findings.items.exists(item -> item.code == code && item.subject == "c3"),
          'Direct assembly $size x $length disagreed with $code');
      }
      final issues:Array<ComponentDiagnostic> = [];
      final candidate = initial.edit("c3", ["size" => Text(size), "length" => Number(length, "length")], issues);
      check(code == "" ? candidate.isOk() && issues.length == 0
        : candidate.isErr() && issues.length == 1 && issues[0].id == "c3" && issues[0].code == code,
        'HXON assembly $size x $length disagreed with $code');
    }
    compare("M3", 10, "");
    compare("M3", 9.9, "");
    compare("M3", 9.8, "mount.engagement");
    compare("M3", 10.1, "mount.depth");
    compare("M3", 11, "mount.depth");
    compare("M4", 10, "mount.thread");
    final spec = SocketHeadCapScrew.catalog().get("M3");
    final fine = SocketHeadCapScrew.custom({
      size: spec.size, diameter: spec.diameter, pitch: 0.35, headDiameter: spec.headDiameter,
      headHeight: spec.headHeight,
      socketSize: spec.socketSize, socketDepth: spec.socketDepth, threadLength: spec.threadLength,
      tapDrill: spec.tapDrill,
      clearanceFine: spec.clearanceFine, clearanceMedium: spec.clearanceMedium, clearanceCoarse: spec.clearanceCoarse,
      counterboreDiameter: spec.counterboreDiameter, counterboreDepth: spec.counterboreDepth
    }, 10);
    check(MotorMountChecks.check(direct(fine, false)).items.exists(item -> item.code == "mount.thread"),
      "Same diameter with incompatible pitch accepted");
    function reject(before:String, after:String, id:String, code:String):Void {
      final issues:Array<ComponentDiagnostic> = [];
      check(RecipeDocument.load(binding, source.replace(before, after), issues).isErr()
        && issues.exists(issue -> issue.id == id && issue.code == code), "Missing " + code + " on " + id);
    }
    reject('parentConnector = "mountFace"', 'parentConnector = "shaftTip"', "d1", "mount.connector");
    reject('childConnector = "head"', 'childConnector = "tip"', "d2", "mount.seat");
    reject('parentConnector = "bolt2"', 'parentConnector = "bolt1"', "d3", "mount.occupied");
    reject("motor.id_c1.model", '"23HS22-2804S"', "d1", "mount.pattern");
    final issues:Array<ComponentDiagnostic> = [];
    check(initial.edit("a1", ["model" => Text("23HS22-2804S")], issues).isErr() && issues.length == 4,
      "A drilled flange accepted direct screw fastening");
    for (id in ["c3", "c4", "c5", "c6"]) {
      check(issues.exists(i -> i.id == id && i.code == "mount.untapped"),
        "Lost screw diagnostic " + id);
    }
    check(initial.edit("a1", ["model" => Text("17HS08-1004S")]).isOk(), "Compatible catalog change rejected");
    println("Motor mount connector, pattern, thread, engagement and tip clearance checks passed");
  }
}
