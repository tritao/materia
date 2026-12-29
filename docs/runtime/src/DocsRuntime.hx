import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDiagnostic;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.StepperDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.model.TorqueSpeedCurve;
import materia.robot.model.Transmission;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ToolpathOp;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

typedef DiagnosticJson = {severity:String, code:String, line:Int, column:Int, message:String};
typedef MoveJson = {kind:String, line:Int, points:Array<Array<Float>>};
typedef BeltJson = {teeth:Int, velocity:Float, acceleration:Float};

/**
 * The docs site's live runtime: real kits (CncKit, ToolpathKit, RobotKit's robot model) compiled to Wasm GC, called from widgets on the concept pages.
 *
 * Exports take scalars only, so a page sends text one character code at a time with `docs_char`, then calls
 * an operation; the operation prints one JSON line with the result, which the page's print hook receives.
 */
class DocsRuntime {
  @:processWide("single-threaded Wasm GC docs runtime input buffer accumulated across @:expose calls")
  static var input = new StringBuilder();

  static function main() {}

  /** Appends one character code to the pending input. */
  @:expose("docs_char") static function char(code:Int):Void input.appendChar(code);

  /**
   * Compiles the pending input as LinuxCNC G-code with CncKit and prints the result: every diagnostic with
   * its line and column, and every move as a polyline in millimetres, tagged with its kind and source line.
   * Returns the number of errors.
   */
  @:expose("docs_gcode") static function gcode():Int {
    var source = input.toString();
    input = new StringBuilder();
    var result = CncCompiler.compileDetailed(source, new CncController());
    var errors = 0;
    var diagnostics:Array<JsonValue> = [];
    for (diagnostic in result.diagnostics) {
      if (diagnostic.severity == Error) errors++;
      diagnostics.push(Object(JsonObject.of([
        new JsonField("severity", Text(diagnostic.severity == Error ? "error" : "warning")),
        new JsonField("code", Text(diagnostic.code)),
        new JsonField("line", Integer(Int64.ofInt(diagnostic.span.line))),
        new JsonField("column", Integer(Int64.ofInt(diagnostic.span.column))),
        new JsonField("message", Text(diagnostic.message))
      ])));
    }
    var moves:Array<JsonValue> = [];
    for (op in result.program.ops) {
      if (op is Move(kind, geometry, _, _, provenance)) {
        moves.push(Object(JsonObject.of([
          new JsonField("kind", Text('$kind'.toLowerCase())),
          new JsonField("line", Integer(Int64.ofInt(provenance.line))),
          new JsonField("points",
            List([for (p in polyline(geometry)) List([for (c in p) Number(c)])]))
        ])));
      }
    }
    println(Json.print(Object(JsonObject.of([
      new JsonField("diagnostics", List(diagnostics)),
      new JsonField("moves", List(moves))
    ]))));
    return errors;
  }

  /**
   * Derives a belt-driven axis's limits with RobotKit's `RobotModel.coupledLimits`, for every pulley from 12 to 60
   * teeth (GT2, 2 mm pitch), and prints them: the carriage of `mass` kg rides a belt on a pulley driven directly by
   * a stepper with `holding` N m up to `corner` rad/s, falling as 1 / speed beyond it. Returns the number of rows.
   */
  @:expose("docs_belt") static function belt(mass:Float, holding:Float, corner:Float):Int {
    var rows:Array<JsonValue> = [];
    var teeth = 12;
    while (teeth <= 60) {
      var limits = beltAxis(teeth, mass, holding, corner).coupledLimits("carriage", new SteadyLoads());
      rows.push(Object(JsonObject.of([
        new JsonField("teeth", Integer(Int64.ofInt(teeth))),
        new JsonField("velocity", Number(limits.requireVelocity())),
        new JsonField("acceleration", Number(limits.requireAcceleration()))
      ])));
      teeth += 2;
    }
    println(Json.print(Object(JsonObject.of([new JsonField("rows", List(rows))]))));
    return rows.length;
  }

  static function beltAxis(teeth:Int, mass:Float, holding:Float, corner:Float):RobotModel {
    var model = new RobotModel("belt-axis");
    var frame = model.addLink(new Link("frame"));
    var carriage = model.addLink(new Link("carriage"));
    var rotor = model.addLink(new Link("pulley"));
    carriage.mass = mass;
    rotor.mass = 0.05;
    rotor.centerOfMass = [0.0, 0.0, 0.0];
    rotor.inertiaTensor = [1e-6, 0.0, 0.0, 0.0, 1e-6, 0.0, 0.0, 0.0, 1e-6];
    var slide = model.addJoint(new Joint("carriage", JointType.Prismatic, frame, carriage));
    // A horizontal axis: joints default to +Z, which would lift the carriage against gravity.
    slide.axis = [1.0, 0.0, 0.0];
    slide.limits = new JointLimits(0.0, 1.0);
    var shaft = model.addJoint(new Joint("pulley", JointType.Continuous, frame, rotor));
    shaft.limits = new JointLimits(-1e9, 1e9);
    // The pulley turns once per pitch length of belt: 2 pi rad per teeth x 2 mm.
    var coupling = new JointCoupling("belt", "carriage", "pulley", 2 * Math.PI / (teeth * 0.002), 0.0);
    coupling.efficiency = 0.97;
    model.addCoupling(coupling);
    var motor = new Actuator("motor", holding, corner * 4, Transmission.SimpleTransmission("pulley", 1.0, 0.0));
    motor.drive = new StepperDrive(200.0,
      5e-6,
      holding,
      new TorqueSpeedCurve([0.0, corner, corner * 2, corner * 4], [holding, holding, holding / 2, holding / 4]));
    model.addActuator(motor);
    return model;
  }

  /** A move as points in millimetres; arcs and helices are sampled every 5 degrees, via ToolpathKit's own geometry. */
  static function polyline(geometry:PathGeometry):Array<Array<Float>> {
    var sweep = switch geometry {
      case Line(_, _):
        0.0;
      case Arc(_, _, _, sweepAngle) | Circular(_, _, _, sweepAngle, _, _):
        sweepAngle;
      case Ruled(_, _):
        throw "DocsRuntime does not preview ruled wire paths";
    };
    var steps = sweep == 0 ? 1 : Math.max(2, Math.ceil(Math.abs(sweep) / (Math.PI / 36))).toInt();
    var length = GeometryTools.length(geometry);
    var points:Array<Array<Float>> = [];
    for (i in 0...steps + 1) {
      var p = GeometryTools.pointAt(geometry, length * i / steps);
      points.push([round(p.x * 1000), round(p.y * 1000), round(p.z * 1000)]);
    }
    return points;
  }

  static function round(value:Float):Float return value.roundTo(3);
}
