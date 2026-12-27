package machinekit.pressbrake.planning;

import cadkit.sheetmetal.Sheet;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** Geometric stand-in follows its authored wall through the stroke, without exempting contact bodies. */
class GeometricGripCheck implements GripCheck {
  public final envelope:GripperBox;
  final press:PressGeometry;
  final prisms:SheetCollisionQuery;
  final material:PressMaterialQuery;
  final contact:PressContactQuery;
  public function new(press:PressGeometry, envelope:GripperBox, prisms:SheetCollisionQuery) {
    if (press == null || envelope == null || prisms == null) {
      throw new SheetDiagnosis("press.grip-check",
        "Grip checks need press geometry, an explicit envelope and a collision query");
    }
    this.press = press;
    this.envelope = envelope;
    this.prisms = prisms;
    material = new PressMaterialQuery(prisms);
    contact = new PressContactQuery();
  }
  /** Deterministic finite candidates are filtered by full patch support, including interior holes. */
  public function candidates(sheet:Sheet, ?rotations:Array<Float>):Array<SheetGrip> {
    var result:Array<SheetGrip> = [];
    var angles = rotations ?? [0.0];
    for (angle in angles) {
      if (!Math.isFinite(angle))
        throw new SheetDiagnosis("press.grip-rotation", "Grip candidate rotations must be finite radians");
    }
    for (wall in sheet.walls()) {
      var lowX = Math.POSITIVE_INFINITY, lowY = Math.POSITIVE_INFINITY;
      var highX = Math.NEGATIVE_INFINITY, highY = Math.NEGATIVE_INFINITY;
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
        var cosine = Math.abs(Math.cos(angle)), sine = Math.abs(Math.sin(angle));
        var halfX = (envelope.width * cosine + envelope.length * sine) / 2;
        var halfY = (envelope.width * sine + envelope.length * cosine) / 2;
        if (highX - halfX < lowX + halfX || highY - halfY < lowY + halfY) continue;
        var xs = coordinates(lowX + halfX, highX - halfX), ys = coordinates(lowY + halfY, highY - halfY);
        for (x in xs) {
          for (y in ys) {
            for (face in [true, false]) {
              var grip = new SheetGrip(wall.id, new Vec2(x, y), face, angle);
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
    var result:Array<GripCandidateResult> = [], supported:Array<Bool> = [], hasSupported = false;
    for (grip in grips) {
      var fits = envelope.supported(sheet, grip);
      supported.push(fits);
      if (fits) hasSupported = true;
      if (fits) result.push(GripAccepted(grip));
      else result.push(GripRejected(grip,
        new SheetDiagnosis("press.grip-support",
        "The entire gripper patch must lie on wall material",
        ["wall:" + grip.wall])));
    }
    if (!hasSupported) return result;
    gauge.validate(setup.registration);
    var station = press.station(setup.station), stroke = setup.stroke();
    if (stroke.length < 2) throw new SheetDiagnosis("press.grip-check", "Grip checks need both stroke endpoints");
    var count = clampOnly ? 1 : stroke.length;
    var toolsBySample:Array<Array<PressToolContact>> = [], machineBySample:Array<Array<PressCollisionBody>> = [];
    var materialBySample:Array<Array<Array<PressCollisionBody>>> = [];
    for (sample in 0...count) {
      var pose = stroke[sample], travel = station.ramTravel(pose.depth);
      toolsBySample.push(PressCollisionGeometry.toolContacts(press, travel));
      var machine:Array<PressCollisionBody> = [];
      var positions = clampOnly ? [gauge.registeredX] : sample == 0 ? gauge.withdrawal() : [gauge.strokeX];
      for (x in positions) {
        for (body in PressCollisionGeometry.machineMembers(press,
          travel, x, gauge.r, station.ramTravel(stroke[stroke.length - 1].depth))) {
          machine.push(body);
        }
      }
      machineBySample.push(machine);
      materialBySample.push([]);
    }
    var errors = [0.01, 0.0025, 0.000625], checked:Array<GripCandidateResult> = [];
    for (gripIndex in 0...grips.length) {
      var grip = grips[gripIndex];
      if (!supported[gripIndex]) continue;
      var rejected:Null<SheetDiagnosis> = null;
      for (sample in 0...count) {
        var pose = stroke[sample], box = envelope.at(sheet, pose, grip);
        var obstacle = new PressCollisionBody(MachineMember("gripper"), [box], 0);
        for (tool in toolsBySample[sample]) {
          if (contact.exactPrisms([box], tool)) {
            rejected = failure("press.grip-collision", tool.owner, sample, grip);
            break;
          }
        }
        if (rejected != null) break;
        var boxBounds = obstacle.materialBounds(), bodies = machineBySample[sample];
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
            var overlap = material.overlap(sheet, pose, body, obstacle);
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
    var obstacle = PressStrokeCollision.ownerName(owner);
    return new SheetDiagnosis(code,
      "Gripper on wall " + grip.wall + " fails against " + obstacle + " at sample " + sample,
      ["wall:" + grip.wall, obstacle, "sample:" + sample]);
  }
}
