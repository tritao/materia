package bimkit.core;

/** A change to a full-height generated stud, guarded by its original bay's end anchor. */
struct WallStudOverride {
  public final id:String;
  public final member:String;
  public final bayEnd:String;
  /** A null station suppresses the member. */
  public final along:Null<Int>;
}
