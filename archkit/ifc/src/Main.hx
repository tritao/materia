import archkit.Plan;
import bimkit.geometry.LiveModel;
import std.fs.Files;
import std.process.Environment;

function main():Void {
  final args = Environment.arguments();
  final fabrication = args[0] == "--fabrication";
  final audit = args[0] == "--audit";
  if (fabrication || audit) args.shift();
  if (args.length != 2 || !args[0].endsWith(".hxd")
    || !args[1].endsWith(fabrication ? ".zip" : audit ? ".csv" : ".ifc"))
    throw new Exception("Expected building.hxd output.ifc, --audit building.hxd report.csv or --fabrication building.hxd issue.zip");
  final plan = Plan.load(Files.readText(args[0]).unwrap()).unwrap();
  if (audit) {
    final report = new framingkit.ConnectionAudit(new framingkit.ResolvedFraming(plan.building));
    Files.writeAtomicText(args[1], report.csv()).unwrap();
    println(report.summary());
    return;
  }
  final live = new LiveModel(plan.building);
  defer live.close();
  if (fabrication) FabricationIssue.write(live, args[1]);
  else Files.writeAtomicText(args[1], BuildingIfc.encode(live)).unwrap();
}
