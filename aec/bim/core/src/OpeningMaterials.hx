package materia.bim.core;

import materia.material.MaterialDef;

/** Optional materials for the independently rendered parts of an opening. */
struct OpeningMaterials {
  public final frame:Null<MaterialDef>;
  public final panel:Null<MaterialDef>;
  public final trim:Null<MaterialDef>;
  public final casing:Null<MaterialDef>;
  public final threshold:Null<MaterialDef>;
}
