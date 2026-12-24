import archkit.Plan;
import bimkit.geometry.LiveModel;
import projectkit.authoring.DocumentVariant;
import std.fs.Files;
import std.process.Environment;

function save(path:String, text:String):Void
  switch Files.writeAtomicText(path, text) {
    case Ok(_):
    case Err(error): throw new Exception('Could not write $path: ${error.describe()}');
  }

function main():Void {
  final args = Environment.arguments();
  final fabrication = args[0] == "--fabrication";
  final audit = args[0] == "--audit";
  if (fabrication || audit) args.shift();
  if (args.length != 2 || !args[0].endsWith(".hxon")
    || !args[1].endsWith(fabrication ? ".zip" : audit ? ".csv" : ".ifc"))
    throw new Exception("Expected building.hxon output.ifc, --audit building.hxon report.csv or --fabrication building.hxon issue.zip");
  final source = switch DocumentVariant.open(args[0]) {
    case Ok(text): text;
    case Err(error): throw new Exception(error);
  };
  final plan = switch Plan.load(source) {
    case Ok(loaded): loaded;
    case Err(error): throw new Exception('${args[0]}: $error');
  };
  if (audit) {
    final report = new framingkit.ConnectionAudit(new framingkit.ResolvedFraming(plan.building));
    save(args[1], report.csv());
    println(report.summary());
    return;
  }
  final live = new LiveModel(plan.building);
  defer live.close();
  if (fabrication) FabricationIssue.write(live, args[1]);
  else save(args[1], BuildingIfc.encode(live));
}
