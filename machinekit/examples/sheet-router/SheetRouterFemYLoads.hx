import machinekit.sizing.LinearDriveSizing;
import machinekit.sizing.LinearDriveSizing.LinearDriveInput;
import machinekit.sizing.RackDriveSizing;
import machinekit.transmission.HelicalPinion;
import machinekit.transmission.PreloadedPinionMount;
import machinekit.transmission.HelicalRack;
import machinekit.motion.PlanetaryReducer;
import machinekit.motion.ServoMotor;

import std.json.JsonObject;
import std.json.JsonValue;

/** Feed eccentric FE branch reactions back through the same SR4 drive/tooth screen. */
class SheetRouterFemYLoads {
  static function number(obj:JsonObject, key:String):Float return switch obj.field(key) {
    case Integer(v): std.Int64.toFloat(v);
    case Number(v): v;
    case _: throw 'Missing numeric field "$key" in y-loads.json';
  }
  public static function main():Void {
    var folder = std.process.Environment.variable("SHEET_ROUTER_FEM_OUTPUT");
    if (folder == null) folder = "build/sheet-router-sr6";
    var loads:Array<JsonObject> =
      switch cadkit.parametric.DocumentCodec.parseJsonValue(std.fs.Files.readText(folder + "/y-loads.json").unwrap()) {
        case List(items): [for (item in items) {
            var obj = item.asObject();
            if (obj == null) throw "Expected object entry in y-loads.json";
            obj;
          }];
        case _: throw "Expected array in y-loads.json";
      };
    var output:Array<JsonValue> = [];
    for (length in [2600.0, 3150.0]) {
      var worst:Null<JsonObject> = null;
      for (row in loads) if (number(row, "workY") == length
        && (worst == null || number(row, "reservedPeakForceN") > number(worst, "reservedPeakForceN"))) worst = row;
      if (worst == null) throw "Missing FE Y branch reactions";
      var machine = new SheetRouter(new SheetRouterSpec(length));
      var baseline = SheetRouterSizing.report(machine, "y");
      var src = baseline.input;
      var input:LinearDriveInput = {
        massKg: number(worst, "effectiveMassKg"),
        motors: 1,
        metresPerRadian: src.metresPerRadian,
        efficiency: src.efficiency,
        rotaryInertiaKgM2: src.rotaryInertiaKgM2,
        acceleration: src.acceleration,
        velocity: src.velocity,
        strokeM: src.strokeM,
        cuttingForceN: src.cuttingForceN,
        dragForceN: src.dragForceN,
        gravityForceN: src.gravityForceN,
        rotaryDragNm: src.rotaryDragNm,
        reserve: src.reserve
      };
      input.cuttingForceN = number(worst, "cuttingForceN");
      input.dragForceN = 15;
      var motor:ServoMotor = cast machine.component("motorYLeft");
      var demand = LinearDriveSizing.demand(input, motor.rating);
      var pinion:HelicalPinion = cast machine.component("pinionYLeft");
      var preload:PreloadedPinionMount = cast machine.component("pinionYLeftPreload");
      var tooth = RackDriveSizing.strength(pinion, demand.peakForcePerMotorN * input.reserve, 1.5, preload.preload());
      var failures = demand.failures.copy();
      if (!preload.resists(tooth.separatingN)) failures.push("preload: eccentric separating force at reserved peak");
      var reducer:PlanetaryReducer = cast machine.component("pinionYLeftReducer");
      var radius = pinion.pitchDiameter() / 2000;
      var rack:HelicalRack = machinekit.transmission.RackGeometry.nominalHelical(machine.component("rackYLeft"));
      var rotary:Float = cast baseline.rotatingOutputInertiaKgM2;
      var outputPeak = demand.peakForcePerMotorN * radius / rack.n("efficiency") + rotary * input.acceleration / radius;
      var outputRated = (input.cuttingForceN + input.dragForceN) * radius / rack.n("efficiency");
      var radial = tooth.radialBearingN + preload.preload() * input.reserve;
      if (outputPeak * input.reserve
        > reducer.n("peakOutputTorque")) failures.push("reducer: eccentric peak output torque");
      if (outputRated * input.reserve
        > reducer.n("ratedOutputTorque")) failures.push("reducer: eccentric rated output torque");
      if (tooth.axialN > reducer.n("axialLoad")) failures.push("reducer: eccentric axial load");
      if (radial > reducer.n("radialLoad")) failures.push("reducer: eccentric radial load including preload");
      if (rack.n("faceWidth") < pinion.n("faceWidth")) throw "Tooth screen requires full engaged face width";
      var catalogue = SheetRouterRackRating.check(pinion,
        rack,
        demand.peakForcePerMotorN * input.reserve,
        tooth.flankNormalN);
      if (!(cast catalogue.passes:Bool))
        failures.push("rack: manufacturer feed-force rating including preload and mounting derating");
      output.push(JsonValue.Object(JsonObject.of([
        new std.json.JsonField("workY", JsonValue.Number(length)),
        new std.json.JsonField("reducer", cadkit.parametric.DocumentCodec.toJsonValue({
          peakOutputNm: outputPeak,
          ratedOutputNm: outputRated,
          radialN: radial,
          axialN: tooth.axialN
        })),
        new std.json.JsonField("catalogueRack", cadkit.parametric.DocumentCodec.toJsonValue(catalogue)),
        new std.json.JsonField("source", JsonValue.Object(worst)),
        new std.json.JsonField("input", cadkit.parametric.DocumentCodec.toJsonValue(input)),
        new std.json.JsonField("demand", cadkit.parametric.DocumentCodec.toJsonValue(demand)),
        new std.json.JsonField("tooth", cadkit.parametric.DocumentCodec.toJsonValue(tooth)),
        new std.json.JsonField("preloadN", JsonValue.Number(preload.preload())),
        new std.json.JsonField("failures", cadkit.parametric.DocumentCodec.toJsonValue(failures))
      ])));
      println("SR5 eccentric Y=" + length + " reserved force=" + demand.peakForcePerMotorN
        * input.reserve + " N; contact=" + tooth.contactMPa + " MPa; failures="
        + materia.project.CanonicalJson.write(failures));
    }
    std.fs.Files.writeText(folder + "/eccentric-drives.json",
      std.json.Json.print(JsonValue.Object(JsonObject.of([
        new std.json.JsonField("basis",
          JsonValue.Text("FE 300 N vector norm and 3 m/s2 Y inertia; 15 N drag per side; SR4 1.5 reserve and tooth load factor")),
        new std.json.JsonField("variants", JsonValue.List(output))
      ])),
      "  ") + "\n").unwrap();
  }
}
