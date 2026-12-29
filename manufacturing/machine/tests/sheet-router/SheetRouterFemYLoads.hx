import materia.machine.motion.LinearDriveSizing;
import materia.machine.motion.PlanetaryReducer;
import materia.machine.motion.RackDriveSizing;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.transmission.HelicalPinion;
import materia.machine.motion.transmission.HelicalRack;
import materia.machine.motion.transmission.PreloadedPinionMount;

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
    final loads:Array<JsonObject> =
      switch materia.cad.parametric.DocumentCodec
      .parseJsonValue(std.fs.Files.readText(folder + "/y-loads.json").unwrap()) {
        case List(items): [for (item in items) {
            final obj = item.asObject();
            if (obj == null) throw "Expected object entry in y-loads.json";
            obj;
          }];
        case _: throw "Expected array in y-loads.json";
      };
    final output:Array<JsonValue> = [];
    for (length in [2600.0, 3150.0]) {
      var worst:Null<JsonObject> = null;
      for (row in loads) {
        if (number(row, "workY") == length
          && (worst == null || number(row, "reservedPeakForceN") > number(worst, "reservedPeakForceN"))) {
          worst = row;
        }
      }
      if (worst == null) throw "Missing FE Y branch reactions";
      final machine = SheetRouter(SheetRouterSpec(length));
      final baseline = SheetRouterSizing.report(machine, "y");
      final input = baseline.input with {
        massKg: number(worst, "effectiveMassKg"),
        motors: 1,
        cuttingForceN: number(worst, "cuttingForceN"),
        dragForceN: 15
      };
      final motor = cast(machine.component("motorYLeft"), ServoMotor);
      final demand = LinearDriveSizing.demand(input, motor.rating);
      final pinion = cast(machine.component("pinionYLeft"), HelicalPinion);
      final preload = cast(machine.component("pinionYLeftPreload"), PreloadedPinionMount);
      final tooth = RackDriveSizing.strength(pinion, demand.peakForcePerMotorN * input.reserve, 1.5, preload.preload());
      final failures = demand.failures.copy();
      if (!preload.resists(tooth.separatingN)) failures.push("preload: eccentric separating force at reserved peak");
      final reducer = cast(machine.component("pinionYLeftReducer"), PlanetaryReducer);
      final radius = pinion.pitchDiameter() / 2000;
      final rack:HelicalRack =
        materia.machine.motion.transmission.RackGeometry.nominalHelical(machine.component("rackYLeft"));
      final rotary = baseline.rotatingOutputInertiaKgM2;
      final outputPeak = demand.peakForcePerMotorN * radius / rack.n("efficiency")
        + rotary * input.acceleration / radius;
      final outputRated = (input.cuttingForceN + input.dragForceN) * radius / rack.n("efficiency");
      final radial = tooth.radialBearingN + preload.preload() * input.reserve;
      if (outputPeak * input.reserve
        > reducer.n("peakOutputTorque")) {
        failures.push("reducer: eccentric peak output torque");
      }
      if (outputRated * input.reserve
        > reducer.n("ratedOutputTorque")) {
        failures.push("reducer: eccentric rated output torque");
      }
      if (tooth.axialN > reducer.n("axialLoad")) failures.push("reducer: eccentric axial load");
      if (radial > reducer.n("radialLoad")) failures.push("reducer: eccentric radial load including preload");
      if (rack.n("faceWidth") < pinion.n("faceWidth")) throw "Tooth screen requires full engaged face width";
      final catalogue = SheetRouterRackRating.check(pinion,
        rack,
        demand.peakForcePerMotorN * input.reserve,
        tooth.flankNormalN);
      if (!catalogue.passes)
        failures.push("rack: manufacturer feed-force rating including preload and mounting derating");
      output.push(JsonValue.Object(JsonObject.of([
        std.json.JsonField("workY", JsonValue.Number(length)),
        std.json.JsonField("reducer", materia.cad.parametric.DocumentCodec.toJsonValue({
          peakOutputNm: outputPeak,
          ratedOutputNm: outputRated,
          radialN: radial,
          axialN: tooth.axialN
        })),
        std.json.JsonField("catalogueRack", materia.cad.parametric.DocumentCodec.toJsonValue(catalogue)),
        std.json.JsonField("source", JsonValue.Object(worst)),
        std.json.JsonField("input", materia.cad.parametric.DocumentCodec.toJsonValue(input)),
        std.json.JsonField("demand", materia.cad.parametric.DocumentCodec.toJsonValue(demand)),
        std.json.JsonField("tooth", materia.cad.parametric.DocumentCodec.toJsonValue(tooth)),
        std.json.JsonField("preloadN", JsonValue.Number(preload.preload())),
        std.json.JsonField("failures", materia.cad.parametric.DocumentCodec.toJsonValue(failures))
      ])));
      println("SR5 eccentric Y=" + length + " reserved force=" + demand.peakForcePerMotorN
        * input.reserve + " N; contact=" + tooth.contactMPa + " MPa; failures="
        + materia.project.CanonicalJson.write(failures));
    }
    std.fs.Files.writeText(folder + "/eccentric-drives.json",
      std.json.Json.print(JsonValue.Object(JsonObject.of([
        std.json.JsonField("basis",
          JsonValue.Text("FE 300 N vector norm and 3 m/s2 Y inertia; 15 N drag per side; SR4 1.5 reserve and tooth load factor")),
        std.json.JsonField("variants", JsonValue.List(output))
      ])),
      "  ") + "\n").unwrap();
  }
}
