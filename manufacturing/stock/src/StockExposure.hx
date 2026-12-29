package materia.stock;

typedef StockExposureInterval = {
  final from:Float;
  final to:Float;
}

/**
  Axial material coverage in a selected dexel grid's column representation.
  gridMargin is the transverse half-diagonal of a column, in stock units.
  Length and fractions describe the caller's finite segment, including gaps.
 **/
typedef StockExposure = {
  final axis:StockAxis;
  final gridMargin:Float;
  final intervals:Array<StockExposureInterval>;
  final coveredLength:Float;
  final work:Int;
}

/**
  A bounded exposure query could not finish. Callers with buffered cuts may
  flush them and retry against material alone without hiding other errors.
 **/
class StockExposureLimit extends Exception {
  public function new() super("Stock exposure exceeded its work or output limit");
}
