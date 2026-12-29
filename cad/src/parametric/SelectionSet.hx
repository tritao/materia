package materia.cad.parametric;

import materia.cad.Shape;
import std.collections.ReadonlyArray;

/** Ordered, explicit picks on one producer. Each member keeps its own geometry guard. */
class SelectionSet {
  final picks:Array<SelectionRecipe>;
  public var count:Int {
    get return picks.length;
  }
  public function members():ReadonlyArray<SelectionRecipe> return picks;

  public function new(members:Array<SelectionRecipe>) {
    if (members.length == 0) throw ParametricError("Choose at least one edge");
    final names = Map<String, Bool>();
    for (member in members) {
      final name = member.elementName;
      if (member.kind != "edge" || name == null) throw ParametricError("An edge set needs named edges");
      if (names.exists(name)) throw ParametricError('Duplicate edge "$name"');
      names.set(name, true);
    }
    picks = members.copy();
  }

  public function recipe():SelectionRecipe return SelectionRecipe("edge", "any", null, "all", null, count,
    {selectionSet: this});

  /** Distinct saved aliases can converge to one edge during regeneration. Reject the entire operation. */
  public function resolve(shape:Shape):Array<Shape> {
    final resolved:Array<Shape> = [];
    try {
      for (pick in picks) {
        final edge = pick.resolve(shape)[0];
        for (prior in resolved) {
          if (prior.sameAs(edge)) {
            edge.close();
            throw ParametricError("Two picks resolve to the same edge", ReferenceState.Ambiguous);
          }
        }
        resolved.push(edge);
      }
      return resolved;
    } catch (problem:Exception) {
      for (edge in resolved) edge.close();
      throw problem;
    }
  }
}
