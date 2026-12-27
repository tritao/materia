package app.simulation;

/**
 * Resolved portable wire job. Reference meshes survive artifact preparation
 * without becoming visible occurrences or collision bodies.
 */
typedef WireCutJob = {
  var specification:materia.project.SceneWireCutting;
  var stockSources:Array<StockSource>;
  var target:Null<app.simulation.StockSource.StockMesh>;
}
