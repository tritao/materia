package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.Sheet;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Geometric stand-in follows its authored wall through the stroke, without exempting contact bodies. */
class GeometricGripCheck implements GripCheck {
  final material:PressMaterialQuery;
  final contact:PressContactQuery;
  public function new(final press:PressGeometry, public final envelope:GripperBox, final prisms:SheetCollisionQuery) {
    if (press == null || envelope == null || prisms == null) {
      throw SheetDiagnosis("press.grip-check",
        "Grip checks need press geometry, an explicit envelope and a collision query");
    }
    material = PressMaterialQuery(prisms);
    contact = PressContactQuery();
  }
  /** Deterministic finite candidates are filtered by full patch support, including interior holes. */
  public function candidates(sheet:Sheet, ?rotations:Array<Float>):Array<SheetGrip> {
    final result:Array<SheetGrip> = [];
    final angles = rotations ?? [0.0];
    for (angle in angles) {
      if (!Math.isFinite(angle))
        throw SheetDiagnosis("press.grip-rotation", "Grip candidate rotations must be finite radians");
    }
    for (wall in sheet.walls()) {
      var lowX = Math.POSITIVE_INFINITY;
      var lowY = Math.POSITIVE_INFINITY;
      var highX = Math.NEGATIVE_INFINITY;
      var highY = Math.NEGATIVE_INFINITY;
      for (loop in wall.outline.loops()) {
        for (segment in loop) {
          for (point in segment.extrema()) {
            lowX = Math.min(lowX, point.x);
            highX = Math.max(highX, point.x);
            lowY = Math.min(lowY, point.y);
            highY = Math.max(highY, point.y);
          }
        }
      }
      for (angle in angles) {
        final cosine = Math.abs(Math.cos(angle));
        final sine = Math.abs(Math.sin(angle));
        final halfX = (envelope.width * cosine + envelope.length * sine) / 2;
        final halfY = (envelope.width * sine + envelope.length * cosine) / 2;
        if (highX - halfX < lowX + halfX || highY - halfY < lowY + halfY) continue;
        final xs = coordinates(lowX + halfX, highX - halfX);
        final ys = coordinates(lowY + halfY, highY - halfY);
        for (x in xs) {
          for (y in ys) {
            for (face in [true, false]) {
              final grip = SheetGrip(wall.id, Vec2(x, y), face, angle);
              if (envelope.supported(sheet, grip)) result.push(grip);
            }
          }
        }
      }
    }
    return result;
  }
  static function coordinates(low:Float, high:Float):Array<Float> return high - low <= 1e-8 ? [low] : [
    low,
    low + (high - low) / 4,
    (low + high) / 2,
    high - (high - low) / 4,
    high
  ];

  /** Share sampled press and stock geometry across all grips tested for the same setup. */
  public function checkCandidates(sheet:Sheet,
      setup:BendSetupResult, grips:Array<SheetGrip>, gauge:BackgaugeStroke):Array<GripCandidateResult> {
    return checkSamples(sheet, setup, grips, gauge, false);
  }

  /** Check the real first-contact pose while the gauge retains registration for a clamp handoff. */
  public function checkClampCandidates(sheet:Sheet,
      setup:BendSetupResult, grips:Array<SheetGrip>, gauge:BackgaugeStroke):Array<GripCandidateResult>
    return checkSamples(sheet, setup, grips, gauge, true);

