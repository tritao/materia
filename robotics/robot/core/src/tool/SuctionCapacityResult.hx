package materia.robot.tool;

/** Worst margins across samples, with the first unsafe sample if any. */
class SuctionCapacityResult {
  /** Null when no moment rating was supplied. */
  public final worstMomentMarginNm:Null<Float>;

  public function new(public final safe:Bool,
      public final firstFailureIndex:Int,
      public final reason:Null<String>,
      public final normalCapacityN:Float,
      public final worstNormalMarginN:Float,
      public final worstShearMarginN:Float,
      worstMomentMarginNm:Null<Float>) {
    this.worstMomentMarginNm = worstMomentMarginNm;
  }
}
