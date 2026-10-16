import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import machinekit.pressbrake.PressBendFollowTarget;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.BendSequenceFailure;
import machinekit.pressbrake.planning.GripCandidateResult;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import robotkit.manipulation.Manipulator;
import robotkit.manipulation.IkOptions;
import robotkit.spatial.Transform3;

/** A supported grip is admitted only when one conditioned IK branch clears its whole sampled stroke. */
class BendingRobotGripCheck implements GripCheck {
	final tool:GripCheck;
	final press:PressGeometry;
	final arm:Manipulator;
	final ready:Array<Float>;
	final baseFromPress:Transform3;
	final gripFromTcp:Transform3;
	final cellFixtures:Null<collisionkit.CollisionDescription>;
	final options:IkOptions;
	final checked:Array<BendingReachStroke> = [];
	final witnesses:Array<BendSequenceFailure> = [];
	var failureDepth:Int = -1;

	public function new(tool:GripCheck, press:PressGeometry, arm:Manipulator, ready:Array<Float>,
			baseFromPress:Transform3, gripFromTcp:Transform3, ?cellFixtures:collisionkit.CollisionDescription) {
		this.tool = tool; this.press = press; this.arm = arm; this.ready = ready.copy();
		this.baseFromPress = baseFromPress; this.gripFromTcp = gripFromTcp;
		this.cellFixtures = cellFixtures;
		options = new IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
	}



