package materia.process.foam;

/** Uncentred CAD mesh, metres, retained independently of render/physics preparation. */
typedef StockMesh = {
  var positions:Array<Float>;
  var indices:Array<Int>;
}

/** A declared workpiece's source geometry in its occurrence frame. */
typedef StockSource = {
  var occurrence:String;
  var minimum:Array<Float>;
  var maximum:Array<Float>;
  var center:Array<Float>;
  var density:Float;
  var mesh:StockMesh;
}
