package materia.process.perception;

import materia.process.tool.WeldSensor;
import materia.robot.core.SensorFrame;
import materia.robot.time.ClockMapping;
import materia.robot.time.ClockMappings;
import materia.robot.time.MappedTimestamp;
import materia.spatial.Vec3;
import std.Int64;

/** Optional freshness, corridor, sensor, frame, and calibration settings for `ContactSearch`. */
typedef ContactSearchOptions = {
  ?maxAgeSeconds:Float,
  ?lateralTolerance:Float,
  ?contactOffset:Float,
  ?sensorKind:String,
  ?coordinateFrame:String,
  ?calibratedError:Float,
  ?maximumOvershoot:Float
}

/** Bounded contact probing policy. Motion and joint FK remain with the caller. */
class ContactSearch {
  public final direction:Vec3;
  public final maxAgeNs:Int64;
  public final lateralTolerance:Float;
  /** Calibrated distance from the sensing threshold to the material, along the search direction. */
  public final contactOffset:Float;
  /** Maximum measured contact travel past the nominal endpoint while fresh feedback is stopping the servo. */
  public final maximumOvershoot:Float;
  final sensorKind:String;
  final coordinateFrame:String;
  final calibratedError:Float;
  public private(set) var contact:Null<Vec3> = null;
  public private(set) var measurement:Null<ContactMeasurement> = null;
  public private(set) var failure:Null<String> = null;
  var began:Null<Int64> = null;
  var previous:Null<Int64> = null;
  var sequence:Null<Int64> = null;
  var sampleTime:Null<Int64> = null;
  var endpointReachedAt:Null<Int64> = null;
  var armed = false;
  var awaitingEndpointContact = false;
  var jointClock:Null<String> = null;
  var sensorClock:Null<String> = null;

  public function new(public final origin:Vec3,
      direction:Vec3,
      public final distance:Float,
      public final speed:Float,
      ?options:ContactSearchOptions) {
    final maxAgeSeconds = options?.maxAgeSeconds ?? 0.02;
    final lateralTolerance = options?.lateralTolerance ?? 0.002;
    final contactOffset = options?.contactOffset ?? 0.0;
    final sensorKind = options?.sensorKind ?? WeldSensor.KIND;
    final coordinateFrame = options?.coordinateFrame ?? "root";
    final calibratedError = options?.calibratedError ?? 0.0;
    final maximumOvershoot = options?.maximumOvershoot ?? 0.0;
    if (origin == null || direction == null || !Math.isFinite(direction.norm())
      || direction.norm() < 1e-12 || !Math.isFinite(distance) || !(distance > 0) || !Math.isFinite(speed)
      || !(speed > 0) || !Math.isFinite(maxAgeSeconds) || !(maxAgeSeconds > 0) || !Math.isFinite(lateralTolerance)
      || !(lateralTolerance > 0) || !Math.isFinite(contactOffset) || contactOffset < 0
      || contactOffset > lateralTolerance || (sensorKind != WeldSensor.KIND && sensorKind != "tool_contact")
      || coordinateFrame == null || coordinateFrame == "" || !Math.isFinite(calibratedError)
      || calibratedError < 0 || !Math.isFinite(maximumOvershoot) || maximumOvershoot < 0 || maximumOvershoot > speed
      * maxAgeSeconds) {
      throw "Contact search needs finite geometry, positive bounds and a calibrated contact offset";
    }
    this.direction = direction.normalized();
    this.maxAgeNs = Int64.fromFloat(maxAgeSeconds * 1e9);
    this.lateralTolerance = lateralTolerance;
    this.contactOffset = contactOffset;
    this.sensorKind = sensorKind;
    this.coordinateFrame = coordinateFrame;
    this.calibratedError = calibratedError;
    this.maximumOvershoot = maximumOvershoot;
  }

  public function running():Bool return contact == null && failure == null;
  public function velocity():Vec3 return (running()
    && armed && !awaitingEndpointContact) ? direction.scale(speed) : Vec3();
  public function cancel():Void if (running()) failure = "contact search cancelled";
  function fail(reason:String):Void {
    failure = reason;
    armed = false;
  }

