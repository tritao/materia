package stockkit;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.path.ToolpathFrame;
import toolpathkit.path.ToolpathProgram;

/** Builds stock moves from a controller-independent toolpath. */
class CutMoves {
  /**
    Tool-tip moves in the workpiece frame: each programmed point is placed by
    its setup's work origin, the active G43 length and the loaded tool's own
    length (see `ToolpathFrame`), less the optional stock origin. Moves made
    before any tool change are skipped: there is no tool in the spindle to
    simulate.

    With `turn`, a program that positions a rotary joint cuts in the frame
    `turn` gives for that joint and position: the moves after it, placed as
    above, are coordinates in that frame of the workpiece, as an indexed
    rotary axis presents them. Before any such position they are not turned.
  **/
  public static function fromProgram(program:ToolpathProgram,
      ?workOrigin:Vec3,
      ?turn:(joint:String, position:Float) -> CutFrame):Array<CutMove> {
    var stockOrigin = workOrigin == null ? new Vec3(0, 0, 0) : workOrigin;
    var frame = ToolpathFrame.of(program);
    var moves:Array<CutMove> = [];
    var ops = program.ops;
    var turned:Null<CutFrame> = null;
    for (index in 0...ops.length) {
      var op = ops[index];
      frame.advance(op);
      switch op {
        case Move(_, Ruled(_, _), _, _, provenance), MachineMove(_, Ruled(_, _), _, _, provenance):
          throw 'stock operation ${provenance.operationId == null ? '${provenance.line}' : provenance.operationId}: ruled paths need wire-frame projection and swept slabs';
        case PositionJoint(joint, position, _):
          if (turn != null) turned = turn(joint, position);
        case Move(kind, geometry, _, _, provenance):
          var tool = frame.tool();
          if (tool == null) continue;
          var origin = frame.setup.workOrigin;
          var placed = GeometryOffset.translate(geometry,
            [origin.x - stockOrigin.x, origin.y - stockOrigin.y, origin.z - stockOrigin.z + frame.tipShift()]);
          moves.push(new CutMove(tool,
            turned == null ? Path(placed) : Framed(placed, turned),
            kind,
            index,
            provenance));
        case MachineMove(Rapid, _, _, _, _), MachineMove(Link, _, _, _, _), MachineMove(Retract, _, _, _, _):
        // Machine travel does not remove stock in the current work setup.
        case MachineMove(_, _, _, _, _):
          throw "stock simulation needs a setup transform for machine-coordinate cuts";
        case _:
      }
    }
    return moves;
  }
}
