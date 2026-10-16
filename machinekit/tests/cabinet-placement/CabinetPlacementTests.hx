import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import app.ApplicationSimulation;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import robotkit.world.RobotWorld;
import materia.project.SceneArtifact;
import sys.FileSystem;
import haxe.Json;
import sys.io.File;
import app.MissionAlarmCode;
import app.MissionAlarmClassifier;

typedef PlacementTrial = {name:String, dx:Float, dy:Float, yaw:Float, fixtureDx:Float, fixtureDy:Float, miss:Bool, forceTrip:Bool, missingSupport:Bool, postReleaseShift:Bool, recoveryOffsetMm:Float, recoveryYawRad:Float, ?regulate:Bool, ?cancelRegulation:Bool, ?fixedReferenceHold:Bool, ?frictionImpedanceRatio:Float, ?padContactTimeConstantSec:Float, ?searchSpeedMps:Float, ?physicsSubsteps:Int, ?noSlipIterations:Int, ?noSlipTolerance:Float, ?solverMemoryBytes:Int};

/** Exercises the same mission and contact gripper used by the desktop editor. */
class CabinetPlacementTests {
	public static function main():Void {
		var args = Sys.args(), reportPath = args.length > 0 ? args[0] : "build/evaluation.json";
		// A failed run must not leave an older passing report as its apparent result.
		if (FileSystem.exists(reportPath)) FileSystem.deleteFile(reportPath);
		DrilledCollisionChecks.run();
		if (Sys.getEnv("CABINET_GEOMETRY_ONLY") == "1") return;
		PlacementVerificationChecks.run();
		CabinetContactConfigChecks.run();
		SeatingRecoveryChecks.run();
		CabinetPadConfigChecks.run();
		Sys.stdout().flush();
		if (MissionAlarmClassifier.classify({kind: "pick"}, "Contact limit: overload", false) != MissionAlarmCode.ContactOverload ||
			MissionAlarmClassifier.classify({kind: "place"}, "Contact feedback: unavailable", false) != MissionAlarmCode.ContactFeedbackFailure ||
			MissionAlarmClassifier.classify({kind: "verifyPlacement"}, "verifyPlacement timed out", false) != MissionAlarmCode.SeatingFailure ||
			MissionAlarmClassifier.classify({kind: "verifyPlacement"}, "Contact limit: overload", false) != MissionAlarmCode.ContactOverload ||
			MissionAlarmClassifier.classify({kind: "place"}, "Seating contact acquisition did not settle", false) != MissionAlarmCode.SeatingFailure ||
			MissionAlarmClassifier.classify({kind: "place"}, "Contact limit: overload", true) != MissionAlarmCode.EmergencyStop)
			throw "Contact faults must retain their own alarms without masking emergency stops";
		var trials:Array<PlacementTrial> = [{name: "nominal", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0}];
		var seed = 1337;
		function random():Float {seed = (seed * 1664525 + 1013904223) & 0x7fffffff; return seed / 2147483647.0 * 2 - 1;}
		for (i in 0...8) trials.push({name: 'seed-1337-$i', dx: random() * 0.8, dy: random() * 0.8, yaw: random() * 0.008,
			fixtureDx: random() * 2, fixtureDy: random() * 2, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0});
		trials.push({name: "mis-seated", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: true, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0});
		trials.push({name: "force-trip", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: true, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0});
		trials.push({name: "missing-support", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: true, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0});
		trials.push({name: "coarse-approach", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 1.5, recoveryYawRad: 0});
		trials.push({name: "outside-recovery", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 6, recoveryYawRad: 0});
		trials.push({name: "rotated-approach", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: false, recoveryOffsetMm: 0, recoveryYawRad: 0.03});
		trials.push({name: "post-release-disturbance", dx: 0, dy: 0, yaw: 0, fixtureDx: 0, fixtureDy: 0, miss: false, forceTrip: false, missingSupport: false, postReleaseShift: true, recoveryOffsetMm: 0, recoveryYawRad: 0});
		// The repeatable qualification matrix stays separate from explicit
		// solver-identification experiments, which may legitimately fail.
		var qualificationNames = [for (trial in trials) trial.name];
		var selection = Sys.getEnv("CABINET_TRIALS");
		trials.push({name:"force-regulated",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,frictionImpedanceRatio:100,searchSpeedMps:0.0002});
		trials.push({name:"force-regulated-cancel",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,cancelRegulation:true,frictionImpedanceRatio:100,searchSpeedMps:0.0002});
		trials.push({name:"force-fixed-reference",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,cancelRegulation:true,
			fixedReferenceHold:true,frictionImpedanceRatio:100,searchSpeedMps:0.0002});
		trials.push({name:"force-fixed-reference-friction1000",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,cancelRegulation:true,
			fixedReferenceHold:true,frictionImpedanceRatio:1000,searchSpeedMps:0.0002});
		trials.push({name:"force-regulated-noslip",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,
			frictionImpedanceRatio:100,searchSpeedMps:0.0002,noSlipIterations:30,noSlipTolerance:1e-12,solverMemoryBytes:512*1024*1024});
		trials.push({name:"force-fixed-reference-noslip",dx:0,dy:0,yaw:0,fixtureDx:0,fixtureDy:0,miss:false,forceTrip:false,
			missingSupport:false,postReleaseShift:false,recoveryOffsetMm:0,recoveryYawRad:0,regulate:true,cancelRegulation:true,
			fixedReferenceHold:true,frictionImpedanceRatio:100,searchSpeedMps:0.0002,noSlipIterations:30,noSlipTolerance:1e-12,solverMemoryBytes:512*1024*1024});
		var experimentNames = [for (trial in trials) if (qualificationNames.indexOf(trial.name) < 0) trial.name];
		if (selection == null) trials = [for (trial in trials) if (qualificationNames.indexOf(trial.name) >= 0) trial];
		else {
			var names = selection.split(",");
			for (name in names) if ([for (trial in trials) if (trial.name == name) trial].length != 1) throw 'Unknown cabinet trial: $name';
			trials = [for (trial in trials) if (names.indexOf(trial.name) >= 0) trial];
		}
		// Reuse the variation and negative-control inputs with an explicitly
		// recorded force profile. Authored solver experiments retain their own
		// parameters instead of silently changing meaning under an override.
		var seatingProfile = Sys.getEnv("CABINET_SEATING_PROFILE");
		if (seatingProfile != null) {
			if (seatingProfile != "force-noslip8") throw 'Unknown cabinet seating profile "$seatingProfile"';
			for (trial in trials) {
				if (trial.regulate == true) throw "A seating profile cannot override an authored force experiment";
				trial.regulate = true; trial.frictionImpedanceRatio = 100; trial.searchSpeedMps = 0.0002;
				trial.noSlipIterations = 8; trial.noSlipTolerance = 1e-12;
				trial.solverMemoryBytes = 512*1024*1024; trial.physicsSubsteps = 40;
			}
		}
		var substeps = positiveOverride("CABINET_PHYSICS_SUBSTEPS");
		if (substeps != null) for (trial in trials) trial.physicsSubsteps = substeps;
		var noSlip = positiveOverride("CABINET_NOSLIP_ITERATIONS");
		if (noSlip != null) for (trial in trials) if (trial.noSlipIterations != null) trial.noSlipIterations = noSlip;
		var artifactDirectory = reportPath+".artifacts";
		FileSystem.createDirectory(artifactDirectory);
		var results:Array<Dynamic> = [];
		for (trial in trials) {results.push(runTrial(trial,artifactDirectory)); Sys.stdout().flush();}
		File.saveContent(reportPath, Json.stringify({version: 1, sceneSchemaVersion: SceneArtifact.VERSION, completeSuite: selection == null,
			suite:selection == null ? "qualification" : "selection", availableExperiments:experimentNames,
			selectedTrials: [for (trial in trials) trial.name], artifactDirectory:artifactDirectory, seatingProfile:seatingProfile,
			seed: 1337, backend: "MuJoCo",
			inputLengthUnit: "mm", angleUnit: "rad", startingSetup: ["fixture-backplate", "supports-controller"],
			trials: results}, null, "\t") + "\n");
		Sys.println('Controller placement: ${results.length} trials passed their expected acceptance or refusal gates.');
	}

