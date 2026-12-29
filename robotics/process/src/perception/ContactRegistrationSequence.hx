package materia.process.perception;

import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.process.perception.ContactRegistration.ContactRegistrationResult;
import materia.process.perception.ContactRegistration.PlaneContact;
import materia.spatial.Vec3;

/** Prepared probes on one nominal work-frame plane; all lengths are in metres. */
class ContactRegistrationStage {
  public final normal:Vec3;
  public final offset:Float;
  public final probes:Array<ContactProbeRequest>;
  /** Checked entry posture for this stage; null uses the saved registration start. */
  public var entryJoints:Null<Array<Float>> {
    get return checkpoint?.copy();
  }
  final checkpoint:Null<Array<Float>>;
  public function new(normal:Vec3,
      offset:Float,
      probes:Array<ContactProbeRequest>,
      entryJoints:Null<Array<Float>> = null) {
    if (normal == null || !Math.isFinite(normal.norm()) || normal.norm() < 1e-12 || !Math.isFinite(offset)
      || probes == null || probes.length == 0) {
      throw "Contact registration stage needs a plane and prepared probes";
    }
    for (probe in probes) {
      if (probe == null) throw "Contact registration stage has a missing probe";
    }
    if (entryJoints != null) {
      for (joint in entryJoints) {
        if (!Math.isFinite(joint))
          throw "Contact registration entry has a non-finite joint";
      }
    }
    this.normal = normal.normalized();
    this.offset = offset / normal.norm();
    this.probes = probes.copy();
    checkpoint = entryJoints?.copy();
  }
}

/** Measured 3-2-1 registration policy; selection receives only CAD/observed uncertainty, never physical work poses. */
class ContactRegistrationSequence {
  /** Typed source observations retained with the accepted pose for downstream uncertainty checks. */
  public var measurements:Array<ContactMeasurement> {
    get return observedMeasurements.copy();
  }
  public private(set) var result:Null<ContactRegistrationResult> = null;
  final contacts:Array<PlaneContact> = [];
  final observedMeasurements:Array<ContactMeasurement> = [];
  final normals:Array<Vec3> = [];
  var stage:Null<ContactRegistrationStage> = null;
  var index = 0;
  var started = false;
  public private(set) var stageTransitionPending = false;

  /** The selected CAD plane and its checked probes, while the sequence works on that plane. */
  public function activeStage():Null<ContactRegistrationStage> return stage;

  public function new(public final envelope:ContactPoseEnvelope,
      final select:(Int, Array<Vec3>, ContactPoseEnvelope) -> ContactRegistrationStage) {
    if (envelope == null
      || select == null) {
      throw "Contact registration needs bounded uncertainty and a CAD probe selector";
    }
  }

  public function start():ContactProbeRequest {
    if (started) throw "Contact registration sequence cannot be reused";
    started = true;
    return selectStage();
  }

  function selectStage():ContactProbeRequest {
    final count = 3 - normals.length;
    final selected = select(count, normals.copy(), envelope);
    if (selected == null
      || selected.probes.length != count) {
      throw 'Contact registration needs exactly $count probes in this stage';
    }
    if ((normals.length == 1 && normals[0].cross(selected.normal).norm() < 1e-3)
      || (normals.length == 2 && Math.abs(normals[0].cross(normals[1]).dot(selected.normal))
      < 1e-3)) {
      throw "Contact registration stages need independent plane normals";
    }
    stage = selected;
    index = 0;
    stageTransitionPending = false;
    return selected.probes[0];
  }

  /** Select the next plane from completed measurements; the runner then follows its checked entry. */
  public function selectNextStage():ContactProbeRequest {
    if (!started
      || !stageTransitionPending || result != null) {
      throw "Contact registration has no pending plane transition";
    }
    return selectStage();
  }

  /** Production observations retain sensor identity, units, frame, acquisition time and error bound. */
  public function observeMeasurement(measurement:ContactMeasurement):Null<ContactProbeRequest> {
    if (!started || stage == null
      || result != null || measurement == null) {
      throw "Contact registration has no pending typed observation";
    }
    if (measurement.unit != "m"
      || measurement.coordinateFrame == "" || (measurement.sensorKind != materia.process.tool.WeldSensor.KIND
      && measurement.sensorKind != "tool_contact") || measurement.uncertaintyMeters > envelope.measurementError) {
      throw 'Contact registration measurement "${measurement.sensorId}" has unsupported units, frame or uncertainty';
    }
    if (observedMeasurements.length > 0) {
      final previous = observedMeasurements[observedMeasurements.length - 1];
      if (measurement.sensorId != previous.sensorId || measurement.sensorKind != previous.sensorKind
        || measurement.sensorFrame != previous.sensorFrame || measurement.coordinateFrame != previous.coordinateFrame
        || measurement.sourceClockId != previous.sourceClockId
        || measurement.unit != previous.unit || measurement.sequence <= previous.sequence
        || measurement.sourceTimestampNs <= previous.sourceTimestampNs
        || measurement.jointTimestampNs <= previous.jointTimestampNs) {
        throw 'Contact registration measurement "${measurement.sensorId}" is ambiguous or inconsistent with the accepted source stream';
      }
    }
    observedMeasurements.push(measurement);
    return observePoint(measurement.point);
  }

  function observePoint(measured:Vec3):Null<ContactProbeRequest> {
    final active = stage;
    if (active == null) throw "Contact registration has no active stage";
    contacts.push(PlaneContact(active.normal, active.offset, measured));
    index++;
    if (index < active.probes.length) return active.probes[index];
    envelope.refine(contacts);
    normals.push(active.normal);
    stage = null;
    index = 0;
    if (normals.length < 3) {
      stageTransitionPending = true;
      return null;
    }
    // The free six-axis fit is provisional. Contact error inside its budget can carry it past the authored chassis bounds
    // though the chassis is within them, so the envelope alone decides: it admits only a pose inside those bounds that
    // satisfies every observation.
    final fitted = ContactRegistration.fit(contacts,
      envelope.nominalWork,
      envelope.measurementError,
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY);
    fitted.require();
    final bounded = envelope.constrainWorkFrame(fitted.estimate);
    if (bounded == null) {
      throw 'Contact registration fit lies outside the retained chassis pose-error bounds '
        + '(${envelope.describeWorkFrame(fitted.estimate)}; fit residual ${fitted.maxResidual} m)';
    }
    final correction = envelope.nominalWork.inverse().compose(bounded);
    result = ContactRegistrationResult(bounded,
      correction,
      fitted.rank,
      envelope.maximumPlaneResidual(bounded),
      true,
      null);
    return null;
  }
}
