package materia.sim.runtime;

import std.collections.ReadonlyArray;

/** One kind of thing a provider runs on an owner (a robot), or once in the cell. A domain declares its own. */
final class SessionClaimKind {
  /** Identifies the kind. */
  public final id:String;
  /** The kind's name: "CNC job". */
  public final name:String;
  /** The article `name` takes: "a" or "an". */
  public final article:String;
  /** Ids of the kinds that cannot share an owner with this one; either side of a pair may declare it. */
  public final conflictsWith:ReadonlyArray<String>;

  public function new(id:String, name:String, article:String, ?conflictsWith:Array<String>) {
    this.id = id;
    this.name = name;
    this.article = article;
    this.conflictsWith = conflictsWith == null ? [] : conflictsWith.copy();
  }

  /** The name with its article: "a CNC job". */
  public function noun():String return '$article $name';

  /** Whether this kind and `other` cannot hold together on one owner. */
  public function excludes(other:SessionClaimKind):Bool return conflictsWith.contains(other.id)
    || other.conflictsWith.contains(id);
}

/** Two claims that cannot hold together on one owner. */
class SessionClaimConflict extends Exception {
  /** The robot (one per controller) both claims are on, or `SessionClaims.CELL` for the cell as a whole. */
  public final owner:String;

  public function new(owner:String, public final held:SessionClaimKind, public final claimed:SessionClaimKind) {
    this.owner = owner;
    super(owner == SessionClaims.CELL
      ? 'A project simulation can run only one ${claimed.name}'
      : 'Robot "$owner" cannot run ${claimed.noun()} together with ${held.noun()}');
  }
}

/** Which claims exclude each other. */
class SessionClaims {
  /** The owner of a claim the cell can hold once. */
  public static inline final CELL = "";

  /** Whether `claimed` cannot join `held` on one robot (or, for `CELL`, whether a kind may be held once only). */
  public static function conflicts(owner:String, held:SessionClaimKind, claimed:SessionClaimKind):Bool {
    if (owner == CELL) return held.id == claimed.id;
    return held.excludes(claimed);
  }
}
