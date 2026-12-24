package robotkit.time;

import nativekit.ffi.NativeKit;
import std.Int64;

/** Endpoint-owned clock identity. A restarted time line is a new epoch, never an implicit mapping. */
class SourceClock {
  @:processWide("ordinals unique in the process, under instanceMutex")
  static var nextInstance:Int = 0;
  @:processWide("guards nextInstance")
  static final instanceMutex = new std.thread.Mutex();
  final name:String;
  var epoch:Int = 0;
  var cachedId:String;
  var previous:Null<Int64> = null;

  public function new(domain:String) {
    if (domain == null
      || domain.length == 0 || domain == "unspecified") throw "Source clock needs an authoritative domain";
    // Clock IDs cross robotd/recording boundaries. Haxeon's default random generator uses an unseeded
    // process PRNG, so it cannot supply an owner token. Include owner time, PID and
    // a local ordinal; nanoseconds distinguish creations even at coarse wall-clock resolution.
    instanceMutex.acquire();
    var ordinal = ++nextInstance;
    instanceMutex.release();
    var owner = std.time.Clock.unixTime() + "|" + (#if wasm 0 #else std.process.Environment.id() #end) + "|"
      + Int64.toStr(NativeKit.nk_time_now_ns()) + "|" + ordinal;
    name = domain + "." + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(owner)).toHex();
    cachedId = name + "." + epoch;
  }

  public function id():String return cachedId;

  /** The owner explicitly reports a successful reset, even when subsequent timestamps repeat. */
  public function beginEpoch():Void {
    epoch++;
    cachedId = name + "." + epoch;
    previous = null;
  }

  /** Native observations are ordered by the runtime. A backward source timestamp starts a new epoch. */
  public function observe(timestampNs:Int64):Void {
    if (timestampNs < Int64.ofInt(0)) throw "Source clock timestamp must be nonnegative";
    if (previous != null && timestampNs < cast(previous, Int64)) beginEpoch();
    previous = timestampNs;
  }
}
