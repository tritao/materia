package materia.stock;

/**
  Material along a ray between heights `lo` and `hi`. Each end keeps the
  outward normal of the material there and the source of the move that made
  it: an index into the stock's move history, or `Stock.ORIGINAL` for
  surfaces no move has touched.
 **/
class StockInterval {

  public function new(public final lo:Float, public final hi:Float, public final loSource:Int,
      public final hiSource:Int, public final loNormal:Array<Float>, public final hiNormal:Array<Float>) {}
}
