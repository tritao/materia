import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.motion.WireMotionContext;
import materia.toolpath.motion.WireProcessChecks;
import materia.toolpath.motion.WireProcessError;
import materia.toolpath.motion.WireProcessSettings;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.tool.ToolLibrary;

class WireProcessTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function setup(?stock:SetupStock, ?origin:Vec3):Setup return Setup("1",
    origin ?? p(0, 0, 0), stock ?? SetupStock({
      minX: 0,
      maxX: 0.2,
      minY: -0.2,
      maxY: 0.2,
      top: 0.2,
      bottom: 0,
      safeZ: 0.3
    }),
    WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), -0.2, 0.2));

  static function machine():MachineBinding {
    final wire = WireBinding(materia.motion.kinematics.WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0},
      {plane: 0.5, x0: 0.0, z0: 0.0}, -0.2, 0.2, 1, 0.05));
    wire.setProcess(WireProcessSettings(0.0004, 0.0006, 0.1));
    final value = MachineBinding.forWire("wire", wire, 0.1, ToolpathChannels(""));
    value.heaters.set("wire", materia.toolpath.motion.HeaterBinding(10, 70, 15));
    return value;
  }

  static function path(x0:Float, x1:Float, z:Float):PathGeometry
    return Ruled(Line(p(x0, -z, -0.2), p(x1, -z, -0.2)), Line(p(x0, -z, 0.2), p(x1, -z, 0.2)));

  static function inspect(ops:Array<ToolpathOp>, ?placed:Setup,
      ?binding:MachineBinding):Map<Int, WireMotionContext>
    return WireProcessChecks.inspect(ToolpathProgram(ops, ToolLibrary(), [placed ?? setup()]),
      binding ?? machine());

  static function ready(contexts:Map<Int, WireMotionContext>, index:Int):Bool {
    final context = contexts.get(index);
    if (context == null) throw "Missing preflight context";
    return context.ready;
  }

  static function reject(ops:Array<ToolpathOp>, code:String, ?placed:Setup, ?binding:MachineBinding):Void {
    var failure:Null<WireProcessError> = null;
    try inspect(ops, placed, binding) catch (error:WireProcessError) failure = error;
    check(failure != null, 'Expected $code');
    if (failure != null) check(failure.diagnostic.code == code, 'Expected $code, got ${failure.toString()}');
  }

  public static function run():Int {
    checks = 0;
    final source = Provenance(12, 3, 20);
    final cut = Move(Cut, path(-0.02, 0.22, 0.1), 0.01, 0, source);
    reject([cut], "WIRE_HEAT_OFF");
    check(!ready(inspect([Heat("wire", Power(25), false, Provenance.cam(0)), cut]), 1),
      "unsettled output is retained for actual compiled-time checking");
    check(inspect([Heat("wire", Power(25), true, Provenance.cam(0)), cut]).exists(1),
      "waiting power establishes output readiness");
    check(inspect([Heat("wire", Power(25), false, Provenance.cam(0)), Dwell(0.1, Provenance.cam(1)), cut]).exists(2),
      "explicit output settling dwell establishes readiness");
    final dwellContexts = inspect([Heat("wire", Power(25), false, Provenance.cam(0)), Dwell(0.1, source), cut]);
    final dwellContext = dwellContexts.get(1);
    if (dwellContext == null) throw "Missing dwell phase";
    check(dwellContext.dwell && !ready(dwellContexts, 1), "dwell carries the pre-dwell heat state and source");
    check(dwellContext.source == source && ready(dwellContexts, 2),
      "dwell readiness is credited only to following motion");
    check(!ready(inspect([Heat("wire", Power(25), false, Provenance.cam(0)), Dwell(0.09, Provenance.cam(1)), cut]), 2),
      "short dwell leaves an unsettled phase");
    check(!ready(inspect([
      Heat("wire", Power(25), true, Provenance.cam(0)),
      Heat("wire", Power(30), false, Provenance.cam(1)),
      cut
    ]), 2), "changed power invalidates preceding readiness");
    reject([Heat("wire", Power(25), true, Provenance.cam(0)), ProgramStop(Provenance.cam(1)), cut], "WIRE_HEAT_OFF");
    reject([Heat("wire", Power(25), true, Provenance.cam(0)), Move(Rapid, path(-0.02, 0.22, 0.1), 0, 0, source)],
      "WIRE_RAPID_STOCK");
    check(inspect([Move(Rapid, path(-0.02, 0.22, 0.25), 0, 0, source)]).exists(0), "cold traverse above stock passes");
    check(inspect([Move(Cut, path(-0.02, 0.22, 0.25), 0.01, 0, source)]).exists(0),
      "a feed move wholly outside foam does not demand heat");
    final blocked = setup(SetupStock({
      minX: 0,
      maxX: 0.2,
      minY: -0.2,
      maxY: 0.2,
      top: 0.2,
      bottom: 0,
      safeZ: 0.3,
      fixtures: [Fixture("clamp", 0.09, 0.11, -0.01, 0.01, 0.24, 0.26)]
    }));
    reject([Move(Rapid, path(-0.02, 0.22, 0.25), 0, 0, source)], "WIRE_FIXTURE", blocked);
    final shifted = setup(null, p(1, 0, 0));
    check(inspect([MachineMove(Rapid, path(-0.02, 0.22, 0.1), 0, 0, source)], shifted).exists(0),
      "G53 clearance omits the work origin but the block keeps its placement");
    reject([MachineMove(Rapid, path(0.98, 1.22, 0.1), 0, 0, source)], "WIRE_RAPID_STOCK", shifted);
    final k = materia.motion.kinematics.WireKinematics({plane: -0.5, x0: 0.0, z0: 0.0}, {plane: 0.5, x0: 0.0, z0: 0.0},
      -0.2, 0.2, 1, 0.001, "narrow-spring");
    final narrowWire = WireBinding(k);
    narrowWire.setProcess(WireProcessSettings(0.0004, 0.0006, 0.1));
    final narrow = MachineBinding.forWire("wire", narrowWire, 0.1, ToolpathChannels(""));
    narrow.heaters.set("wire", materia.toolpath.motion.HeaterBinding(10, 70, 15));
    final taper = Ruled(Line(p(-0.1, -0.25, -0.2), p(0.1, -0.25, -0.2)), Line(p(-0.1, -0.25, 0.2), p(0, -0.25, 0.2)));
    reject([Move(Cut, taper, 0.01, 0, source)], "WIRE_SPRING", null, narrow);
    final noProcess = MachineBinding.forWire("wire", WireBinding(k), 0.1, ToolpathChannels(""));
    reject([cut], "WIRE_PROCESS_MISSING", null, noProcess);
    final noStock = Setup("1", p(0, 0, 0), null, setup().wireFrame);
    reject([cut], "WIRE_STOCK_MISSING", noStock);
    final named = machine();
    final supply = named.heaters.get("wire");
    if (supply == null) throw "Wire fixture has no supply";
    named.heaters.remove("wire");
    named.heaters.set("cut-power", supply);
    check(ready(inspect([Heat("cut-power", Power(25), true, source), cut], null, named), 1),
      "the declared supply name carries its power and readiness context");
    reject([Heat("wire", Power(25), true, source)], "WIRE_HEATER", null, named);
    reject([Heat("wire", Power(1000), true, source)], "WIRE_SUPPLY");
    try inspect([cut]) catch (error:WireProcessError)
      check(error.toString().contains("line 12 column 3"), "heat diagnostic retains G-code source");
    println('Wire process preflight tests passed ($checks assertions)');
    return checks;
  }
}
