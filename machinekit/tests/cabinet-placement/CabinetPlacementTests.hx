import app.ApplicationSimulation;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import robotkit.world.RobotWorld;
import materia.project.SceneArtifact;
import sys.FileSystem;
import haxe.Json;
import sys.io.File;
import AssemblyRecipe.AssemblyRun;

typedef PlacementTrial = {name:String, dx:Float, dy:Float, yaw:Float, fixtureDx:Float, fixtureDy:Float, miss:Bool};

/** Exercises the same mission and contact gripper used by the desktop editor. */
class CabinetPlacementTests {
	public static function main():Void {
		DrilledCollisionChecks.run();
		PlacementVerificationChecks.run();
		var trials:Array<PlacementTrial> = [{name: "nominal", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false}];
		var seed = 1337;
		function random():Float {seed = (seed * 1664525 + 1013904223) & 0x7fffffff; return seed / 2147483647.0 * 2 - 1;}
		for (i in 0...8) trials.push({name: 'seed-1337-$i', dx: random() * 0.8, dy: random() * 0.8, yaw: random() * 0.008,
			fixtureDx: random() * 2, fixtureDy: random() * 2, miss: false});
		trials.push({name: "mis-seated", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: true});
		var results:Array<Dynamic> = [];
		for (trial in trials) results.push(runTrial(trial));
		var args = Sys.args();
		File.saveContent(args.length > 0 ? args[0] : "build/evaluation.json", Json.stringify({version: 1, seed: 1337, backend: "MuJoCo",
			inputLengthUnit: "mm", angleUnit: "rad", startingSetup: ["fixture-backplate", "supports-controller"],
			trials: results}, null, "\t") + "\n");
		Sys.println("Controller placement: nine simulated contact pickup/placement trials passed; mis-seating refused.");
	}

	static function runTrial(trial:PlacementTrial):Dynamic {
		var scene = CabinetPlacementCell.scene(trial.dx, trial.dy, trial.yaw, trial.fixtureDx, trial.fixtureDy);
		var authored = scene.mission;
		if (authored == null) throw "Placement cell has no authored mission";
		if (trial.miss) authored.steps[1].at = {occurrence: "backplate", connector: "controller-miss"};
		var generated = new ProjectArtifactLoader().load(SceneArtifact.encode(scene));
		for (object in generated.objects) if (object.id == "project:controller") object.dynamicBody = true;
		var manifest = FileSystem.fullPath("../../examples/cabinet-assembly/placement.project.json");
		var session = new ProjectDocumentSession(null, false);
		session.openGeneratedProject(generated, manifest);
		var simulation = new ApplicationSimulation(new RobotWorld(), ApplicationSimulation.MUJOCO);
		try {
			if (!simulation.rebuild(session.sensors, session.scene, session)) throw 'Placement cell: ${simulation.error}';
			var mission = simulation.missionPlayer();
			if (mission == null) throw "Placement cell has no mission";
			var physics = simulation.activeSession(), controller = simulation.environmentObject("project:controller");
			if (physics == null || controller == null) throw "Contact evaluation needs the actual simulated controller body";
			var trace = new CabinetContactTrace();
			var ticks = 0, grasped = false;
			while (!mission.finished && mission.failure == null && ticks < 20000) {
				simulation.step(); ticks++;
				if (simulation.heldObjectIds().indexOf("project:controller") >= 0) grasped = true;
				if (ticks % 5 == 0) trace.sample(physics, controller, mission.stepIndex);
			}
			trace.sample(physics, controller, mission.stepIndex);
			if (trial.miss) {
				if (mission.finished || mission.failure == null || mission.stepIndex != 2 || mission.verifiedPlacements.exists("controller"))
					throw "Mis-seated controller must time out without acceptance";
				var verification = mission.placementVerification;
				var measured = verification == null ? null : verification.measured;
				if (!grasped || measured == null || measured.positionErrorM <= 0.0005)
					throw "Mis-seated control needs an observed pickup and measured displacement";
				Sys.println('${trial.name}: correctly refused after physical placement');
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, measured: measured,
					seconds: ticks * simulation.timestep, graspObserved: grasped, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return result;
			}
			if (mission.failure != null) throw '${trial.name} failed at ${mission.stepIndex}: ${mission.failure}';
			if (!mission.finished) throw 'Placement timed out at ${mission.stepIndex}';
			if (!grasped) throw "Controller was never held by both physical jaws";
			var measured = mission.verifiedPlacements.get("controller");
			if (measured == null) throw "Mission finished without measured seating acceptance";
			var part = [for (entry in scene.parts) if (entry.id == "controller") entry][0];
			if (part.physicalMassKg == null) throw "Contact support verification needs the exported physical controller mass";
			trace.verifySupport(part.physicalMassKg * 9.81);
			// Fixture/support preparation is the declared starting setup; placement evidence is measured physics.
			var recipe = new CabinetProduct().recipe(), run = new AssemblyRun(recipe, "simulation");
			for (id in ["fixture-backplate", "supports-controller"]) run.complete(id, "simulation",
				[for (check in recipe.operation(id).checks) {checkId: check.id, passed: true}]);
			run.complete("place-controller", "simulation", [{checkId: "controller-seated", passed: true,
				positionErrorMm: measured.positionErrorM * 1000, angleErrorRad: measured.angleErrorRad}]);
			Sys.println('${trial.name}: ${measured.positionErrorM * 1000} mm / ${measured.angleErrorRad} rad at ${ticks * simulation.timestep} s');
			var result:Dynamic = {input: trial, accepted: true, measured: measured, seconds: ticks * simulation.timestep,
				graspObserved: grasped, contactTrace: trace.report(), recipe: Json.parse(run.report())};
			simulation.dispose(); session.dispose(); return result;
		} catch (error:Dynamic) {simulation.dispose(); session.dispose(); throw error;}
	}
}