	static function positiveOverride(name:String):Null<Int> {
		var value = Sys.getEnv(name);
		if (value == null) return null;
		var parsed = Std.parseInt(value);
		if (parsed == null || parsed <= 0 || Std.string(parsed) != value) throw '$name must be a positive integer';
		return parsed;
	}

	static function runTrial(trial:PlacementTrial, artifactDirectory:String):Dynamic {
		for (path in ['$artifactDirectory/failure-${trial.name}.json','$artifactDirectory/execution-failure-${trial.name}.json'])
			if (FileSystem.exists(path)) FileSystem.deleteFile(path);
		File.saveContent('$artifactDirectory/input-${trial.name}.json',Json.stringify({version:1,sceneSchemaVersion:SceneArtifact.VERSION,
			backend:"MuJoCo",inputLengthUnit:"mm",input:trial},null,"\t"));
		var padResponse:Float = trial.padContactTimeConstantSec == null
			? machinekit.robotics.ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC : cast trial.padContactTimeConstantSec;
		var scene = CabinetPlacementCell.scene(trial.dx, trial.dy, trial.yaw, trial.fixtureDx, trial.fixtureDy,
			CabinetPlacementCell.GRIPPER_PRESSURE_PA, !trial.missingSupport,padResponse);
		var authored = scene.missions[0];
		if (authored == null) throw "Placement cell has no authored mission";
		if (trial.regulate == true) {
			var seat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast authored.steps[1].contactSeat;
			seat.regulation = CabinetContactConfigChecks.regulation();
			if (trial.searchSpeedMps != null) seat.searchSpeed = cast trial.searchSpeedMps;
		}
		if (trial.miss) authored.steps[1].at = {occurrence: "backplate", connector: "controller-miss"};
		if (trial.recoveryOffsetMm > 0 || trial.recoveryYawRad != 0) {
			if (trial.recoveryOffsetMm > 0) authored.steps[1].at = {occurrence: "backplate", connector: trial.recoveryOffsetMm > 4 ? "controller-outside" : "controller-coarse"};
			var seat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast authored.steps[1].contactSeat;
			seat.target = {occurrence: "backplate", connector: "controller"};
			authored.steps[1].yaw = trial.recoveryYawRad;
		}
		var sceneBytes = SceneArtifact.encode(scene), sceneSha256 = app.PreparedProjectCache.hex(haxe.crypto.Sha256.make(sceneBytes));
		File.saveBytes('$artifactDirectory/scene-${trial.name}.mtrg',sceneBytes);
		File.saveContent('$artifactDirectory/input-${trial.name}.json',Json.stringify({version:1,sceneSchemaVersion:SceneArtifact.VERSION,
			backend:"MuJoCo",inputLengthUnit:"mm",input:trial,sceneSha256:sceneSha256},null,"\t"));
		function recorded(result:Dynamic):Dynamic {result.sceneSha256 = sceneSha256; return result;}
		var generated = new ProjectArtifactLoader().load(sceneBytes);
		for (object in generated.objects) if (object.id == "project:controller") object.dynamicBody = true;
		var manifest = FileSystem.fullPath("../../examples/cabinet-assembly/placement.project.json");
		var session = new ProjectDocumentSession(null, false);
		session.openGeneratedProject(generated, manifest);
		var solver:Null<nativekit.sim.SimWorldOptions> = trial.frictionImpedanceRatio == null && trial.physicsSubsteps == null &&
			trial.noSlipIterations == null && trial.noSlipTolerance == null && trial.solverMemoryBytes == null ? null : {
			frictionCone:trial.frictionImpedanceRatio == null ? null : robotkit.runtime.Simulation.SimulationSolver.ELLIPTIC_CONE,
			frictionImpedanceRatio:trial.frictionImpedanceRatio,contactWindows:true,physicsSubsteps:trial.physicsSubsteps,
			noSlipIterations:trial.noSlipIterations,noSlipTolerance:trial.noSlipTolerance,
			solverMemoryBytes:trial.solverMemoryBytes == null ? null : haxe.Int64.ofInt(trial.solverMemoryBytes)};
		var simulation = new ApplicationSimulation(new RobotWorld(), ApplicationSimulation.MUJOCO,solver);
		var trace = new CabinetContactTrace();
		try {
			if (!simulation.rebuild(session.sensors, session.scene, session)) throw 'Placement cell: ${simulation.error}';
			var mission = simulation.missionPlayer();
			if (mission == null) throw "Placement cell has no mission";
			var physics = simulation.activeSession(), controller = simulation.environmentObject("project:controller");
			if (physics == null || controller == null) throw "Contact evaluation needs the actual simulated controller body";
			if (trial.name == "nominal") {
				var centre = session.assemblyPreviewCenter("controller");
				if (centre == null) throw "Free controller gauge needs its actual body origin";
				var frame = physics.capture(), pose = frame.objectPose(controller); frame.dispose();
				var q = new robotkit.spatial.Quat(pose.qx, pose.qy, pose.qz, pose.qw);
				for (shift in [0.0, 0.002]) {
					var point = q.rotate(new robotkit.spatial.Vec3(-0.04+shift-centre[0]*scene.metresPerUnit,
						-centre[1]*scene.metresPerUnit, 0.0015-centre[2]*scene.metresPerUnit));
					var hit = controller.overlapsVolume(new nativekit.sim.SimPose(pose.x+point.x, pose.y+point.y, pose.z+point.z,
						q.x, q.y, q.z, q.w), [0.0005, 0.0005, 0.0005]);
					if (hit != (shift > 0)) throw 'Free controller bore gauge: shift=$shift hit=$hit centre=${Json.stringify(centre)} pieces=${controller.shape.convexPieceCounts().length}';
				}
			}
			var ticks = 0, grasped = false, disturbed = false;
			var cancelledAt:Null<Array<Float>> = null;
			var heldReferences:Null<Array<Float>> = null;
			while (!mission.finished && mission.failure == null && ticks < 20000) {
				simulation.step(); ticks++;
				if (simulation.heldObjectIds().indexOf("project:controller") >= 0) grasped = true;
				var guided = mission.contactSeats.get(1);
				var regulating = guided == null ? false : guided.phaseName() == "Regulating";
				if (ticks % 5 == 0 || regulating) {
					trace.sample(physics, controller, mission.stepIndex, guided == null ? "" : guided.phaseName(),guided == null ? null : guided.forceProgress);
				}
				if (trial.forceTrip && !disturbed && mission.stepIndex == 1) {
					var frame = physics.capture(), x = frame.objectPose(controller).x;
					frame.dispose();
					if (x < 0.28) {
						// A real one-tick downward disturbance after the held module has moved 20 mm.
						physics.applyWrench(controller, new nativekit.sim.SimWrench(0, 0, -12, 0, 0, 0));
						disturbed = true;
					}
				}
				if (trial.postReleaseShift && !disturbed && mission.stepIndex == 2 &&
					simulation.heldObjectIds().indexOf("project:controller") < 0) {
					physics.applyWrench(controller,new nativekit.sim.SimWrench(0,3,0,0,0,0));
					disturbed = true;
				}
				if (trial.cancelRegulation == true && cancelledAt == null) {
					var guided = mission.contactSeats.get(1);
					var active = guided == null ? null : @:privateAccess guided.force;
					if (active != null && active.observationCount >= 10) {
						if (trial.fixedReferenceHold == true && (active.lastForceN == null ||
							Math.abs(active.lastForceN-CabinetContactConfigChecks.regulation().targetForceN) > CabinetContactConfigChecks.regulation().toleranceN)) continue;
						var owner:motionkit.robot.ContactPlaceRunner = cast guided;
						var snapshot = owner.base.motion.robot.snapshot();
						cancelledAt = snapshot.positions.toArray();
						heldReferences = trial.fixedReferenceHold == true ? snapshot.setpointPositions.toArray() : cancelledAt.copy();
						owner.abort();
						if (trial.fixedReferenceHold == true)
							// Identification only: before the next physics tick, replace the
							// aborted owner's hold with its last reference, held unchanged.
							owner.base.motion.robot.submit(robotkit.core.RobotCommand.JointTargets(
								[for (i in owner.base.motion.jointIndices) robotkit.core.JointTarget.position(i,heldReferences[i])],null));
					}
				}
			}
			trace.sample(physics, controller, mission.stepIndex);
			if (trial.cancelRegulation == true) {
				var guided = mission.contactSeats.get(1);
				if (cancelledAt == null || heldReferences == null || guided == null || mission.finished || mission.failure == null || !grasped ||
					mission.stepIndex != 1 || mission.verifiedPlacements.exists("controller") || guided.measuredSeat != null || guided.regulatedSeat != null) {
					File.saveContent('$artifactDirectory/failure-${trial.name}.json',Json.stringify({input:trial,sceneSha256:sceneSha256,failure:mission.failure,
						missionStep:mission.stepIndex,cancellationEntered:cancelledAt != null,graspObserved:grasped,
						contactGuards:[for (index in mission.contactGuards.keys()) {step:index,
							lastObservation:mission.contactGuards.get(index).lastObservation}],contactTrace:trace.report()},null,"\t"));
					throw 'Cancellation during actual force updates must prevent release and acceptance: ${mission.failure}';
				}
				var holdSamples:Array<Dynamic> = [];
				for (_ in 0...200) {
					simulation.step();
					var held = guided.base.motion.robot.snapshot();
					for (i in guided.base.motion.jointIndices)
						if (Math.abs(held.setpointPositions.get(i)-heldReferences[i]) > 1e-10)
							throw "A cancelled force owner must not advance its held position reference";
					if (simulation.heldObjectIds().indexOf("project:controller") < 0)
						throw "A cancelled force owner must retain the module throughout the observation window";
					var contact = @:privateAccess guided.observe();
					if (!contact.available || contact.appliedMeanSupportForceN == null || contact.appliedPeakPairLoadN == null)
						throw "Fixed-reference identification requires actual instantaneous and applied contact loads";
					holdSamples.push({timeSeconds:contact.timeSeconds,supportForceN:contact.supportForceN,
						actualMount:contact.actualMount,
						actualTool:guided.base.motion.compiler.solver.forward([for (i in guided.base.motion.jointIndices) held.positions.get(i)]),
						appliedMeanSupportForceN:contact.appliedMeanSupportForceN,appliedPeakPairLoadN:contact.appliedPeakPairLoadN,
						appliedIntervalSeconds:contact.appliedIntervalSeconds,appliedSubstepCount:contact.appliedSubstepCount,
						positionErrorM:contact.positionErrorM,angleErrorRad:contact.angleErrorRad});
					trace.sample(physics,controller,mission.stepIndex,"CancelledHold");
				}
				var snapshot = guided.base.motion.robot.snapshot();
				for (i in guided.base.motion.jointIndices) if (Math.abs(snapshot.velocities.get(i)) > 1e-4 ||
					Math.abs(snapshot.setpointPositions.get(i)-heldReferences[i]) > 1e-10)
					throw "Cancelling force regulation must leave a measured-position hold without a further servo update";
				if (simulation.heldObjectIds().indexOf("project:controller") < 0) throw "Cancelling seating must retain the carried part";
				Sys.println('${trial.name}: held unchanged references and retained the part for two seconds');
				var result:Dynamic = {input:trial,accepted:false,failure:mission.failure,retainedGrasp:true,
					cancelledAtPositions:cancelledAt,heldReferencePositions:heldReferences,holdSamples:holdSamples,
					identificationOnly:trial.fixedReferenceHold == true,contactTrace:trace.report()};
				simulation.dispose();session.dispose();return recorded(result);
			}
			if (trial.recoveryOffsetMm > 4) {
				if (mission.finished || mission.failure == null || mission.alarmCode != MissionAlarmCode.SeatingFailure || mission.stepIndex != 1 ||
					mission.failure.indexOf("original-goal envelope") < 0 || !grasped || mission.verifiedPlacements.exists("controller"))
					throw "An excessive alignment correction must fail before release";
				for (_ in 0...10) simulation.step();
				if (simulation.heldObjectIds().indexOf("project:controller") < 0) throw "An excessive correction must retain the module";
				Sys.println("outside-recovery: refused excessive correction and retained the module");
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, retainedGrasp: true, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return recorded(result);
			}
			if (trial.missingSupport) {
				if (mission.finished || mission.failure == null || mission.alarmCode != MissionAlarmCode.SeatingFailure || mission.stepIndex != 1 ||
					!grasped || mission.verifiedPlacements.exists("controller")) throw "Missing supports must prevent release and acceptance";
				for (_ in 0...10) simulation.step();
				if (simulation.heldObjectIds().indexOf("project:controller") < 0) throw "Missing support must retain the grasped module";
				var guided = mission.contactSeats.get(1);
				if (guided == null || guided.measuredSeat != null) throw "Missing support must not fabricate seating evidence";
				Sys.println("missing-support: bounded search refused release and retained the module");
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, retainedGrasp: true, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return recorded(result);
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
				simulation.dispose(); session.dispose(); return recorded(result);
			}
			if (trial.miss) {
				if (mission.stepIndex == 1 && mission.alarmCode == MissionAlarmCode.ContactOverload) {
					var guard = mission.contactGuards.get(1);
					var seat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast authored.steps[1].contactSeat;
					var actual = @:privateAccess mission.seatingContact(seat,{occurrence:"backplate",connector:"controller"});
					if (mission.finished || mission.failure == null || mission.verifiedPlacements.exists("controller") || !grasped ||
						guard == null || guard.lastObservation == null || !actual.available || actual.positionErrorM <= 0.0005)
						throw "The 5 mm control needs an actual displaced part and a measured load refusal";
					var load = guard.lastObservation;
					if (load.largestPairLoadN <= CabinetPlacementCell.MAX_PAIR_LOAD_N && load.netForceN <= 8 && load.torqueNm <= 0.5)
						throw "The wrong placement's refusal must follow an actual exceeded process limit";
					Sys.println("mis-seated: measured overload refused the 5 mm placement before final verification");
					var guided = mission.contactSeats.get(1);
					var result:Dynamic = {input:trial,accepted:false,failure:mission.failure,alarmCode:mission.alarmCode,
						measuredPose:actual,overload:load,retainedGrasp:simulation.heldObjectIds().indexOf("project:controller") >= 0,
						releaseAuthorized:guided != null && guided.measuredSeat != null,contactTrace:trace.report()};
					simulation.dispose();session.dispose();return recorded(result);
				}
				if (mission.finished || mission.failure == null || mission.stepIndex != 2 || mission.verifiedPlacements.exists("controller") ||
					mission.alarmCode != MissionAlarmCode.SeatingFailure || mission.failure.indexOf("timed out") < 0)
					throw 'Mis-seated controller must time out without acceptance: step=${mission.stepIndex} finished=${mission.finished} failure=${mission.failure}';
				var verification = mission.placementVerification;
				var measured = verification == null ? null : verification.measured;
				if (!grasped || measured == null || measured.positionErrorM <= 0.0005)
					throw "Mis-seated control needs an observed pickup and measured displacement";
				Sys.println('${trial.name}: correctly refused after physical placement');
				var result:Dynamic = {input: trial, accepted: false, failure: mission.failure, measured: measured,
					seconds: ticks * simulation.timestep, graspObserved: grasped, contactTrace: trace.report()};
				simulation.dispose(); session.dispose(); return recorded(result);
			}
			if (trial.postReleaseShift) {
				var verifier = mission.placementVerification, measured = verifier == null ? null : verifier.measured;
				var check:materia.project.SceneArtifact.SceneArtifactPlacementCheck = cast authored.steps[2].placement;
				if (check == null) throw "Post-release disturbance requires authored verification limits";
				if (!disturbed || !grasped || mission.finished || mission.failure == null || mission.stepIndex != 2 ||
					mission.alarmCode != MissionAlarmCode.SeatingFailure || mission.failure.indexOf("timed out") < 0 ||
					mission.verifiedPlacements.exists("controller") || measured == null || measured.positionErrorM <= 0.0005 ||
					measured.linearSpeedMps > check.maxLinearSpeed || measured.angularSpeedRadps > check.maxAngularSpeed ||
					measured.motionStableSeconds < check.settleSeconds)
					throw 'Post-release verification must refuse the settled disturbed part: step=${mission.stepIndex} alarm=${mission.alarmCode} failure=${mission.failure} measured=${Json.stringify(measured)}';
				var part = [for (entry in scene.parts) if (entry.id == "controller") entry][0];
				if (part.physicalMassKg == null) throw "Disturbed seating needs exported controller mass";
				var mass:Float = cast part.physicalMassKg;
				trace.verifySupport(mass*9.81);
				Sys.println('post-release-disturbance: refused settled displacement of ${measured.positionErrorM*1000} mm');
				var result:Dynamic = {input:trial,accepted:false,failure:mission.failure,measured:measured,
					disturbanceForceN:[0,3,0],disturbanceDurationSeconds:simulation.timestep,contactTrace:trace.report()};
				simulation.dispose();session.dispose();return recorded(result);
			}
			if (mission.failure != null) {
				var guard = mission.contactGuards.get(mission.stepIndex);
				if (guard != null) Sys.println('Last contact observation: ${Json.stringify(guard.lastObservation)}');
				var guided = mission.contactSeats.get(1);
				var frame = physics.capture(), body = controller.nativeBody(), contacts:Array<Dynamic> = [];
				for (i in 0...frame.contactCount()) {
					var contact = frame.contactAt(i);
					if (!contact.active || (contact.bodyA != body && contact.bodyB != body)) continue;
					var load = contact.wrenchOn(body);
					contacts.push({other: Std.string(contact.bodyA == body ? contact.bodyB : contact.bodyA),
						partA: contact.partA, partB: contact.partB, distance: contact.distance,
						position: [contact.x, contact.y, contact.z], normal: [contact.normalX, contact.normalY, contact.normalZ],
						force: load == null ? null : [load.forceX, load.forceY, load.forceZ]});
				}
				frame.dispose();
				var postFailureSamples:Array<Dynamic> = [];
				if (trial.regulate == true && guided != null && guard != null) {
					var reference = guided.base.motion.robot.snapshot().setpointPositions.toArray();
					for (_ in 0...200) {
						simulation.step();
						var snapshot = guided.base.motion.robot.snapshot(), unchanged = true;
						for (i in guided.base.motion.jointIndices)
							if (Math.abs(snapshot.setpointPositions.get(i)-reference[i]) > 1e-10) unchanged = false;
						var loads = @:privateAccess guard.observe();
						var seat = @:privateAccess guided.observe();
						postFailureSamples.push({timeSeconds:seat.timeSeconds,referenceUnchanged:unchanged,
							actualMount:seat.actualMount,
							actualTool:guided.base.motion.compiler.solver.forward([for (i in guided.base.motion.jointIndices) snapshot.positions.get(i)]),
							retainedGrasp:simulation.heldObjectIds().indexOf("project:controller") >= 0,
							contactLoad:loads,supportForceN:seat.supportForceN,
							appliedMeanSupportForceN:seat.appliedMeanSupportForceN,appliedPeakPairLoadN:seat.appliedPeakPairLoadN,
							appliedIntervalSeconds:seat.appliedIntervalSeconds,appliedSubstepCount:seat.appliedSubstepCount});
						trace.sample(physics,controller,mission.stepIndex,"FaultHold");
					}
				}
				File.saveContent('$artifactDirectory/failure-${trial.name}.json', Json.stringify({failure: mission.failure,sceneSha256:sceneSha256,
					input:trial,postFailureSamples:postFailureSamples,
					regulationPolicy:trial.regulate == true ? CabinetContactConfigChecks.regulation() : null,
					forceRegulation:guided == null ? null : guided.forceProgress,
					recoveries: guided == null ? [] : guided.recoveries, searchResumptions: guided == null ? 0 : guided.searchResumptions,
					contactTrace: trace.report(), contacts: contacts}, null, "\t"));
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
			if (trial.regulate == true) {
				var evidence = guided.regulatedSeat, policy = CabinetContactConfigChecks.regulation();
				if (evidence == null || evidence.stableSeconds < policy.settleSeconds || evidence.observationCount < 2 ||
					Math.abs(evidence.measuredForceN-policy.targetForceN) > policy.toleranceN || evidence.lowerM > 0 || evidence.upperM <= 0)
					throw "Regulated placement release needs sustained measured load inside the existing search envelope";
				var copy:motionkit.robot.ContactPlaceRunner.SeatingForceEvidence = cast guided.regulatedSeat; copy.observationCount = 0;
				var unchanged:motionkit.robot.ContactPlaceRunner.SeatingForceEvidence = cast guided.regulatedSeat;
				if (unchanged.observationCount < 2) throw "Force evidence must not be mutable by its consumers";
			}
			if (trial.recoveryOffsetMm > 0 && (guided.recoveries.length != 1 || guided.recoveries[0].positionErrorM < 0.001))
				throw "The biased approach must require an actual measured correction before success";
			if (trial.recoveryYawRad != 0 && (guided.recoveries.length != 1 || guided.recoveries[0].angleErrorRad < 0.025))
				throw "The rotated approach must require a measured orientation correction before success";
			if (guided.recoveries.length > 0) {
				var copy = guided.recoveries; copy[0].attempt = 999; copy.resize(0);
				if (guided.recoveries.length != 1 || guided.recoveries[0].attempt != 1) throw "Callers must not mutate recovery evidence or reset the attempt budget";
			}
			var seated:motionkit.robot.ContactPlaceRunner.SeatingContactObservation = cast guided.measuredSeat;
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
				graspObserved: grasped, contactTrace: trace.report(), contactGuards: guards, seatingContact: seated,
				searchResumptions: guided.searchResumptions, recoveryAttempts: guided.recoveries, recipe: Json.parse(run.report())};
			Reflect.setField(result,"forceRegulation",guided.regulatedSeat);
			if (trial.regulate == true) Reflect.setField(result,"regulationPolicy",CabinetContactConfigChecks.regulation());
			simulation.dispose(); session.dispose(); return recorded(result);
		} catch (error:Dynamic) {
			// A backend failure can prevent all further physics reads. Preserve
			// only the input and already captured prefix, never stale failure data.
			try File.saveContent('$artifactDirectory/execution-failure-${trial.name}.json',Json.stringify({version:1,sceneSha256:sceneSha256,
				sceneSchemaVersion:SceneArtifact.VERSION,backend:"MuJoCo",input:trial,evaluationError:Std.string(error),
				contactTrace:trace.report()},null,"\t"))
			catch (writeFailure:Dynamic) Sys.println('Could not save execution failure: $writeFailure');
			simulation.dispose(); session.dispose(); throw error;
		}
	}
}
