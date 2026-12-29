package materia.bim.core;

/** A level steel beam across the building, in line with a wall across the ridge. It carries purlins where that wall stops. */
struct RoofGirder {
  public final id:String;
  public final label:String;
  public final profile:String;
  /** The wall whose line it continues, then the two walls it ends on. */
  public final line:String;
  public final start:String;
  public final end:String;
  /** How far each end runs past the centre of its wall. */
  public final startOverhang:Int;
  public final endOverhang:Int;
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
