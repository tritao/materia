import app.ApplicationSimulation;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import robotkit.world.RobotWorld;
import materia.project.SceneArtifact;
import sys.FileSystem;
import haxe.Json;
import sys.io.File;
import AssemblyRecipe.AssemblyRun;
import app.MissionAlarmCode;
import app.MissionAlarmClassifier;

typedef PlacementTrial = {name:String, dx:Float, dy:Float, yaw:Float, fixtureDx:Float, fixtureDy:Float, miss:Bool, forceTrip:Bool, missingSupport:Bool};

/** Exercises the same mission and contact gripper used by the desktop editor. */
class CabinetPlacementTests {
	public static function main():Void {
		DrilledCollisionChecks.run();
		PlacementVerificationChecks.run();
		CabinetContactConfigChecks.run();
		if (MissionAlarmClassifier.classify({kind: "pick"}, "Contact limit: overload", false) != MissionAlarmCode.ContactOverload ||
			MissionAlarmClassifier.classify({kind: "place"}, "Contact feedback: unavailable", false) != MissionAlarmCode.ContactFeedbackFailure ||
			MissionAlarmClassifier.classify({kind: "place"}, "Contact limit: overload", true) != MissionAlarmCode.EmergencyStop)
			throw "Contact faults must retain their own alarms without masking emergency stops";
		var trials:Array<PlacementTrial> = [{name: "nominal", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false}];
		var seed = 1337;
		function random():Float {seed = (seed * 1664525 + 1013904223) & 0x7fffffff; return seed / 2147483647.0 * 2 - 1;}
		for (i in 0...8) trials.push({name: 'seed-1337-$i', dx: random() * 0.8, dy: random() * 0.8, yaw: random() * 0.008,
			fixtureDx: random() * 2, fixtureDy: random() * 2, miss: false, forceTrip: false, missingSupport: false});
		trials.push({name: "mis-seated", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: true, forceTrip: false, missingSupport: false});
		trials.push({name: "force-trip", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: true, missingSupport: false});
		trials.push({name: "missing-support", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: true});
		var results:Array<Dynamic> = [];
		for (trial in trials) {results.push(runTrial(trial)); Sys.stdout().flush();}
		var args = Sys.args();
		File.saveContent(args.length > 0 ? args[0] : "build/evaluation.json", Json.stringify({version: 1, seed: 1337, backend: "MuJoCo",
			inputLengthUnit: "mm", angleUnit: "rad", startingSetup: ["fixture-backplate", "supports-controller"],
			trials: results}, null, "\t") + "\n");
		Sys.println("Controller placement: nine contact-seated trials passed; mis-seating, overload and missing support refused.");
	}

