import materia.arch.Plan;
import materia.arch.Preview;
import std.fs.Files;
import std.io.Stdio;
import std.process.Environment;

function run(args:Array<String>):Result<Void, String> {
  final batch = args.length >= 2 && args[1].endsWith(".zip");
  if ((!batch && args.length > 3) || (args.length > 0 && !args[0].endsWith(".hxon"))
    || (!batch && args.length >= 2 && !args[1].endsWith(".svg") && !args[1].endsWith(".pdf"))) {
    return Err("Usage: materia-arch-examples [building.hxon [output.svg|output.pdf [sheet-id] | output.zip [sheet-id ...]]]");
  }
  var source = Embed.text("../house.hxon");
  if (args.length > 0) {
    switch Files.readText(args[0]) {
      case Ok(text): source = text;
      case Err(error): return Err('Cannot read ${args[0]}: $error');
    }
  }
  final plan = try Plan.load(source);
  println('${plan.label}: ${plan.areaM2()} m²');
  for (level in plan.levels) {
    println('${level.label} at ${level.elevation} mm: ${level.spaces.length} spaces, ${level.areaM2()} m², ${level.boundaryMetres(false)} m exposed, ${level.boundaryMetres(true)} m shared');
  }
  if (batch) {
    final ids = args.length > 2 ? args.slice(2) : [for (s in plan.binding.value.sheet) s.header.id ?? ""];
    try materia.arch.SheetExport.review(plan, null, ids).write(args[1]);
    println('Wrote ${args[1]}');
  } else if (args.length >= 2 && args[1].endsWith(".pdf")) {
    try materia.arch.SheetExport.pdf(plan, args.length == 3 ? args[2] : null, args[1]);
    println('Wrote ${args[1]}');
  } else if (args.length >= 2) {
    final svg = args.length == 3
      ? (try materia.drawing.SheetSvg.render(try materia.arch.Sheets.compose(plan, args[2]))) : Preview.svg(plan);
    switch Files.writeAtomicText(args[1], svg) {
      case Ok(): println('Wrote ${args[1]}');
      case Err(error): return Err('Cannot write ${args[1]}: $error');
    }
  }
  if (args.length == 0) {
    final wider = try plan.setLength("a1", "width", 6500);
    println('Living width 6 m -> 6.5 m: ${wider.areaM2()} m²');
    println('Recomputed: ${wider.binding.model.evaluatedKeys().join(", ")}');
  }
  return Ok();
}

function main():Void {
  if (run(Environment.arguments()) is Err(message)) {
    _ = Stdio.stderr().writeText(message + "\n");
    _ = Stdio.stderr().flush();
    Environment.exit(1);
  }
}
