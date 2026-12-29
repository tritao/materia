package materia.toolpath.motion;

import materia.toolpath.path.Provenance;

class ToolpathSourceMapEntry {
  public final wire:Null<WireMotionContext>;

  public function new(public final opIndex:Int, public final startDistance:Float, public final endDistance:Float,
      public final provenance:Provenance,
      ?wire:WireMotionContext) {
    this.wire = wire;
  }
}
