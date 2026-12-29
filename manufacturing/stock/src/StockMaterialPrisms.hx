package materia.stock;

typedef StockMaterialPrism = {
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
  final loZ:Array<Float>;
  final hiZ:Array<Float>;
}

/**
  8-vertex vertical convex prism enclosure of Z-represented material. Each
  prism covers [minX, maxX] x [minY, maxY] with planar bottom and top faces;
  flat patches have constant loZ/hiZ. Every column interval is enclosed at all
  four corners, outward axial growth stays within axialMargin and at most a
  quarter of any adjacent axial gap, and transverse holes stay empty.
 **/
typedef StockMaterialPrisms = {
  final prisms:Array<StockMaterialPrism>;
  final axialMargin:Float;
  final gridMargin:Float;
  final work:Int;
}
