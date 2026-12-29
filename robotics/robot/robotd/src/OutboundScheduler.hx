package robotd;

import haxeon.platform.interop.TransportInterop;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.StreamSubscription;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import std.Int64;

/** The sole outbound RKF1 family classification. New families register here. */
class OutboundPolicy {
  public static function capabilities():Array<String> {
    return [OutboundFamily.Essential, OutboundFamily.Sensor, OutboundFamily.Camera, OutboundFamily.Observation];
  }

  public static function family(messageType:Int):OutboundFamily {
    if (messageType == RobotMessageType.SensorFrame) return OutboundFamily.Sensor;
    if (messageType == RobotMessageType.CameraFrame) return OutboundFamily.Camera;
    if (messageType == RobotMessageType.ImageDetectionObservation) return OutboundFamily.Observation;
    return OutboundFamily.Essential;
  }
}

private class BulkSlot {
  public function new(public final key:String, public final family:OutboundFamily, public var frame:RobotFrame) {}
}

/** Per-session latest-wins queue. The transport writer remains the only I/O thread. */
class OutboundScheduler {
  public static inline final MIN_ESSENTIAL_RESERVE:Int = 65536;
  final budgetBytes:Int;
  final capacityBytes:Int;
  final slots:Map<String, BulkSlot> = Map<String, BulkSlot>();
  final keys:Array<String> = [];
  final lastSequence:Map<String, Int64> = Map<String, Int64>();
  final drops:Map<String, Int> = Map<String, Int>();
  final loggedDrops:Map<String, Int> = Map<String, Int>();
  final oversizeLogged:Map<String, Bool> = Map<String, Bool>();
  var sequenceResets:Int = 0;
  var loggedSequenceResets:Int = 0;
  final rates:Map<String, Float> = Map<String, Float>();
  final lastOfferNs:Map<String, Int64> = Map<String, Int64>();
  final lastSentNs:Map<String, Int64> = Map<String, Int64>();
  var legacy:Bool = true;
  var nextKey:Int = 0;
  var lastLogNs:Int64 = Int64.ofInt(0);

  public function new(final transport:TransportHandle, budgetBytes:Int = 0) {
    final capacity = Int64.toInt(TransportInterop.sendQueue(transport).capacity);
    capacityBytes = capacity;
    this.budgetBytes = budgetBytes == 0 ? (capacity / 2).toInt() : budgetBytes;
    if (capacity <= MIN_ESSENTIAL_RESERVE || this.budgetBytes <= 0 || this.budgetBytes
      > capacity - MIN_ESSENTIAL_RESERVE) {
      throw "bulk send budget must leave the minimum essential reserve";
    }
  }

  public function dropCount(family:OutboundFamily):Int {
    final value = drops.get(family);
    return value ?? 0;
  }

  public function configure(subscriptions:Array<StreamSubscription>):Void {
    final validated:Map<String, Float> = Map<String, Float>();
    if (subscriptions != null) {
      for (item in subscriptions) {
        if (item == null
          || item.maxRateHz < 0 || !Math.isFinite(item.maxRateHz)) {
          throw "invalid RKF1 stream subscription";
        }
        if (item.family == OutboundFamily.Essential || item.family == OutboundFamily.Sensor
          || item.family == OutboundFamily.Camera || item.family == OutboundFamily.Observation) {
          validated.set(item.family,
            item.maxRateHz);
        }
      }
    }
    rates.clear();
    lastOfferNs.clear();
    lastSentNs.clear();
    legacy = subscriptions == null || subscriptions.length == 0;
    if (legacy) return;
    for (family => value in validated) rates.set(family, value);
    // A repeated Hello cannot leave unsubscribed bulk data queued.
    for (key in keys.copy()) {
      final slot = slots.get(key);
      if (slot != null && !subscribed(slot.family)) {
        slots.remove(key);
        keys.remove(key);
      }
    }
    nextKey = 0;
  }

  public function subscribed(family:OutboundFamily):Bool {
    return family == OutboundFamily.Essential || legacy || rates.exists(family);
  }

  /** Records each sensor sequence even when filtered, so old frames are not retried. */
  public function shouldOffer(family:OutboundFamily, sensorId:String, sequence:Int64, nowNs:Int64):Bool {
    final key = family + ":" + sensorId;
    if (!accepts(family, sensorId, sequence)) return false;
    if (!subscribed(family)) {
      rememberSequence(key, sequence);
      return false;
    }
    final rate = rates.get(family);
    if (rate != null && rate > 0) {
      final previous = lastOfferNs.get(key);
      final interval = 1000000000.0 / rate;
      if (!slots.exists(key) && previous != null && Int64.toFloat(Int64.sub(nowNs, previous)) < interval) {
        rememberSequence(key, sequence);
        return false;
      }
      if (previous == null) lastOfferNs.set(key, nowNs);
      else if (!slots.exists(key)) {
        final elapsed = Int64.toFloat(Int64.sub(nowNs, previous));
        final steps = Math.ffloor(elapsed / interval);
        lastOfferNs.set(key, Int64.add(previous, Int64.fromFloat(steps * interval)));
      }
    }
    return true;
  }

  public function accepts(family:OutboundFamily, sensorId:String, sequence:Int64):Bool {
    final previous = lastSequence.get(family + ":" + sensorId);
    return previous == null || Int64.compare(sequence, previous) != 0;
  }

