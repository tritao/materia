package materia.machine.pressbrake;

/** A segment's derived bed interval, including the gaps before it. */
class ToolSegmentPlacement {
  public final end:Float;

  public function new(public final segment:ToolSegment, public final start:Float) {
    if (segment == null || !Math.isFinite(start)) throw "Tool placement needs a segment and a finite bed position";
    end = start + segment.length;
    if (!Math.isFinite(end)) throw "Tool placement exceeds the finite bed range";
  }
}
