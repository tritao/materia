package materia.process.foam;

/**
 * Resolved portable wire job. Reference meshes survive artifact preparation
 * without becoming visible occurrences or collision bodies.
 */
typedef WireCutJob = {
  var specification:materia.toolpath.foam.SceneWireCutting;
  var stockSources:Array<StockSource>;
  var target:Null<materia.process.foam.StockSource.StockMesh>;
}
