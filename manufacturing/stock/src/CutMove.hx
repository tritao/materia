package materia.stock;

import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

/** One tool motion through the stock, with where it came from. */
class CutMove {
  /** Rapid moves should not touch stock; cutting them is a diagnostic. */
  public var rapid:Bool {
    get return kind == Rapid || kind == Link || kind == Retract;
  }
  /** Index of the source operation in the program's op list. */
  public final opIndex:Int;
  public final operationId:Null<String>;
  public final featureRef:Null<String>;
  public final toolId:Int;

  public function new(public final tool:Tool, public final motion:CutMotion, public final kind:MoveKind, opIndex:Int,
      public final provenance:Provenance) {
    if (tool == null || motion == null || provenance == null) throw "cut move needs a tool, motion and provenance";
    this.opIndex = opIndex;
    this.operationId = provenance.operationId;
    this.featureRef = provenance.featureRef;
    this.toolId = tool.number;
  }
}
