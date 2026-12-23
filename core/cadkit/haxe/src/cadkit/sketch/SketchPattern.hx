package cadkit.sketch;

import std.collections.ReadonlyArray;

/**
  Persistent membership of a linked pattern. Members are entity IDs in instance
  order, starting with the seed. Links are the constraint IDs for each subsequent
  instance, point transforms first and radius equalities last. Geometry, spacing
  and rotation stay authoritative in the sketch and its solver constraints.
*/
class SketchPattern {
  public final id:String;
  public final count:Int;
  final memberIds:Array<String>;
  final linkIds:Array<String>;
  // Optional ownership of a generated pivot, or a step vector with its two dimensions.
  // Older documents do not distinguish generated helpers from user geometry.
  final helperIds:Array<String>;
  public var helpers(get, never):ReadonlyArray<String>;
  function get_helpers():ReadonlyArray<String> return helperIds;
  public var members(get, never):ReadonlyArray<String>;
  public var links(get, never):ReadonlyArray<String>;
  function get_members():ReadonlyArray<String> return memberIds;
  function get_links():ReadonlyArray<String> return linkIds;

  public function new(id:String, count:Int, members:ReadonlyArray<String>, links:ReadonlyArray<String>,
      ?helpers:ReadonlyArray<String>) {
    if (count < 2 || links.length < count - 1 || links.length % (count - 1) != 0 || members.length % count != 0)
      throw new PatternError('Invalid membership for pattern $id');
    this.id = id;
    this.count = count;
    this.memberIds = members.copy();
    this.linkIds = links.copy();
    this.helperIds = helpers == null ? [] : helpers.copy();
  }

  public function width():Int return (memberIds.length / count).toInt();
  public function stride():Int return (linkIds.length / (count - 1)).toInt();

  public function first(sketch:ConstrainedSketch):SketchConstraint
    return sketch.viewConstraints().find(c -> c.id == linkIds[0])
      ?? throw new PatternError('Missing pattern link in $id');

  /** Check ownership before any edit can detach a copy or silently repurpose a link. */
  public function validate(sketch:ConstrainedSketch):Void {
    var rows = [for (c in sketch.viewConstraints()) c.id => c];
    var shapes = [for (e in sketch.viewEntities()) e.id => e];
    var firstRow = first(sketch);
    var seen = new Map<String, Bool>();
    function require(ok:Bool):Void {
      if (!ok) throw new PatternError('Edit pattern $id as a group. Its linked geometry must stay intact.');
    }
    require(firstRow.kind == "translated" || firstRow.kind == "rotated");
    if (helperIds.length > 0) {
      require(helperIds[0] == firstRow.third);
      if (firstRow.kind == "rotated") {
        require(helperIds.length == 1);
      } else {
        require(helperIds.length == 3);
        var vector = shapes.get(helperIds[0]) ?? throw new PatternError('Missing vector in pattern $id');
        require(vector.kind == "line" && vector.construction);
        for (i in 1...3) {
          var dim = rows.get(helperIds[i]) ?? throw new PatternError('Missing step dimension in pattern $id');
          require(dim.kind == (i == 1 ? "horizontalDistance" : "verticalDistance")
            && dim.first == vector.first && dim.second == vector.second);
        }
      }
    }
    for (key in memberIds.concat(linkIds).concat(helperIds)) {
      require(!seen.exists(key));
      seen.set(key, true);
    }
    var n = width(), step = stride();
    var previous:Array<String> = [];
    for (i in 1...count) {
      var mapping = new Map<String, String>();
      var equal = new Map<String, String>();
      var current:Array<String> = [];
      for (j in 0...step) {
        var row = rows.get(linkIds[(i - 1) * step + j]) ?? throw new PatternError('Missing link in pattern $id');
        var other = row.second ?? throw new PatternError('Incomplete link in pattern $id');
        require(!row.reference && !row.inactive);
        if (row.kind == "equal") {
          require(!equal.exists(row.first));
          equal.set(row.first, other);
        } else {
          require(row.kind == firstRow.kind && row.third == firstRow.third && row.value == firstRow.value
            && !mapping.exists(other)
            && (i == 1 || (current.length < previous.length && previous[current.length] == other)));
          require(!seen.exists(row.first));
          seen.set(row.first, true);
          mapping.set(other, row.first);
          current.push(row.first);
        }
      }
      require(current.length > 0 && (i == 1 || previous.length == current.length));
      previous = current;
      for (j in 0...n) {
        var a = shapes.get(memberIds[(i - 1) * n + j]) ?? throw new PatternError('Missing member in pattern $id');
        var b = shapes.get(memberIds[i * n + j]) ?? throw new PatternError('Missing member in pattern $id');
        var source = a.pointIds(), copy = b.pointIds();
        require(a.kind == b.kind && source.length == copy.length && a.clockwise == b.clockwise);
        for (k in 0...source.length) require(mapping.get(source[k]) == copy[k]);
        if (a.kind != "arc" && SketchEntity.hasRadius(a.kind)) {
          require(equal.get(a.id) == b.id);
          equal.remove(a.id);
        }
      }
      require(!equal.keys().hasNext());
    }
  }
}
