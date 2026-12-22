function main():Void {
  final args = std.process.Environment.arguments();
  final machining = args.remove("--machining");
  final takeoff = args.remove("--takeoff");
  final source = args.length == 0 ? Embed.text("../wall.hxd") : std.fs.Files.readText(args[0]).unwrap();
  final building = archkit.Plan.load(source).unwrap().building;
  print(takeoff ? framingkit.WallSheathing.takeoff(building) : machining
    ? framingkit.SteelFraming.machiningSchedule(building) : framingkit.SteelFraming.cutList(building));
}