	static function runTrial(trial:PlacementTrial):Dynamic {
		var scene = CabinetPlacementCell.scene(trial.dx, trial.dy, trial.yaw, trial.fixtureDx, trial.fixtureDy,
			CabinetPlacementCell.GRIPPER_PRESSURE_PA, !trial.missingSupport);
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
			var ticks = 0, grasped = false, disturbed = false;
			while (!mission.finished && mission.failure == null && ticks < 20000) {
				simulation.step(); ticks++;
				if (simulation.heldObjectIds().indexOf("project:controller") >= 0) grasped = true;
				if (ticks % 5 == 0) trace.sample(physics, controller, mission.stepIndex);
				if (trial.forceTrip && !disturbed && mission.stepIndex == 1) {
					var frame = physics.capture(), x = frame.objectPose(controller).x;
					frame.dispose();
					if (x < 0.28) {
						// A real one-tick downward disturbance after the held module has moved 20 mm.
						physics.applyWrench(controller, new nativekit.sim.SimWrench(0, 0, -12, 0, 0, 0));
						disturbed = true;
					}
				}
			}
			trace.sample(physics, controller, mission.stepIndex);
			if (trial.missingSupport) {
				if (mission.finished || mission.failure == null || mission.alarmCode != MissionAlarmCode.SeatingFailure || mission.stepIndex != 1 ||
					!grasped || mission.verifiedPlacements.exists("controller")) throw "Missing supports must prevent release and acceptance";
				for (_ in 0...10) simulation.step();
				if (simulation.heldObjectIds().indexOf("project:controller") < 0) throw "Missing support must retain the grasped module";
				var guided = mission.contactSeats.get(1);
				if (guided == null || guided.measuredSeat != null) throw "Missing support must not fabricate seating evidence";
				Sys.println("missing-support: bounded search refused release and retained the module");
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, retainedGrasp: true, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return result;
			}
			if (trial.forceTrip) {
				if (mission.failure == null || mission.alarmCode != MissionAlarmCode.ContactOverload || mission.stepIndex != 1 || mission.finished ||
					mission.verifiedPlacements.exists("controller") || !grasped || !disturbed) throw "Contact overload must stop active placement after a real pickup and disturbance";
				for (_ in 0...10) simulation.step();
				if (simulation.heldObjectIds().indexOf("project:controller") < 0) throw "A force fault must not open the gripper and drop the carried module";
				var guard = mission.contactGuards.get(1);
				if (guard == null || guard.lastObservation == null) throw "Contact fault requires a measured over-limit load";
				var overload = guard.lastObservation;
				if (overload.netForceN <= 8 && overload.largestPairLoadN <= CabinetPlacementCell.MAX_PAIR_LOAD_N && overload.torqueNm <= 0.5)
					throw "The disturbance must exceed an authored process limit";
				Sys.println("force-trip: stopped placement, retained grasp and refused acceptance");
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, alarmCode: mission.alarmCode,
					retainedGrasp: true, disturbanceForceN: [0, 0, -12], overload: overload, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return result;
			}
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
			if (mission.failure != null) {
				var guard = mission.contactGuards.get(mission.stepIndex);
				if (guard != null) Sys.println('Last contact observation: ${Json.stringify(guard.lastObservation)}');
				throw '${trial.name} failed at ${mission.stepIndex}: ${mission.failure}';
			}
			if (!mission.finished) throw 'Placement timed out at ${mission.stepIndex}';
			if (!grasped) throw "Controller was never held by both physical jaws";
			var measured = mission.verifiedPlacements.get("controller");
			if (measured == null) throw "Mission finished without measured seating acceptance";
			var guards:Array<Dynamic> = [];
			for (index in 0...3) {
				var guard = mission.contactGuards.get(index);
				if (guard == null || guard.observationCount < 2 || guard.peakPairLoadN > CabinetPlacementCell.MAX_PAIR_LOAD_N)
					throw "Every completed operation needs fresh, within-limit contact observations";
				guards.push({step: index, peakPairLoadN: guard.peakPairLoadN, observations: guard.observationCount});
			}
			var part = [for (entry in scene.parts) if (entry.id == "controller") entry][0];
			if (part.physicalMassKg == null) throw "Contact support verification needs the exported physical controller mass";
			trace.verifySupport(part.physicalMassKg * 9.81);
			var guided = mission.contactSeats.get(1);
			if (guided == null || guided.measuredSeat == null) throw "Placement release needs a measured fixture contact";
			var seated = guided.measuredSeat;
			if (!seated.available || seated.supportForceN < 0.5 || seated.positionErrorM > 0.0005 || seated.angleErrorRad > 0.02)
				throw "Release must follow measured support and alignment within the authored bounds";
			// Fixture/support preparation is the declared starting setup; placement evidence is measured physics.
			var recipe = new CabinetProduct().recipe(), run = new AssemblyRun(recipe, "simulation");
			for (id in ["fixture-backplate", "supports-controller"]) run.complete(id, "simulation",
				[for (check in recipe.operation(id).checks) {checkId: check.id, passed: true}]);
			run.complete("place-controller", "simulation", [{checkId: "controller-seated", passed: true,
				positionErrorMm: measured.positionErrorM * 1000, angleErrorRad: measured.angleErrorRad}]);
			Sys.println('${trial.name}: ${measured.positionErrorM * 1000} mm / ${measured.angleErrorRad} rad at ${ticks * simulation.timestep} s');
			var result:Dynamic = {input: trial, accepted: true, measured: measured, seconds: ticks * simulation.timestep,
				graspObserved: grasped, contactTrace: trace.report(), contactGuards: guards, seatingContact: seated, recipe: Json.parse(run.report())};
			simulation.dispose(); session.dispose(); return result;
		} catch (error:Dynamic) {simulation.dispose(); session.dispose(); throw error;}
	}
}
