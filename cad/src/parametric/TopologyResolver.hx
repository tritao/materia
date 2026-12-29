package materia.cad.parametric;

import CadKit;
import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;
import std.collections.ReadonlyArray;

/**
  One conservative resolution policy shared by features, references, and editor adapters (plans/TOPOLOGICAL_NAMING.md,
  TN-D9): the element's name first, its geometry as the tie-breaker among names and as the last resort. Ties are
  reported as ambiguous with their candidates, never guessed.
 */
class TopologyResolver {
  private static inline final InvalidScore:Float = -1.0e30;
  private static inline final AmbiguityMargin:Float = 0.025;
  /** A relative name match must beat the next by this much overlap to win without the geometry. */
  private static inline final RelativeMargin:Float = 0.05;

  /** A persistent pick may follow one strong name or alias. It must never choose a nearby replacement. */
  public static function resolveName(shape:Shape, kind:CadKit.ShapeKind, name:String):TopologyResolution {
    if (name == "" || !ElementNames.isStrong(name)) return TopologyResolution(-1, ReferenceState.Unresolved);
    return byName(name, shape.elementNames(kind), null, shape.elementAliases(kind))
      ?? TopologyResolution(-1, ReferenceState.Unresolved);
  }

  /**
    TN-D9 for a name stored without geometry: one exact name, an alias, or the one best relative resolves. A weak name
    cannot be confirmed, so it is unresolved.
   */
  public static function resolveNameOrRelative(shape:Shape, kind:CadKit.ShapeKind, name:String):TopologyResolution {
    return byName(name, shape.elementNames(kind), _ -> InvalidScore, shape.elementAliases(kind))
      ?? TopologyResolution(-1, ReferenceState.Unresolved);
  }

  public static function resolve(shape:Shape,
      fingerprint:TopologyFingerprint, kind:CadKit.ShapeKind, ?identity:Shape):TopologyResolution {
    if (fingerprint.kind != kind) return TopologyResolution(-1, ReferenceState.Unresolved);
    final geometry = (index:Int) -> {
      final candidate = shape.subshape(kind, index);
      defer candidate.close();
      return fingerprint.score(candidate);
    };
    final named = fingerprint.name == null ? null : byName(fingerprint.name,
      shape.elementNames(kind),
      geometry,
      shape.elementAliases(kind));
    if (named != null && named.state != ReferenceState.Ambiguous) return named;

    final count = shape.subshapeCount(kind);
    if (identity != null) {
      for (index in 0...count) {
        final candidate = shape.subshape(kind, index);
        defer candidate.close();
        if (identity.sameAs(candidate)) {
          return TopologyResolution(index, ReferenceState.Resolved,
            ResolutionMethod.Identity);
        }
      }
    }
    final geometric = rank([for (index in 0...count) index], geometry);
    // Names left candidates tied: an exact geometric match still decides, otherwise it is ambiguous among them.
    return named == null || geometric.state == ReferenceState.Resolved ? geometric : named;
  }

  /**
    `resolve` over candidates' fingerprints instead of their shapes (an editor holding face descriptors but
    not the B-rep): the index into `candidates` that matches, under the same policy.
   */
  public static function resolveAmong(candidates:Array<TopologyFingerprint>,
      fingerprint:TopologyFingerprint):TopologyResolution {
    final geometry = (index:Int) -> fingerprint.scoreAgainst(candidates[index]);
    final named = fingerprint.name == null ? null : byName(fingerprint.name,
      [for (candidate in candidates) candidate.name ?? ""],
      geometry);
    if (named != null && named.state != ReferenceState.Ambiguous) return named;
    final geometric = rank([for (index in 0...candidates.length) index], geometry);
    return named == null || geometric.state == ReferenceState.Resolved ? geometric : named;
  }

