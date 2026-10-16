class CabinetPhysicalScrewdrivingTests {
  public static function main():Void {
    var args=Sys.args(),noSlip=args.length>1 ? Std.parseInt(args[1]) : 8;
    if (noSlip==null) throw "NoSlip comparison iterations must be an integer";
    CabinetScrewdrivingTests.run(args.length==0 ? "build/physical-evaluation.json" : args[0],true,noSlip,args.length>2 ? Std.parseFloat(args[2]) : 0.002,args.length>3 ? args[3] : "auto");
  }
}
