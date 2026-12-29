import materia.machine.component.AssumedCatalogComponent;
class SheetRouterElectricalExport {
  static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    final beds:Array<{bed:Float, channels:Array<{id:String, kind:String}>}> = [];
    for (bed in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(bed));
      final channels:Array<{id:String, kind:String}> = [];
      for (member in machine.components()) {
        if ((member.component is AssumedCatalogComponent)) {
          final io = cast(member.component, AssumedCatalogComponent).io();
          for (name in io.inputs) {
            channels.push({
              id: member.id + "." + name,
              kind: member.id == "setter" && name == "trigger" ? "fast-input" : "input"
            });
          }
          for (name in io.outputs) channels.push({id: member.id + "." + name, kind: "output"});
          for (name in io.analogOutputs) channels.push({id: member.id + "." + name, kind: "analog"});
        }
      }
      final definition = machine.definition();
      if (definition.switches != null) {
        for (contact in definition.switches) {
          channels.push({
            id: contact.id,
            kind: "fast-input"
          });
        }
      }
      channels.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      beds.push({bed: bed, channels: channels});
    }
    std.fs.Files.writeText(args[0],
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({beds: beds}), "  ") + "\n").unwrap();
  }
}