  function rememberSequence(key:String, sequence:Int64):Void {
    final previous = lastSequence.get(key);
    if (previous != null && Int64.compare(sequence, previous) < 0) {
      sequenceResets++;
      lastOfferNs.remove(key);
      lastSentNs.remove(key);
    }
    lastSequence.set(key, sequence);
  }

  public function offer(family:OutboundFamily, sensorId:String, sequence:Int64, frame:RobotFrame):Void {
    if (OutboundPolicy.family(frame.messageType) != family) throw "outbound frame family does not match its policy";
    if (family == OutboundFamily.Essential) throw "essential frames cannot enter bulk scheduler";
    final key = family + ":" + sensorId;
    if (!accepts(family, sensorId, sequence)) return;
    final oldKey = (family == OutboundFamily.Camera ? OutboundFamily.Sensor : OutboundFamily.Camera) + ":" + sensorId;
    final old = family == OutboundFamily.Observation ? null : slots.get(oldKey);
    if (old != null) {
      slots.remove(oldKey);
      final oldIndex = keys.indexOf(oldKey);
      if (oldIndex >= 0) {
        keys.splice(oldIndex, 1);
        if (oldIndex < nextKey) nextKey--;
      }
      countDrop(old.family);
    }
    rememberSequence(key, sequence);
    final slot = slots.get(key);
    if (slot == null) {
      slots.set(key, BulkSlot(key, family, frame));
      keys.push(key);
    } else {
      slot.frame = frame;
      countDrop(family);
    }
  }

  /** False means a non-capacity transport failure; the caller closes the session. */
  public function flush(maxFrames:Int = 64):Bool {
    var attempts = keys.length;
    var sent = 0;
    while (attempts > 0 && keys.length > 0) {
      if (sent >= maxFrames) break;
      attempts--;
      if (nextKey >= keys.length) nextKey = 0;
      final key = keys[nextKey];
      final slot = slots.get(key);
      if (slot == null) throw "outbound slot index is inconsistent";
      final rate = rates.get(slot.family);
      final lastSent = lastSentNs.get(key);
      final nowNs = NativeKit.nk_time_now_ns();
      if (rate != null && rate > 0 && lastSent != null && Int64.toFloat(Int64.sub(nowNs,
        lastSent)) < 1000000000.0 / rate) {
        nextKey++;
        continue;
      }
      final queue = TransportInterop.sendQueue(transport);
      var frameBytes = RobotFrame.HEADER_BYTES + slot.frame.payload.length;
      for (attachment in slot.frame.attachments) frameBytes += 4 + attachment.length;
      if (frameBytes > capacityBytes - MIN_ESSENTIAL_RESERVE) {
        countDrop(slot.family);
        if (!oversizeLogged.exists(key)) {
          oversizeLogged.set(key, true);
          println('robotd: oversized outbound ${slot.family} frame $key ($frameBytes bytes) dropped');
        }
        slots.remove(key);
        keys.splice(nextKey, 1);
        continue;
      }
      if (Int64.compare(queue.queuedBytes, Int64.ofInt(budgetBytes)) >= 0
        || Int64.compare(Int64.add(queue.queuedBytes, Int64.ofInt(frameBytes)),
        Int64.ofInt(capacityBytes - MIN_ESSENTIAL_RESERVE)) > 0) {
        nextKey++;
        continue;
      }
      final result = TransportInterop.sendStatus(transport, slot.frame.encode());
      if (result == Result.ErrorQueueFull) {
        nextKey++;
        continue;
      }
      if (result != Result.Ok) return false;
      if (rate != null && rate > 0) {
        if (lastSent == null) {
          lastSentNs.set(key, nowNs);
        }
        else {
          final interval = 1000000000.0 / rate;
          final elapsed = Int64.toFloat(Int64.sub(nowNs, lastSent));
          final steps = Math.ffloor(elapsed / interval);
          lastSentNs.set(key, Int64.add(lastSent, Int64.fromFloat(steps * interval)));
        }
      }
      sent++;
      slots.remove(key);
      keys.splice(nextKey, 1);
      // The next key now occupies this position; the next flush starts there.
    }
    return true;
  }

  public function logDrops(nowNs:Int64, sessionId:Int64):Void {
    if (Int64.compare(Int64.sub(nowNs, lastLogNs), Int64.ofInt(1000000000)) < 0) return;
    lastLogNs = nowNs;
    final parts:Array<String> = [];
    for (family in [OutboundFamily.Sensor, OutboundFamily.Camera, OutboundFamily.Observation]) {
      final total = dropCount(family);
      final logged = loggedDrops.get(family);
      final delta = total - (logged ?? 0);
      if (delta > 0) parts.push('$family=$delta');
      loggedDrops.set(family, total);
    }
    if (sequenceResets > loggedSequenceResets) {
      parts.push('sequence_resets=${sequenceResets - loggedSequenceResets}');
      loggedSequenceResets = sequenceResets;
    }
    if (parts.length > 0) println('robotd: session $sessionId outbound ' + parts.join(' '));
  }

  function countDrop(family:OutboundFamily):Void {
    drops.set(family, dropCount(family) + 1);
  }
}
