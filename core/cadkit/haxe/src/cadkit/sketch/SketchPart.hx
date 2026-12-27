package cadkit.sketch;

/**
  Constraints that share variables, directly or through each other, and the
  variables they reach, both ascending. `position`/`first` describe the
  envelope of its normal matrix under a reverse Cuthill-McKee ordering (local
  index → row, and each row's first structurally nonzero column); they are
  filled on first use, since a part reused from a previous solve never needs
  them. `envelope` is the solve's storage for that matrix.
 */
class SketchPart {
  public final id:Int;
  public final constraints:Array<Int> = [];
  public final variables:Array<Int> = [];
  public var position:Array<Int> = [];
  public var first:Array<Int> = [];
  public var ordered:Bool = false;
  public var envelope:Array<Array<Float>> = [];

  public function new(id:Int) {
    this.id = id;
  }
}
