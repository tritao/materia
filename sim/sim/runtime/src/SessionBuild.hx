package materia.sim.runtime;

import materia.sim.SimObject;
import materia.sim.SimSession;
import materia.sim.runtime.SessionClaim.SessionClaimConflict;
import materia.sim.runtime.SessionClaim.SessionClaimKind;
import materia.sim.runtime.SessionClaim.SessionClaims;

/** A member a provider added to a session, under the provider's id and its kind's place in `SessionOrder`. */
class SessionEntry {

  public function new(public final id:String, public final member:SessionMember, public final order:Int) {}
}

/**
 * One session being built: what providers read (the project, the simulation session and what was built so far)
 * and where they put what they build. The session's builder fills it in phase by phase; nothing in it is
 * live until the builder installs the finished session. A domain shares its own build state under a `SessionKey`.
 */
class SessionBuild {
  /** The project the session simulates, or null for a scene without one. */
  public final context:Null<SessionBuildContext>;
  /** The scene geometry members present on. */
  public final geometry:SessionRuntimeGeometry;
  /** The environment's objects, once the environment is built. */
  public private(set) var objects:Array<{id:String, object:SimObject}> = [];
  /** Warnings for the user about what was built. */
  public final warnings:Array<String> = [];
  final entries:Array<SessionEntry> = [];
  final claims:Array<{owner:String, kind:SessionClaimKind}> = [];
  final values = Map<String, Any>();

  public function new(context:Null<SessionBuildContext>,
      geometry:SessionRuntimeGeometry,
      public final session:SimSession,
      public final timestep:Float) {
    this.context = context;
    this.geometry = geometry;
  }

  /** Adds `member` under provider `id`, fed and retired as `order` (a `SessionOrder` kind) says. */
  public function add(id:String, member:SessionMember,
      order:Int):Void entries.push(SessionEntry(id, member, order));

  /** The members provider `id` added so far. */
  public function membersOf(id:String):Array<SessionMember> return [for (entry in entries) if (entry.id == id)
    entry.member];

  /** Every member added so far, in feed order; members of one kind keep the order they were added in. */
  public function members():Array<SessionEntry> {
    final indexed = [for (i in 0...entries.length) {entry: entries[i], index: i}];
    indexed.sort((a, b) -> {
      final d = a.entry.order - b.entry.order;
      return d != 0 ? d : a.index - b.index;
    });
    return [for (item in indexed) item.entry];
  }

  /** Claims that `kind` runs on `owner` (a robot id, or `SessionClaims.CELL`); throws the conflict with an earlier claim. */
  public function claim(owner:String, kind:SessionClaimKind):Void {
    for (held in claims) {
      if (held.owner == owner
        && SessionClaims.conflicts(owner, held.kind, kind)) {
        throw SessionClaimConflict(owner, held.kind, kind);
      }
    }
    claims.push({owner: owner, kind: kind});
  }

  /** Whether `kind` was claimed on `owner`. */
  public function claimed(owner:String, kind:SessionClaimKind):Bool {
    for (held in claims) {
      if (held.owner == owner && held.kind == kind) return true;
    }
    return false;
  }

  /** The builder records the built environment's objects. */
  public function environmentReady(objects:Array<{id:String, object:SimObject}>):Void this.objects = objects;

  /** Shares `value` under `key` with later providers. */
  public function put<T>(key:SessionKey<T>, escaping value:T):Void values.set(key.name, key.encode(value));

  /** The value shared under `key`, or null. */
  @:borrowed public function get<T>(key:SessionKey<T>):Null<T> {
    final raw = values.get(key.name);
    return raw == null ? null : key.decode(raw);
  }
}
