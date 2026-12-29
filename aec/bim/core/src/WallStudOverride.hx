package materia.bim.core;

/** A change to a full-height generated stud, guarded by its original bay's end anchor. */
struct WallStudOverride {
  public final id:String;
  public final member:String;
  public final bayEnd:String;
  /** A null station suppresses the member. */
  public final along:Null<Int>;
  /** The stud spacing `member` was chosen at, which decides the stud its slot means. Null in files that never recorded it. */
  public final spacing:Null<Int> = null;
}
