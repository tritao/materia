function main():Void {
  final args = std.process.Environment.arguments();
  final source = args.length == 0 ? Embed.text("../kitchen.hxd") : std.fs.Files.readText(args[0]).unwrap();
  final building = archkit.Plan.load(source).unwrap().building;
  print(cabinetrykit.BaseCabinets.cutList(building));
}
