package app.scripted;

import app.desktop.BuiltinWorkbenches;
import app.project.ScriptedScenes;
import app.project.ScriptedScenes.ScriptMaterialization;
import materia.robot.world.RobotWorld;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.ScriptOverrides;
import materia.machine.sim.ui.ScriptOwnership;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.sim.ui.TwoRobotSetupScript;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Headless evaluator/validator/instantiator for the same registered setups Materia opens. */
class Main {
  static function sensorsOf(setup:ScriptMaterialization):SensorConfiguration
    return (setup.sensors as? SensorConfiguration) ?? throw Exception("Scripted setup has no sensors");

  static function main():Int {
    BuiltinWorkbenches.install();
    final args = std.process.Environment.arguments();
    final verify = args.contains("--verify");
    var reference = TwoRobotSetupScript.REFERENCE;
    for (arg in args) {
      if (arg != "--verify") reference = arg;
    }
    var ownership:Null<ScriptOwnership> = null;
    var world:Null<RobotWorld> = null;
    var simulation:Null<ApplicationSimulation> = null;
    try {
      ownership = ScriptOwnership(reference);
      var setup = ScriptedScenes.materialize(ownership);
      if (sensorsOf(setup).configuredRobotIds().length != 2 || setup.scene.records().length != 1 || setup.backend
        != ApplicationSimulation.MUJOCO) {
        throw "Scripted setup does not match the authoritative contract";
      }
      if (verify) {
        final lidar:materia.robot.model.Sensor = sensorsOf(setup).selected()
          ?? throw Exception("Scripted setup selects no sensor");
        final target = sensorsOf(setup).robotId + "/" + lidar.id;
        ownership.setOverridesEnabled(true);
        ownership.setOverride(target, "noiseStddev", "number", 0.03125);
        ownership.setOverride(target, "mount.position", "vector", [0.5, 0.0, 0.25]);
        ownership.setOverride("moving-obstacle", "dimensions", "vector", [1.0, 1.5, 2.0]);
        ownership.setOverride(ScriptOverrides.SIMULATION_TARGET, "timestep", "number", 0.02);
        setup.scene.dispose();
        setup.sensors.dispose();
        setup = ScriptedScenes.materialize(ownership);
        final overridden:materia.robot.model.Sensor = sensorsOf(setup).selected()
          ?? throw Exception("Scripted setup selects no sensor");
        final frame:materia.robot.model.Frame = overridden.frame
          ?? throw Exception("Overridden sensor has no mounting frame");
        if (overridden.noiseStddev != 0.03125 || frame.position[2] != 0.25 || setup.scene.records()[0].height != 1.5
          || setup.timestep != 0.02) {
          throw "Typed script overrides do not reproduce headlessly";
        }
      }
      world = RobotWorld();
      simulation = ApplicationSimulation(world, plugins: BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(setup.backend);
      simulation.setTimestep(setup.timestep);
      if (!simulation.rebuild(sensorsOf(setup), setup.scene)) {
        throw simulation.error ?? "Simulation rebuild failed";
      }
      println(Json.print(JsonValue.Object(JsonObject.of([
        JsonField("reference", JsonValue.Text(reference)),
        JsonField("version", JsonValue.Integer(Int64.ofInt(ownership.configurationVersion))),
        JsonField("robots",
          JsonValue.List([for (id in sensorsOf(setup).configuredRobotIds()) JsonValue.Text(id)])),
        JsonField("objects", JsonValue.Integer(Int64.ofInt(setup.scene.records().length))),
        JsonField("backend", JsonValue.Text(simulation.userBackendName())),
        JsonField("timestep", JsonValue.Number(simulation.timestep))
      ]))));
      setup.scene.dispose();
      setup.sensors.dispose();
      simulation.dispose();
      world.close();
      ownership.dispose();
      return 0;
    } catch (error:Exception) {
      simulation?.dispose();
      world?.close();
      ownership?.dispose();
      _ = std.io.Stdio.stderr().writeText("Scripted setup failed: " + '$error' + "\n");
      return 1;
    }
  }
}
