import machinekit.assembly.Adr006Bom;
import machinekit.assembly.BomDocument;
import machinekit.assembly.MachineAssembly;
import materia.project.FileAccess;

private class BomExample {
  public final name:String;
  public final create:Void->MachineAssembly;
  public function new(name:String, create:Void->MachineAssembly) {
    this.name = name;
    this.create = create;
  }
}

private typedef Adr006BomExample = {
  final name:String;
  final assemblyPath:String;
}

/** Builds a named example without running its preview or interference checks. */
class BomExport {
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length == 1 && args[0] == "--occurrence-names") {
      OccurrenceNamesAudit.main();
      return;
    }
    if (args.length == 5 && args[0] == "--adr006") {
      var document = exportAdr006Document(args[1], args[2], args[3]);
      FileAccess.writeText(args[4],
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(document), "  ") + "\n");
      return;
    }
    if (args.length != 4) throw "Expected machine, source commit, generation time and output path";
    var document = exportDocument(args[0], args[1], args[2]);
    FileAccess.writeText(args[3],
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(document), "  ") + "\n");
  }

  /** Builds a schema-v1 BOM document for either an ADR-006-only machine or a legacy generator example. */
  public static function exportDocument(name:String, sourceCommit:String, generatedAt:String):BomDocument {
    var adrPath = adr006Path(name);
    if (adrPath != null) return exportAdr006FromPath(name, adrPath, sourceCommit, generatedAt);
    var machine = build(name);
    var releasePath = "manufacturing/machinekit/examples/" + name + "/releases.json";
    var releases = std.fs.Files.metadata(releasePath).isOk()
      ? machinekit.component.BomReleases.parse(FileAccess.readText(releasePath)) : null;
    return machine.bomDocument(name, sourceCommit, generatedAt, releases);
  }

  /** Builds a schema-v1 BOM document explicitly from `machines/<name>/<name>.assembly.hxon`. */
  public static function exportAdr006Document(name:String, sourceCommit:String, generatedAt:String):BomDocument {
    for (example in allAdr006Examples()) {
      if (example.name == name) return exportAdr006FromPath(name, example.assemblyPath, sourceCommit, generatedAt);
    }
    throw 'Unknown ADR-006 machine "$name"';
  }

  static function exportAdr006FromPath(name:String, assemblyPath:String, sourceCommit:String,
      generatedAt:String):BomDocument {
    var releasePath = "machines/" + name + "/releases.json";
    var releases = std.fs.Files.metadata(releasePath).isOk()
      ? machinekit.component.BomReleases.parse(FileAccess.readText(releasePath)) : null;
    return Adr006Bom.fromAssemblyFile(name, assemblyPath, sourceCommit, generatedAt, releases);
  }

  /** Legacy `MachineAssembly` names supported by `build()` and `OccurrenceNamesAudit`. */
  public static function names():Array<String> return [for (example in examples()) example.name];

  /** ADR-006-only machine names routed directly through `exportDocument()`. */
  public static function adr006Names():Array<String> return [for (example in adr006Examples()) example.name];

  /** All 20 ADR-006 document-backed machine names under `machines/`. */
  public static function allAdr006Names():Array<String> return [for (example in allAdr006Examples()) example.name];

  public static function adr006Path(name:String):Null<String> {
    for (example in adr006Examples()) if (example.name == name) return example.assemblyPath;
    return null;
  }

  public static function build(name:String):MachineAssembly {
    for (example in examples()) if (example.name == name) return example.create();
    throw 'Unknown example machine "$name"';
  }

  static function adr006Examples():Array<Adr006BomExample> return [
    {name: "cabinet-assembly", assemblyPath: "machines/cabinet-assembly/cabinet-assembly.assembly.hxon"},
    {name: "corexy", assemblyPath: "machines/corexy/corexy.assembly.hxon"},
    {name: "foam-cutter", assemblyPath: "machines/foam-cutter/foam-cutter.assembly.hxon"},
    {name: "printer", assemblyPath: "machines/printer/printer.assembly.hxon"},
    {name: "xyz-stage", assemblyPath: "machines/xyz-stage/xyz-stage.assembly.hxon"}
  ];

  static function allAdr006Examples():Array<Adr006BomExample> return [
    {name: "bench-mill", assemblyPath: "machines/bench-mill/bench-mill.assembly.hxon"},
    {name: "cabinet-assembly", assemblyPath: "machines/cabinet-assembly/cabinet-assembly.assembly.hxon"},
    {name: "cnc-router", assemblyPath: "machines/cnc-router/cnc-router.assembly.hxon"},
    {name: "cobot-arm", assemblyPath: "machines/cobot-arm/cobot-arm.assembly.hxon"},
    {name: "corexy", assemblyPath: "machines/corexy/corexy.assembly.hxon"},
    {name: "foam-cutter", assemblyPath: "machines/foam-cutter/foam-cutter.assembly.hxon"},
    {name: "gantry-picker", assemblyPath: "machines/gantry-picker/gantry-picker.assembly.hxon"},
    {name: "gantry-welder", assemblyPath: "machines/gantry-welder/gantry-welder.assembly.hxon"},
    {name: "machine-tending", assemblyPath: "machines/machine-tending/machine-tending.assembly.hxon"},
    {name: "mobile-base", assemblyPath: "machines/mobile-base/mobile-base.assembly.hxon"},
    {name: "overhead-arm", assemblyPath: "machines/overhead-arm/overhead-arm.assembly.hxon"},
    {name: "picking-station", assemblyPath: "machines/picking-station/picking-station.assembly.hxon"},
    {name: "press-brake", assemblyPath: "machines/press-brake/press-brake.assembly.hxon"},
    {name: "printer", assemblyPath: "machines/printer/printer.assembly.hxon"},
    {name: "robot-arm", assemblyPath: "machines/robot-arm/robot-arm.assembly.hxon"},
    {name: "robot-screwdriver", assemblyPath: "machines/robot-screwdriver/robot-screwdriver.assembly.hxon"},
    {name: "robot-welder", assemblyPath: "machines/robot-welder/robot-welder.assembly.hxon"},
    {name: "sheet-router", assemblyPath: "machines/sheet-router/sheet-router.assembly.hxon"},
    {name: "track-arm", assemblyPath: "machines/track-arm/track-arm.assembly.hxon"},
    {name: "xyz-stage", assemblyPath: "machines/xyz-stage/xyz-stage.assembly.hxon"}
  ];

  // Created on demand, so factories never initialise another class's statics at load time.
  static function examples():Array<BomExample> return [
    new BomExample("bench-mill", () -> new BenchMill()),
    new BomExample("enclosed-bench-mill", () -> new EnclosedBenchMill()),
    new BomExample("cnc-router", () -> new CncRouter()),
    new BomExample("sheet-router", () -> new SheetRouter()),
    new BomExample("robot-welder", () -> new WeldingCell()),
    new BomExample("mobile-welder", () -> new MobileWelderCell()),
    new BomExample("robot-arm", () -> new RobotArm()),
    new BomExample("mobile-base", () -> new MobileBase()),
    new BomExample("mobile-base-cell", () -> new MobileBaseCell()),
    new BomExample("gantry-picker", () -> new GantryPicker()),
    new BomExample("gantry-welder", () -> new GantryWelder()),
    new BomExample("track-arm", () -> new TrackWelder()),
    new BomExample("overhead-arm", () -> new OverheadArm()),
    new BomExample("machine-tending", () -> new TendingControllers()),
    new BomExample("linear-stage", () -> LinearStage.axis()),
    new BomExample("cobot-arm", () -> new machinekit.robotics.CobotArm(machinekit.robotics.CobotClass.Reach850)),
    new BomExample("picking-station", pickingStation),
    new BomExample("corexy-plotter", () -> new CoreXyPlotter()),
    new BomExample("corexy-printer", () -> new CoreXyPrinter()),
    new BomExample("press-brake", () -> new PressBrake()),
    new BomExample("flexspline-hobber", () -> new FlexsplineHobber()),
    new BomExample("robot-screwdriver", () -> new ScrewdrivingCell())
  ];

  static function pickingStation():MachineAssembly {
    return new pickingstation.PickingStation().assembly();
  }
}
