package materia.machine.pressbrake;

import std.collections.ReadonlyArray;

/** One homogeneous punch or die row. Material length excludes gaps; span includes them. */
class ToolRow {
  final pieces:Array<ToolSegment>;
  final spaces:Array<Float>;
  public var length:Float {
    get {
      var result = 0.0;
      for (segment in pieces) result += segment.length;
      return result;
    }
  }
  public var span:Float {
    get {
      var result = length;
      for (gap in spaces) result += gap;
      return result;
    }
  }
  public final profile:ToolProfile;

  public function new(segments:ReadonlyArray<ToolSegment>, gaps:Array<Float>) {
    if (segments == null || segments.length == 0 || gaps == null
      || gaps.length != segments.length - 1) {
      throw "Tool row needs segments and one gap between each adjacent pair";
    }
    pieces = segments.copy();
    spaces = gaps.copy();
    if (pieces[0] == null) throw "Tool row has a null segment";
    profile = pieces[0].profile;
    for (segment in pieces) {
      if (segment == null || !ToolProfiles.sameSpecification(segment.profile,
        profile)) {
        throw "Tool row segments need the same contact profile";
      }
    }
    for (gap in spaces) {
      if (!Math.isFinite(gap) || gap < 0) throw "Tool row gap must be finite and nonnegative";
    }
    if (!Math.isFinite(span)) throw "Tool row exceeds the finite bed range";
  }

  public function segments():ReadonlyArray<ToolSegment> return pieces;
  public function gaps():ReadonlyArray<Float> return spaces;

  public function placements(offset:Float):Array<ToolSegmentPlacement> {
    if (!Math.isFinite(offset)) throw "Tool row needs a finite bed offset";
    final result:Array<ToolSegmentPlacement> = [];
    var position = offset;
    for (i in 0...pieces.length) {
      final placed = ToolSegmentPlacement(pieces[i], position);
      result.push(placed);
      position = placed.end;
      if (i < spaces.length) position += spaces[i];
    }
    return result;
  }
}
