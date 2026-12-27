import machinekit.testing.AxisBuilderChecks;

/** Separate process per bed/check keeps native CAD within the router case cap. */
class RouterRackMountChecks {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    run(args.length == 0 ? "contracts" : args[0],
      args.length > 1 ? Float.parse(args[1].trim()).unwrapOr(Float.NaN) : 2600.0);
  }

  public static function run(mode:String = "contracts", bed:Float = 2600.0):Void {
    switch mode {
      case "contracts":
        AxisBuilderChecks.run();
        AssemblyIntegrityTests.run();
        RealRackMountTests.main();
      case "pivot":
        RadialPinionTests.main();
      case "fits":
        final machine = SheetRouter(SheetRouterSpec(3150));
        for (suffix in ["X", "YLeft", "YRight"]) {
          final a = "pinion" + suffix + "Reducer";
          final b = "pinion" + suffix + "OutputShaft";
          println(materia.project.CanonicalJson.write({
            a: a,
            b: b,
            designationA: machine.component(a).designation,
            designationB: machine.component(b).designation,
            relative: materia.assembly.AssemblyFrames.record(materia.assembly.AssemblyFrames
              .compose(materia.assembly.AssemblyFrames.inverse(machine.zeroPose(a)),
              machine.zeroPose(b))),
            parametersA: machine.component(a).values(),
            qualification: RackMountInterfaces.boundedMotionFit(machine, a, b)
          }));
        }
      case "zero", "travel", "service", "model":
        if (bed != 2600 && bed != 3150) throw "Choose bed 2600 or 3150";
        final machine = SheetRouter(SheetRouterSpec(bed));
        machine.check().throwIfErrors();
        if (mode == "model") {
          SheetRouterRackMountExport.write(machine,
            'build/router-mount-implementation/model-' + bed.toInt());
        }
        else if (mode == "zero") RackMountClearanceChecks.atZero(machine, bed);
        else if (mode == "service") RackMountServiceChecks.run(machine, bed);
        else RackMountTravelChecks.run(machine, bed);
      case _:
        throw "Unknown rack mount check: " + mode;
    }
  }
}
