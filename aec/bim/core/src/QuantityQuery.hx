package materia.bim.core;

enum abstract ElementCategory(String) {
  var Walls = "Wall";
  var Foundations = "Foundation";
  var Decks = "Deck";
  var Skirting = "Skirting";
  var Ceilings = "Ceiling";
  var WallFinishes = "WallFinish";
  var Finishes = "Finish";
  var Slabs = "Slab";
  var Roofs = "Roof";
}

/** Empty IDs and a null category leave the corresponding dimension unrestricted.
    Material keys include the source so project and catalog IDs can overlap. */
struct QuantityQuery {
  public final level:String = "";
  public final category:Null<ElementCategory> = null;
  public final assembly:String = "";
  public final material:String = "";
}
