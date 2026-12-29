function main():Void {
  final args = std.process.Environment.arguments();
  final housing = args.remove("--housing-cuts");
  final source = args.length == 0 ? Embed.text("../kitchen.hxon") : std.fs.Files.readText(args[0]).unwrap();
  final building = materia.arch.Plan.load(source).unwrap().building;
  if (housing) {
    final fit = materia.building.HousingFitout(building);
    println("fixture,part,material,length_mm,width_mm,thickness_mm");
    for (f in fit.fixtures) {
      if (f.standard()) {
        for (p in materia.cabinetry.BaseCabinets.standardParts(f.bounds.id, f.label))
          println('${f.bounds.id},${p.component.id},${p.material},${p.length},${p.width},${p.thickness}');
      }
    }
    return;
  }
  print(materia.cabinetry.BaseCabinets.cutList(building));
}
