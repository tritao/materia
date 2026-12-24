package bimkit.core;

/** A level steel beam across the building. It carries purlins where no wall can. */
struct RoofGirder {
  public final id:String;
  public final label:String;
  public final profile:String;
  /** Position along the ridge, then the two ends across it, in storey coordinates. */
  public final at:Int;
  public final start:Int;
  public final end:Int;
}

/** Purlins along the ridge in place of lattice cassettes. The framing kit resolves the sections. */
struct PurlinSpec {
  public final id:String;
  public final label:String;
  public final profile:String;
  /** Lines on each slope, counting the eave and the ridge. */
  public final lines:Int;
  /** Cross walls that carry the lines passing over them. */
  public final walls:Array<String>;
  public final girders:Array<RoofGirder>;
  public final carrierSpacing:Int;
  /** Underside of the ceiling carriers above the wall head. Leaves services room to pass below. */
  public final carrierRise:Int;
}