  function checkSamples(sheet:Sheet,
      setup:BendSetupResult,
      grips:Array<SheetGrip>,
      gauge:BackgaugeStroke,
      clampOnly:Bool):Array<GripCandidateResult> {
    final result:Array<GripCandidateResult> = [];
    final supported:Array<Bool> = [];
    var hasSupported = false;
    for (grip in grips) {
      final fits = envelope.supported(sheet, grip);
      supported.push(fits);
      if (fits) hasSupported = true;
      if (fits) result.push(GripAccepted(grip));
      else result.push(GripRejected(grip,
        SheetDiagnosis("press.grip-support",
        "The entire gripper patch must lie on wall material",
        ["wall:" + grip.wall])));
    }
    if (!hasSupported) return result;
    gauge.validate(setup.registration);
    final station = press.station(setup.station);
    final stroke = setup.stroke();
    if (stroke.length < 2) throw SheetDiagnosis("press.grip-check", "Grip checks need both stroke endpoints");
    final count = clampOnly ? 1 : stroke.length;
    final toolsBySample:Array<Array<PressToolContact>> = [];
    final machineBySample:Array<Array<PressCollisionBody>> = [];
    final materialBySample:Array<Array<Array<PressCollisionBody>>> = [];
    for (sample in 0...count) {
      final pose = stroke[sample];
      final travel = station.ramTravel(pose.depth);
      toolsBySample.push(PressCollisionGeometry.toolContacts(press, travel));
      final machine:Array<PressCollisionBody> = [];
      final positions = if (clampOnly) [gauge.registeredX] else if (sample == 0) gauge.withdrawal()
        else [gauge.strokeX];
      for (x in positions) {
        for (body in PressCollisionGeometry.machineMembers(press,
          travel, x, gauge.r, station.ramTravel(stroke[stroke.length - 1].depth))) {
          machine.push(body);
        }
      }
      machineBySample.push(machine);
      materialBySample.push([]);
    }
    final errors = [0.01, 0.0025, 0.000625];
    final checked:Array<GripCandidateResult> = [];
    for (gripIndex in 0...grips.length) {
      final grip = grips[gripIndex];
      if (!supported[gripIndex]) continue;
      var rejected:Null<SheetDiagnosis> = null;
      for (sample in 0...count) {
        final pose = stroke[sample];
        final box = envelope.at(sheet, pose, grip);
        final obstacle = PressCollisionBody(MachineMember("gripper"), [box], 0);
        for (tool in toolsBySample[sample]) {
          if (contact.exactPrisms([box], tool)) {
            rejected = failure("press.grip-collision", tool.owner, sample, grip);
            break;
          }
        }
        if (rejected != null) break;
        final boxBounds = obstacle.materialBounds();
        final bodies = machineBySample[sample];
        for (body in bodies) {
          if (rejected == null && !PressCollisionBody.apart(boxBounds, body.materialBounds())) {
            for (piece in body.pieces()) {
              if (prisms.overlap(box, piece)) {
                rejected = failure("press.grip-collision", body.owner, sample, grip);
                break;
              }
            }
          }
        }
        if (rejected != null) break;
        var unresolved:Null<PressCollisionBody> = null;
        for (level in 0...errors.length) {
          unresolved = null;
          while (materialBySample[sample].length <= level) {
            materialBySample[sample].push(PressCollisionGeometry.sheet(sheet,
              pose,
              errors[materialBySample[sample].length]));
          }
          for (body in materialBySample[sample][level]) {
            if (PressCollisionBody.apart(boxBounds, body.materialBounds())) continue;
            final overlap = material.overlap(sheet, pose, body, obstacle);
            if (overlap == true) {
              rejected = failure("press.grip-collision", body.owner, sample, grip);
              break;
            }
            if (overlap == null && unresolved == null) unresolved = body;
          }
          if (rejected != null) break;
          if (unresolved == null) break;
        }
        if (rejected != null) break;
        if (unresolved != null) {
          rejected = failure("press.grip-resolution", unresolved.owner, sample, grip);
          break;
        }
      }
      if (rejected == null) checked.push(GripAccepted(grip));
      else checked.push(GripRejected(grip, rejected));
    }
    var checkedIndex = 0;
    for (gripIndex in 0...grips.length) {
      if (supported[gripIndex]) result[gripIndex] = checked[checkedIndex++];
    }
    return result;
  }
  static function failure(code:String, owner:PressCollisionOwner, sample:Int, grip:SheetGrip):SheetDiagnosis {
    final obstacle = PressStrokeCollision.ownerName(owner);
    return SheetDiagnosis(code,
      "Gripper on wall " + grip.wall + " fails against " + obstacle + " at sample " + sample,
      ["wall:" + grip.wall, obstacle, "sample:" + sample]);
  }
}
