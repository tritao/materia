package materia.bim.core;

/** Authored stations use the wall baseline and storey base, in millimetres. */
struct StudServiceRun {
  public final id:String;
  public final start:Int;
  public final finish:Int;
  public final elevation:Int;
}

struct TrackServiceRun {
  public final id:String;
  public final along:Int;
  public final bottom:Int;
  public final top:Int;
}

struct MemberEndChamfer {
  public final id:String;
  public final member:String;
  public final start:Bool;
  public final end:Bool;
}

struct WallMachining {
  public final id:String;
  public final studRuns:Array<StudServiceRun>;
  public final trackRuns:Array<TrackServiceRun>;
  public final chamfers:Array<MemberEndChamfer>;
}
