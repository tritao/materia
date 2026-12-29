package materia.machine.assembly;

import materia.cad.Shape;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts.PartBox;

typedef InterferenceSolid = {
  /** Occurrence ID, unique in the check. */
  var id:String;
  /** The occurrence's solid in world millimetres. It stays the caller's: the check works on a clone. */
  var borrow:() -> Shape;
}

/** A solid whose bounds are known without its geometry, which is borrowed only when another solid is near. */
typedef BoundedSolid = {
  /** Occurrence ID, unique in the check. */
  var id:String;
  /** A box containing the solid in world millimetres. */
  var box:() -> PartBox;
  /** As in `InterferenceSolid`. */
  var borrow:() -> Shape;
}

private typedef OpenSolid = {part:Part, box:PartBox}

typedef InterferencePair = {
  var a:String;
  var b:String;
  /** Measured common volume, mm³. */
  var volume:Float;
  /** Volume the pair may share, mm³. Infinite for engagements such as a threaded screw. */
  var allowance:Float;
}

typedef UncheckedPair = {
  var a:String;
  var b:String;
  var reason:String;
}

typedef MissingSolid = {
  var id:String;
  var reason:String;
}

class InterferenceReport {
  /** Pairs sharing more than their allowance. */
  public final interfering:Array<InterferencePair> = [];
  /** Pairs sharing more than the tolerance that their allowance covers. */
  public final allowed:Array<InterferencePair> = [];
  /** Pairs without an answer. Any entry means the check is incomplete. */
  public final unchecked:Array<UncheckedPair> = [];
  /** Occurrences with no usable solid. */
  public final missing:Array<MissingSolid> = [];
  /** Pairs with a measured answer, including clear ones. */
  public var checkedPairs:Int = 0;

  public function new() {}

  public function complete():Bool return unchecked.length == 0 && missing.length == 0;

  /** Only a complete check without interference is clear. */
  public function clear():Bool return complete() && interfering.length == 0;
}

/**
 * Static interference between solids at their current poses. It is advisory and measures volume only: touching parts
 * are clear, and motion between poses is not considered.
 */
class InterferenceCheck {
  /** Shared volume (mm³) treated as numerical noise for any pair. */
  public static inline final VOLUME_TOLERANCE:Float = AssemblyIntegrity.OVERLAP_LIMIT;

  /**
   * Each unordered pair of `solids` once. `allowance` answers the declared volume for a pair, or null. `commonVolume`
   * replaces the boolean, for tests.
   */
  public static function run(solids:Array<InterferenceSolid>, ?allowance:(String, String) -> Null<Float>,
      ?commonVolume:(Part, PartBox, Part, PartBox) -> Float):InterferenceReport {
    final report = InterferenceReport();
    final measure = commonVolume ?? PosedParts.commonVolume;
    final opened:Array<Null<OpenSolid>> = [];
    function release():Void for (solid in opened) solid?.part?.close();
    defer release();
    // A Part owns and closes its shape, so it wraps a clone.
    for (solid in solids) opened.push(open(solid.id, () -> solid.borrow().cloneShape(), report));
    for (i in 0...solids.length) {
      for (j in i + 1...solids.length)
        judge(solids[i].id, opened[i], solids[j].id, opened[j], allowance, measure, report);
    }
    return report;
  }

  /**
   * `moving` against each of `others`, and no other pairs. Every reported pair has `moving` first. Solids whose boxes are
   * apart are clear without borrowing geometry.
   */
  public static function against(moving:BoundedSolid, others:Array<BoundedSolid>,
      ?allowance:(String, String) -> Null<Float>):InterferenceReport {
    return movingGroup([moving], others, allowance);
  }