  /** Point is measured joint FK on now's clock; the maximum sensor skew bounds contact-position error. */
  public function observe(now:Int64, clock:String, point:Vec3, frame:Null<SensorFrame>, ?mappings:ClockMappings):Void {
    if (!running()) return;
    if (clock == null || clock == "" || clock == "unspecified" || (jointClock != null && jointClock != clock)) {
      fail("contact search joint clock is unknown or changed epoch");
      return;
    }
    jointClock = clock;
    if (previous != null && now <= previous) {
      fail("contact search clock did not advance");
      return;
    }
    previous = now;
    if (began == null) began = now;
    if (frame == null || frame.kind != sensorKind
      || frame.sourceTimestampNs < Int64.ofInt(0) || frame.sourceClockId == "unspecified" || frame.sourceClockId == null
      || frame.sourceClockId == "" || (sensorClock != null && sensorClock != frame.sourceClockId)) {
      fail("contact search needs fresh feedback on its declared sensor and joint clocks");
      return;
    }
    final mapped:Null<MappedTimestamp> = frame.sourceClockId == clock ? MappedTimestamp(frame.sourceTimestampNs,
      Int64.ofInt(0)) : mappings?.map(frame.sourceTimestampNs,
      frame.sourceClockId,
      clock);
    if (mapped == null) {
      fail("contact search needs a valid sensor-to-joint clock mapping");
      return;
    }
    final earliest = ClockMapping.checkedSubtract(mapped.valueNs, mapped.errorBoundNs);
    final latest = ClockMapping.checkedAdd(mapped.valueNs, mapped.errorBoundNs);
    final age = earliest == null ? null : ClockMapping.checkedSubtract(now, earliest);
    // The whole timestamp interval must precede FK and lie within the age budget.
    // Thus mapping uncertainty counts toward the same speed*age contact-position bound.
    if (earliest == null || latest == null || age == null) {
      fail("contact search sensor timestamp interval overflowed while checking freshness");
      return;
    }
    if (latest > now || age > maxAgeNs) {
      final reason = latest > now ? "extends beyond joint FK time" : "exceeds the maximum age";
      fail('contact search sensor interval [${Int64.toStr(earliest)}, ${Int64.toStr(latest)}] ns $reason '
        + '(joint FK ${Int64.toStr(now)} ns, maximum age ${Int64.toStr(maxAgeNs)} ns)');
      return;
    }
    sensorClock = frame.sourceClockId;
    final values = [for (i in 0...frame.values.length) frame.values.get(i)];
    var touching = false;
    if (sensorKind == WeldSensor.KIND) {
      if (!WeldSensor.valid(values)) {
        fail("contact search received invalid welding feedback");
        return;
      }
      final reading = WeldSensor.reading(values);
      if (reading.arc || reading.fault != 0 || reading.currentA > 0) {
        fail("contact search requires the arc off and the welder free of faults");
        return;
      }
      touching = reading.touch;
    } else {
      if (frame.image != null || values.length != 1 || (values[0] != 0.0 && values[0] != 1.0)) {
        fail("contact search received invalid digital tool-contact feedback");
        return;
      }
      touching = values[0] == 1.0;
    }
    if (point == null) {
      fail("contact search needs measured joint FK");
      return;
    }
    final delta = point.sub(origin);
    final depth = delta.dot(direction);
    final lateral = delta.sub(direction.scale(depth)).norm();
    if (lateral > lateralTolerance || depth < -lateralTolerance || depth > distance + maximumOvershoot) {
      fail('contact search left its bounded probe corridor (lateral $lateral m / $lateralTolerance m, axial $depth m / ${distance + maximumOvershoot} m)');
      return;
    }
    final previousSeq = sequence;
    final previousTime = sampleTime;
    if (previousSeq != null && (frame.sequence < previousSeq
      || (previousTime != null && mapped.valueNs < previousTime))) {
      fail("contact search feedback moved backwards");
      return;
    }
    final startedAt = began;
    if (startedAt != null && now - startedAt > Int64.fromFloat((distance / speed + 2.0) * 1e9)) {
      fail("contact search exhausted its time bound without touch");
      return;
    }
    final fresh = previousSeq == null || frame.sequence > previousSeq;
    if (fresh) {
      if (previousTime != null && mapped.valueNs <= previousTime) {
        fail("contact search feedback timestamp did not advance");
        return;
      }
      sequence = frame.sequence;
      sampleTime = mapped.valueNs;
      if (!armed && touching) {
        fail("contact search began with the probe already touching");
        return;
      }
      if (touching) {
        final hit = point.add(direction.scale(contactOffset));
        contact = hit;
        final lagNs = now - mapped.valueNs;
        final uncertainty = calibratedError + speed * Int64.toFloat(Int64.add(lagNs, mapped.errorBoundNs)) * 1e-9;
        measurement = ContactMeasurement({
          sensorId: frame.sensorId,
          sensorFrame: frame.frameId,
          sensorKind: frame.kind,
          coordinateFrame: coordinateFrame,
          sequence: frame.sequence,
          sourceTimestampNs: frame.sourceTimestampNs,
          sourceClockId: frame.sourceClockId,
          jointTimestampNs: mapped.valueNs,
          clockErrorNs: mapped.errorBoundNs,
          point: hit,
          uncertaintyMeters: uncertainty
        });
        armed = false;
        return;
      }
      armed = true;
    }
    if (depth >= distance) {
      if (maximumOvershoot <= 0) {
        fail('contact search exhausted its distance bound without touch (measured axial depth $depth m, nominal bound $distance m)');
        return;
      }
      if (endpointReachedAt == null) endpointReachedAt = now;
      awaitingEndpointContact = true;
      if (now - endpointReachedAt
        >= maxAgeNs) {
        fail('contact search found no fresh touch within its bounded endpoint wait (measured axial depth $depth m, nominal bound $distance m, maximum contact stopping allowance $maximumOvershoot m)');
      }
    }
  }
}
