package materia.bim.ifc;

import materia.arch.Plan;
import materia.bim.geometry.LiveModel;
import materia.framing.authoring.FramingAuthoring;
import materia.mep.MepAuthoring;
import std.document.DocumentVariant;
import std.fs.Files;
import std.process.Environment;

function save(path:String, text:String):Void
  switch Files.writeAtomicText(path, text) {
    case Ok(_):
    case Err(error): throw Exception('Could not write $path: ${error.describe()}');
  }

function main():Void {
  final args = Environment.arguments();
  if (args.length > 0 && args[0] == "--solid-clashes") {
    final code = SolidClashCli.run(args.slice(1));
    if (code != 0) Environment.exit(code);
    return;
  }
  final fabrication = args.length > 0 && args[0] == "--fabrication";
  final audit = args.length > 0 && args[0] == "--audit";
  if (fabrication || audit) args.shift();
  if (args.length != 2 || !args[0].endsWith(".hxon")
    || !args[1].endsWith(if (fabrication) ".zip" else if (audit) ".csv" else ".ifc")) {
    throw Exception("Expected building.hxon output.ifc, --audit building.hxon report.csv, --fabrication building.hxon issue.zip or --solid-clashes building.hxon [--csv]");
  }
  final source = switch DocumentVariant.open(args[0]) {
    case Ok(text): text;
    case Err(error): throw Exception(error);
  };
  final plan = switch Plan.load(source, FramingAuthoring.extension(), MepAuthoring.extensions()) {
    case Ok(loaded): loaded;
    case Err(error): throw Exception('${args[0]}: $error');
  };
  if (audit) {
    final report = materia.framing.ConnectionAudit(materia.framing.ResolvedFraming(plan.building));
    save(args[1], report.csv());
    println(report.summary());
    return;
  }
  final live = LiveModel(plan.building);
  defer live.close();
  if (fabrication) FabricationIssue.write(live, args[1]);
  else save(args[1], BuildingIfc.encode(live));
}