  /**
   * Each `moving` solid against every `stationary` one and every other moving one, once each, and no stationary pairs.
   * The two sets are disjoint and their IDs unique. Every reported pair has a moving solid first. Solids whose boxes are
   * apart are clear without borrowing geometry.
   */
  public static function movingGroup(moving:Array<BoundedSolid>, stationary:Array<BoundedSolid>,
      ?allowance:(String, String) -> Null<Float>):InterferenceReport {
    final report = InterferenceReport();
    final solids = moving.concat(stationary);
    final boxes = [for (solid in solids) bound(solid, report)];
    // Moving solids stay open for later pairs; a stationary one is closed after its own.
    final opened:Array<Null<OpenSolid>> = [for (_ in moving) null];
    final tried = [for (_ in moving) false];
    function release():Void for (solid in opened) solid?.part?.close();
    defer release();
    function openPlain(index:Int):Null<OpenSolid>
      return open(solids[index].id, () -> plain(solids[index].borrow()), report);
    function openMoving(index:Int):Null<OpenSolid> {
      if (!tried[index]) {
        tried[index] = true;
        opened[index] = openPlain(index);
      }
      return opened[index];
    }
    // Visit each pair once. Only the earlier moving solids can be partners.
    for (second in 0...solids.length) {
      final isMoving = second < moving.length;
      var other:Null<OpenSolid> = null;
      var attempted = false;
      for (first in 0...(isMoving ? second : moving.length)) {
        final a = boxes[first];
        final b = boxes[second];
        if (a == null || b == null) {
          report.unchecked.push({a: solids[first].id, b: solids[second].id, reason: "missing geometry"});
          continue;
        }
        if (PosedParts.apart(a, b)) {
          report.checkedPairs++;
          continue;
        }
        final part = openMoving(first);
        if (!attempted && part != null) {
          attempted = true;
          other = isMoving ? openMoving(second) : openPlain(second);
        }
        judge(solids[first].id, part, solids[second].id, other, allowance, plainVolume, report);
      }
      if (!isMoving && other != null) other.part.close();
    }
    return report;
  }

  /**
   * A new owned copy for measuring only. It has no names, face attributes or construction key, so booleans skip naming
   * and leave no entry in the persistent operation cache for each pose of a drag.
   */
  public static function plain(shape:Shape):Shape {
    final copy = shape.cloneShape();
    copy.setThreadedFaces([]);
    return GeometryNamingPolicy.applyToShape(copy, DisplayOnly).unkeyed("interference-preview");
  }

  /** The box of a borrowed solid. Throws when it holds no solid. */
  public static function boxOf(shape:Shape):PartBox {
    final part = Part(shape.cloneShape());
    defer part.close();
    if (part.isEmpty()) throw Exception("empty geometry");
    return PosedParts.boxOf(part);
  }

  static function plainVolume(first:Part, firstBox:PartBox, second:Part, secondBox:PartBox):Float {
    if (PosedParts.apart(firstBox, secondBox)) return 0;
    final common = first.shape.common(second.shape);
    defer common.close();
    return common.volume();
  }

  static function bound(solid:BoundedSolid, report:InterferenceReport):Null<PartBox> {
    try {
      return solid.box();
    } catch (error:Exception) {
      report.missing.push({id: solid.id, reason: error.message});
      return null;
    }
  }

  /** Take ownership of the shape `make` returns, or report `id` missing. */
  static function open(id:String, make:() -> Shape, report:InterferenceReport):Null<OpenSolid> {
    var part:Null<Part> = null;
    try {
      // The constructor closes a shape it rejects.
      final made = Part(make());
      part = made;
      if (made.isEmpty()) throw Exception("empty geometry");
      return {part: made, box: PosedParts.boxOf(made)};
    } catch (error:Exception) {
      part?.close();
      report.missing.push({id: id, reason: error.message});
      return null;
    }
  }

  static function judge(a:String, first:Null<OpenSolid>, b:String, second:Null<OpenSolid>,
      allowance:Null<(String, String) -> Null<Float>>, measure:(Part, PartBox, Part, PartBox) -> Float,
      report:InterferenceReport):Void {
    if (first == null || second == null) {
      report.unchecked.push({a: a, b: b, reason: "missing geometry"});
      return;
    }
    try {
      final volume = measure(first.part, first.box, second.part, second.box);
      if (!Math.isFinite(volume) || volume < -VOLUME_TOLERANCE) throw Exception("invalid volume " + volume);
      if (volume <= VOLUME_TOLERANCE) {
        report.checkedPairs++;
        return;
      }
      final declared = allowance == null ? null : allowance(a, b);
      if (declared != null && (Math.isNaN(declared) || declared < 0))
        throw Exception("Invalid engagement allowance");
      final limit = declared == null ? VOLUME_TOLERANCE : Math.max(declared, VOLUME_TOLERANCE);
      final pair = {a: a, b: b, volume: volume, allowance: limit};
      if (volume > limit) report.interfering.push(pair);
      else report.allowed.push(pair);
      report.checkedPairs++;
    } catch (error:Exception) {
      report.unchecked.push({a: a, b: b, reason: error.message});
    }
  }
}