  /**
    Resolution by name, or null to fall back to geometry: one exact name resolves; several exact names, weak names
    and tied relatives are decided by `geometry` among those candidates only. A weak name the geometry does not
    confirm falls back; named candidates the geometry cannot separate are ambiguous.
   */
  static function byName(reference:String,
      names:ReadonlyArray<String>, geometry:Null<(Int) -> Float>,
      ?aliases:ReadonlyArray<ReadonlyArray<String>>):Null<TopologyResolution> {
    final matches = ElementNames.match(reference, names);
    final exact:Array<Int> = [];
    final weak:Array<Int> = [];
    final relative:Array<Int> = [];
    for (index in 0...matches.length) {
      final grade = matches[index].grade;
      if (grade == ElementNames.EXACT) exact.push(index);
      else if (grade == ElementNames.WEAK) weak.push(index);
      else if (grade == ElementNames.RELATIVE) relative.push(index);
    }
    if (geometry == null) {
      final candidates = exact.copy();
      if (aliases != null) {
        for (index in 0...aliases.length) {
          if (aliases[index].contains(reference) && !candidates.contains(index)) candidates.push(index);
        }
      }
      if (candidates.length == 1) {
        return TopologyResolution(candidates[0], ReferenceState.Resolved,
          ResolutionMethod.Name);
      }
      if (candidates.length > 1) {
        return TopologyResolution(-1, ReferenceState.Ambiguous, ResolutionMethod.NotFound,
          candidates);
      }
      if (relative.length > 1) {
        return TopologyResolution(-1, ReferenceState.Ambiguous, ResolutionMethod.NotFound,
          relative);
      }
      return null;
    }
    if (exact.length == 1) return TopologyResolution(exact[0], ReferenceState.Resolved, ResolutionMethod.Name);
    if (exact.length > 1) return named(rank(exact, geometry), ResolutionMethod.Name, exact);
    // A merged element keeps the names it was made from as aliases.
    final aliased = aliases
      == null ? [] : [for (index in 0...aliases.length) if (aliases[index].contains(reference)) index];
    if (aliased.length == 1) return TopologyResolution(aliased[0], ReferenceState.Resolved, ResolutionMethod.Name);
    if (aliased.length > 1) return named(rank(aliased, geometry), ResolutionMethod.Name, aliased);
    if (weak.length > 0) {
      final confirmed = rank(weak, geometry);
      return confirmed.state == ReferenceState.Resolved ? TopologyResolution(confirmed.index,
        ReferenceState.Resolved,
        ResolutionMethod.Name) : null;
    }
    if (relative.length == 0) return null;
    relative.sort((a,
      b) -> if (matches[b].overlap > matches[a].overlap) 1 else if (matches[b].overlap < matches[a].overlap) -1 else a
      - b);
    final best = matches[relative[0]].overlap;
    final tied = [for (index in relative) if (best - matches[index].overlap < RelativeMargin) index];
    if (tied.length == 1) return TopologyResolution(tied[0], ReferenceState.Resolved, ResolutionMethod.Relative);
    return named(rank(tied, geometry), ResolutionMethod.Relative, tied);
  }

  /** `ranked` among named candidates: resolved by `method`, or ambiguous between all of `candidates`. */
  static function named(ranked:TopologyResolution, method:ResolutionMethod, candidates:Array<Int>):TopologyResolution {
    if (ranked.state == ReferenceState.Resolved) {
      return TopologyResolution(ranked.index,
        ReferenceState.Resolved,
        method);
    }
    return TopologyResolution(-1, ReferenceState.Ambiguous, ResolutionMethod.NotFound, candidates);
  }

  /** The one of `indices` the geometry picks, or ambiguous between the near-best, or unresolved. */
  static function rank(indices:Array<Int>, geometry:(Int) -> Float):TopologyResolution {
    final scored:Array<{index:Int, score:Float}> = [];
    for (index in indices) {
      final score = geometry(index);
      if (score > InvalidScore / 2.0) scored.push({index: index, score: score});
    }
    scored.sort((a, b) -> if (b.score > a.score) 1 else if (b.score < a.score) -1 else a.index - b.index);
    if (scored.length == 0 || scored[0].score < 0.5) return TopologyResolution(-1, ReferenceState.Unresolved);
    if (scored.length > 1 && scored[0].score - scored[1].score <= AmbiguityMargin) {
      return TopologyResolution(
        -1,
        ReferenceState.Ambiguous,
        ResolutionMethod.NotFound,
        [for (entry in scored) if (scored[0].score - entry.score <= AmbiguityMargin) entry.index]);
    }
    return TopologyResolution(scored[0].index, ReferenceState.Resolved, ResolutionMethod.Geometry);
  }
}
