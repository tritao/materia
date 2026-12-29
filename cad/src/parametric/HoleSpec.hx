package materia.cad.parametric;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.ThreadSpecData;

/**
 * One hole in a part: its mouth at (`x`, `y`) on the face `frame` (in the part's own frame, +Z into the material), `depth` mm
 * deep along +Z, cut at `diameter`. A `through` hole leaves the far face at `depth`; a `recess` (a counterbore for a screw head)
 * is opened from that far face back into the hole.
 *
 * It describes the hole, not the tool: how a cutter approaches and leaves the stock is `HolesFeature`'s business. The same
 * record is what a joint derives for its parts, what a `holes` document feature cuts and what a hole table is read from, so
 * the drawing, the solid and the checks cannot disagree about a hole.
 */
@:wire typedef HoleSpec = {
  @:id(1) var frame:AssemblyFrame;
  @:id(2) var x:Float;
  @:id(3) var y:Float;
  /** As cut in the solid, mm: the tap drill for a tapped hole. */
  @:id(4) var diameter:Float;
  @:id(5) var depth:Float;
  @:id(6) @:optional var through:Bool;
  /** What the hole is for; a plain drilled hole when absent. */
  @:id(7) @:optional var kind:HoleKind;
  /** Reamed fit (H7 for a dowel). */
  @:id(9) @:optional var fit:String;
  /**
   * The hole's stable name (`J3.h2.clearance`): its faces are named under it, so a mate, a drawing or an inspection point finds
   * "the bore of hole 2 of joint J3" whatever else the part's geometry does.
   */
  @:id(10) @:optional var name:String;
  /** The finished size of a dowel or bore hole, mm, when it differs from `diameter` (a tapped hole's is its thread's). */
  @:id(11) @:optional var nominal:Float;
  @:id(12) @:optional var recess:HoleRecess;
};

/** What a hole is for. A tapped hole carries its thread, so a tapped hole without one cannot be written. */
@:wire enum HoleKind {
  @:id(1) Tapped(thread:HoleThread);
  @:id(2) Clearance(clearance:HoleClearance);
  @:id(3) Dowel;
  @:id(4) Bore;
}

/** What a clearance hole passes: the `screw` (`M6`) when it is for one. */
@:wire typedef HoleClearance = {
  @:id(1) @:optional var screw:String;
};

/**
 * The internal thread of a tapped hole: `spec` (designation, major diameter, pitch, hand, starts), cut `length` mm from the
 * mouth (to the bottom of the bore when absent). `engagement` is the thread the screw needs, mm: a bore that breaks into
 * a cavity or a cross hole keeps less thread than its length, and must keep at least this much.
 */
@:wire typedef HoleThread = {
  @:id(1) var spec:ThreadSpecData;
  @:id(2) @:optional var length:Float;
  @:id(3) @:optional var engagement:Float;
};

/** Reading a hole's kind without matching on it everywhere. */
class HoleKinds {
  /** The thread of a tapped hole; null for any other kind. */
  public static function thread(kind:Null<HoleKind>):Null<HoleThread> {
    if (kind == null) return null;
    return switch kind {
      case Tapped(thread): thread;
      case _: null;
    }
  }

  public static function isTapped(kind:Null<HoleKind>):Bool return thread(kind) != null;

  public static function isClearance(kind:Null<HoleKind>):Bool return name(kind) == "clearance";

  public static function isDowel(kind:Null<HoleKind>):Bool return name(kind) == "dowel";

  public static function isBore(kind:Null<HoleKind>):Bool return name(kind) == "bore";

  /** The kind as a hole table names it: `tapped`, `clearance`, `dowel`, `bore`, or `drilled` for a plain hole. */
  public static function name(kind:Null<HoleKind>):String {
    if (kind == null) return "drilled";
    return switch kind {
      case Tapped(_): "tapped";
      case Clearance(_): "clearance";
      case Dowel: "dowel";
      case Bore: "bore";
    }
  }

  /** The screw the hole is for (`M6`): a tapped hole's thread, or the screw a clearance hole passes; null otherwise. */
  public static function designation(kind:Null<HoleKind>):Null<String> {
    if (kind == null) return null;
    return switch kind {
      case Tapped(thread): thread.spec.designation;
      case Clearance(clearance): clearance.screw;
      case _: null;
    }
  }
}

/** A counterbore opened from a through hole's far face: `diameter` wide, `depth` back into the hole, named on its own. */
@:wire typedef HoleRecess = {
  @:id(1) var diameter:Float;
  @:id(2) var depth:Float;
  @:id(3) @:optional var name:String;
};
