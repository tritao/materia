function main():Void {
  final args = std.process.Environment.arguments();
  final housing = args.remove("--housing-cuts");
  final source = args.length == 0 ? Embed.text("../kitchen.hxon") : std.fs.Files.readText(args[0]).unwrap();
  final building = archkit.Plan.load(source).unwrap().building;
  if (housing) {
    final fit = new deliverykit.HousingFitout(building);
    println("fixture,part,material,length_mm,width_mm,thickness_mm");
    for (f in fit.fixtures) {
      if (f.standard()) {
        for (p in cabinetrykit.BaseCabinets.standardParts(f.bounds.id, f.label))
          println('${f.bounds.id},${p.component.id},${p.material},${p.length},${p.width},${p.thickness}');
      }
    }
    return;
  }
  print(cabinetrykit.BaseCabinets.cutList(building));
}
