class CabinetPhysicalScrewdrivingTests {
  public static function main():Void {
    var args=Sys.args(),noSlip=args.length>1 ? Std.parseInt(args[1]) : 8;
    if (noSlip==null) throw "NoSlip comparison iterations must be an integer";
    if (args.length>5) throw "Usage: cabinet-physical [report [noslip [timestep [jacobian [physics-substeps]]]]]";
    var substeps=args.length>4 ? Std.parseInt(args[4]) : 8;
    if (substeps==null) throw "Physics substep floor must be an integer";
    if (args.length>4 && Std.string(substeps)!=args[4]) throw "Physics substep floor must be an integer";
    CabinetScrewdrivingTests.run(args.length==0 ? "build/physical-evaluation.json" : args[0],true,noSlip,args.length>2 ? Std.parseFloat(args[2]) : 0.002,args.length>3 ? args[3] : "auto",substeps);
  }
}
