package cadkit.sketch;

/** One piece of a region's boundary: part of an entity between two meeting points, or a whole circle. */
class SketchRegionPiece {
  public static inline final LINE:Int = 1;
  public static inline final CIRCLE:Int = 2;
  public static inline final ARC:Int = 3;
  /** A whole ellipse, and part of one (its entity says which ellipse). */
  public static inline final ELLIPSE:Int = 4;
  public static inline final ELLIPSE_ARC:Int = 5;
  /** Part of a spline: its `startT` and `endT` say which part. */
  public static inline final SPLINE:Int = 6;

  /** The sketch entity the piece lies on. */
  public final entityId:String;
  /** `LINE`, `ARC`, or `CIRCLE` for a whole circle. */
  public final kind:Int;
  /** 0 for the outer boundary of its region, 1 and up for the holes. */
  public final loop:Int;
  public final startX:Float;
  public final startY:Float;
  public final midX:Float;
  public final midY:Float;
  public final endX:Float;
  public final endY:Float;
  /** Where the piece's middle lies along its entity, 0..1. */
  public final t:Float;
  /** Where the piece starts and ends along its entity (a spline's parameter, 0..1; start is greater than end when the walk runs against the curve). */
  public final startT:Float;
  public final endT:Float;
  /** The entity's id, with `.k` after it when the entity is split into several pieces (k counts along the entity from 1). */
  public var token:String;

  public function new(entityId:String, kind:Int, loop:Int, startX:Float, startY:Float, midX:Float, midY:Float,
      endX:Float, endY:Float, t:Float, startT:Float = 0, endT:Float = 1) {
    this.entityId = entityId;
    this.kind = kind;
    this.loop = loop;
    this.startX = startX;
    this.startY = startY;
    this.midX = midX;
    this.midY = midY;
    this.endX = endX;
    this.endY = endY;
    this.t = t;
    this.startT = startT;
    this.endT = endT;
    this.token = entityId;
  }
}