	public function checkCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
			gauge:BackgaugeStroke):Array<GripCandidateResult> {
		var result = tool.checkCandidates(sheet, setup, grips, gauge), stroke = setup.stroke();
		if (stroke.length == 0) throw new SheetDiagnosis("press.robot-stroke", "Robot grip checking needs a sampled stroke");
		// Collision worlds belong to the setup, not to individual grips or starting branches.
		var clearances:Array<Null<BendingReachClearance>> = [for (_ in stroke) null];
		var station = press.station(setup.station);
		try {
			for (i in 0...result.length) switch result[i] {
				case GripRejected(_, _):
				case GripAccepted(grip):
					var starts = [ready.copy()];
					for (pan in [-Math.PI, -Math.PI / 2, 0.0, Math.PI / 2])
						for (elbow in [-Math.PI / 2, Math.PI / 2])
							for (wrist in [-Math.PI / 2, Math.PI / 2])
								starts.push([pan, -Math.PI / 2, elbow, -elbow, wrist, 0.0]);
					var first = PressBendFollowTarget.atPose(sheet, stroke[0], grip, baseFromPress, gripFromTcp);
					var branches:Array<Array<Float>> = [], failures:Array<String> = [];
					for (seed in starts) {
						var solution = arm.solve(first, seed, options);
						if (!solution.converged) {
							addFailure(failures, 'First-pose IK residual ${solution.positionError} m/${solution.orientationError} rad');
							continue;
						}
						var limit = marginFailure(arm, solution.q);
						if (limit != null) { addFailure(failures, limit); continue; }
						var duplicate = false;
						for (branch in branches) if (sameBranch(branch, solution.q)) duplicate = true;
						if (!duplicate) branches.push(solution.q.copy());
					}
					var accepted = false;
					for (branch in branches) {
						if (accepted) break;
						var seed = branch.copy(), clear = true, margin = 1.0, wristSine = 1.0;
						var joints:Array<Array<Float>> = [];
						var opening:Null<Array<Float>> = null;
						for (sample in 0...stroke.length) {
							var pose = stroke[sample], travel = station.ramTravel(pose.depth);
							if (sample > 0) {
								var desired = PressBendFollowTarget.atPose(sheet, pose, grip, baseFromPress, gripFromTcp);
								var solution = arm.solve(desired, seed, options);
								if (!solution.converged) {
									addFailure(failures, 'Sample $sample IK residual ${solution.positionError} m/${solution.orientationError} rad');
									clear = false; break;
								}
								seed = solution.q.copy();
							}
							var limit = marginFailure(arm, seed);
							if (limit != null) { addFailure(failures, 'Sample $sample: $limit'); clear = false; break; }
							var clearance = clearances[sample];
							if (clearance == null) {
								var fixtures = PressCollisionGeometry.tools(press, travel);
								for (x in sample == 0 ? gauge.withdrawal() : [gauge.strokeX])
									for (body in PressCollisionGeometry.machineMembers(press, travel, x, gauge.r, station.ramTravel(stroke[stroke.length - 1].depth))) fixtures.push(body);
								clearance = new BendingReachClearance(arm, ready, baseFromPress,
									fixtures, PressCollisionGeometry.sheet(sheet, pose), cellFixtures);
								clearances[sample] = clearance;
							}
							var hit = clearance.violation(seed);
							if (hit != null) { addFailure(failures, 'Sample $sample, ram $travel mm: $hit'); clear = false; break; }
							margin = Math.min(margin, jointMargin(arm, seed));
							wristSine = Math.min(wristSine, Math.abs(Math.sin(seed[4])));
							joints.push(seed.copy());
						}

						if (clear) {
							var releasedState = new cadkit.sheetmetal.SheetState();
							for (bend in sheet.bends()) {
								var copied = releasedState.set(bend.id, bend.id == setup.bend
									? setup.process.targetAngle : stroke[0].evaluation.bend(bend.id).angle);
							}
							var releasedPose = stroke[stroke.length - 1].withStateAtRoot(sheet, releasedState);
							var target = PressBendFollowTarget.atPose(sheet, releasedPose, grip, baseFromPress, gripFromTcp);
							var solution = arm.solve(target, seed, options);
							if (!solution.converged) {
								addFailure(failures, 'Opening IK residual ${solution.positionError} m/${solution.orientationError} rad'); clear = false;
							} else {
								opening = solution.q.copy();
								var limit = marginFailure(arm, opening);
								if (limit != null) { addFailure(failures, 'Opening: $limit'); clear = false; }
								margin = Math.min(margin, jointMargin(arm, opening));
								wristSine = Math.min(wristSine, Math.abs(Math.sin(opening[4])));
							}
							// Hold the released grip while the ram returns through its full travel.
							var from = Math.max(press.ramTravel.lower, setup.ramTravel - PressBrakeControlSettings.RELEASE_TRAVEL_MM);
							var intervals = Std.int(Math.max(1, stroke.length - 1));
							for (sample in 0...(intervals + 1)) {
								if (!clear) break;
								var q = opening;
								if (q == null) throw "Opening branch lost its released configuration";
								var travel = from + (press.ramTravel.lower - from) * sample / intervals;
								var fixtures = PressCollisionGeometry.tools(press, travel);
								for (body in PressCollisionGeometry.machineMembers(press, travel, gauge.strokeX, gauge.r, setup.ramTravel)) fixtures.push(body);
								var clearance = new BendingReachClearance(arm, ready, baseFromPress,
									fixtures, PressCollisionGeometry.sheet(sheet, releasedPose), cellFixtures);
								var hit:Null<String> = null;
								try hit = clearance.violation(q) catch (error:Dynamic) { clearance.dispose(); throw error; }
								clearance.dispose();
								if (hit != null) { addFailure(failures, 'Opening sample $sample, ram $travel mm: $hit'); clear = false; }
							}
						}
						if (clear) {
							checked.push(new BendingReachStroke(setup, grip, gauge, joints, margin, wristSine, opening));
							accepted = true;
						}
					}
					if (!accepted) {
						var diagnosis = new SheetDiagnosis("press.robot-grip-reach",
							'No declared starting IK branch clears the sampled stroke: ' + failures.join("; "),
							["wall:" + grip.wall, 'grip:${grip.center.x}/${grip.center.y}/faceA:${grip.faceA}/rotation:${grip.rotation}']);
						result[i] = GripRejected(grip, diagnosis);
						recordFailure(sheet, setup, grip, diagnosis);
					}
			}
		} catch (error:Dynamic) {
			for (clearance in clearances) if (clearance != null) clearance.dispose();
			throw error;
		}
		for (clearance in clearances) if (clearance != null) clearance.dispose();
		return result;
	}

	/** Setup and grip identities belong to this rebuild, never to a saved cache. */
	public function strokeFor(setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke):Null<BendingReachStroke> {
		for (stroke in checked) if (stroke.setup == setup && stroke.grip == grip && stroke.gauge == gauge) return stroke;
		return null;
	}

	/** Keep bounded deepest reach witnesses even when the sequencer fails later on press geometry. */
	public function reachFailures():Array<BendSequenceFailure> return witnesses.copy();
	function recordFailure(sheet:Sheet, setup:BendSetupResult, grip:SheetGrip, diagnosis:SheetDiagnosis):Void {
		var initial = setup.stroke()[0].evaluation;
		var done = [for (bend in sheet.bends()) if (bend.id != setup.bend && initial.bend(bend.id).angle != 0) bend.id];
		done.sort((a:Int, b:Int) -> a < b ? -1 : (a > b ? 1 : 0));
		if (done.length < failureDepth) return;
		if (done.length > failureDepth) { failureDepth = done.length; witnesses.resize(0); }
		var candidate = new BendSequenceFailure(done, setup.bend, setup.station, diagnosis,
			setup.orientation, setup.gaugeEdge, grip);
		for (stored in witnesses) {
			var held = stored.grip, orientation = stored.orientation;
			if (stored.sameReason(candidate) && held != null && orientation != null &&
				held.wall == grip.wall && held.faceA == grip.faceA && held.rotation == grip.rotation &&
				orientation.faceAUp == setup.orientation.faceAUp && orientation.reverse == setup.orientation.reverse &&
				orientation.bedCenter == setup.orientation.bedCenter) return;
		}
		if (witnesses.length < 64) witnesses.push(candidate);
	}

	static function sameBranch(a:Array<Float>, b:Array<Float>):Bool {
		for (i in 0...a.length) if (Math.abs(a[i] - b[i]) > 1e-4) return false;
		return true;
	}
	static function addFailure(failures:Array<String>, reason:String):Void {
		if (failures.indexOf(reason) < 0) failures.push(reason);
	}
	public static function marginFailure(arm:Manipulator, q:Array<Float>):Null<String> {
		var margin = jointMargin(arm, q);
		if (margin < 0.1) return 'Joint margin $margin is below 0.1';
		var conditioning = Math.abs(Math.sin(q[4]));
		if (conditioning < 0.2) return 'Wrist conditioning $conditioning is below 0.2';
		return null;
	}
	public static function jointMargin(arm:Manipulator, q:Array<Float>):Float {
		var margin = 1.0;
		for (i in 0...6) {
			var limit = arm.group.limitsOf(i), span = limit.upper - limit.lower;
			margin = Math.min(margin, Math.min(q[i] - limit.lower, limit.upper - q[i]) / span);
		}
		return margin;
	}
}
