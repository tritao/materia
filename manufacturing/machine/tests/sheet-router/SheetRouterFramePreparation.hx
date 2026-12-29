import CadKit;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.structural.RectTube;
import materia.machine.structural.RectTubeMember;
import materia.machine.welding.WeldSeams;

typedef SheetFrameStock = {
  var id:String;
  var start:Vector;
  var end:Vector;
  var reference:Vector;
  var profile:RectTube;
  var raw:Part;
  var envelope:Part;
}
typedef SheetFramePiece = {
  var id:String;
  var stock:SheetFrameStock;
  var part:Part;
  var stockLengthMm:Float;
  var startMm:Array<Float>;
  var endMm:Array<Float>;
}
/** What was cut from one stock length before welding. */
typedef SheetFrameCope = {
  var stock:String;
  var copeTo:Array<String>;
  var pieces:Int;
  var blankLengthMm:Float;
}
typedef SheetFrameJoint = {
  var id:String;
  var a:String;
  var b:String;
  var legMm:Float;
  var availableSeamMm:Float;
  var seams:Int;
  var contactAreaMm2:Float;
  var sequenceGroup:Int;
}
typedef SheetFrameSeam = {
  var id:String;
  var joint:String;
  var a:{member:String, face:String};
  var b:{member:String, face:String};
  var startMm:Array<Float>;
  var endMm:Array<Float>;
  var legMm:Float;
  var lengthMm:Float;
  var type:String;
}

/** Shop partition of the frozen frame envelopes. Continuous stringers precede coped posts/braces. */
class SheetRouterFramePreparation {
  public final stocks:Array<SheetFrameStock> = [];
  public final pieces:Array<SheetFramePiece> = [];
  public final preparations:Array<SheetFrameCope> = [];
  public final joints:Array<SheetFrameJoint> = [];
  public final seams:Array<SheetFrameSeam> = [];
  public final failures:Array<String> = [];
  public private(set) var removedVolumeMm3:Float = 0;
  static function point(v:Vector):Array<Float> return [v.x, v.y, v.z];
  static function rank(id:String):Int {
    if (id == "frameLeft" || id == "frameRight") return 0;
    if (id.startsWith("lower")) return 1;
    if (id.startsWith("tableSide")) return 2;
    if (id == "frameFront" || id == "frameBack") return 3;
    if (id.startsWith("post")) return 4;
    if (!id.contains("Brace")) return 5;
    return 6;
  }
  static function overlap(a:Part, b:Part):Bool {
    final x = a.shape.bounds();
    final y = b.shape.bounds();
    final lo = x.get_min();
    final hi = x.get_max();
    final bl = y.get_min();
    final bh = y.get_max();
    return lo.get_x() <= bh.get_x() + 1e-5 && hi.get_x() >= bl.get_x() - 1e-5 && lo.get_y() <= bh.get_y() + 1e-5
      && hi.get_y() >= bl.get_y() - 1e-5 && lo.get_z() <= bh.get_z() + 1e-5 && hi.get_z() >= bl.get_z() - 1e-5;
  }
  public function new(machine:SheetRouter) {
    for (row in machine.base.frame.analysisMembers()) {
      final profile = cast(row.profile, RectTube);
      add(row.name, row.start, row.end, row.reference, profile, machine.base.frame.geometry(row.name));
    }
    final posedCache = materia.machine.assembly.PosedParts();
    defer posedCache.close();
    for (id in ["frameLeft", "frameRight", "frameFront", "frameBack"]) {
      final member = cast(machine.component(id), RectTubeMember);
      final pose = machine.zeroPose(id);
      final a = F.transformPoint(pose, 0, 0, 0);
      final b = F.transformPoint(pose, 0, 0, member.length);
      final ref = F.transformVector(pose,
        0,
        1,
        0);
      final placed = posedCache.posed(member, pose);
      add(id,
        Vector(a.x, a.y, a.z),
        Vector(b.x, b.y, b.z),
        Vector(ref.x, ref.y, ref.z),
        member.profile,
        placed);
    }
    stocks.sort((a, b) -> rank(a.id) == rank(b.id) ? std.Comparison.compare(a.id, b.id) : rank(a.id) - rank(b.id));
    for (i in 0...stocks.length) {
      final row = stocks[i];
      var body = Part(row.raw.shape.cloneShape());
      final cutters:Array<String> = [];
      for (j in 0...i) {
        final mate = stocks[j];
        if (!overlap(body, mate.envelope)) continue;
        // Crossmembers load the continuous table stringers. A small
        // cope clearance prevents a grazing post edge being treated as
        // an additional, fatigue-sensitive structural weld.
        final relief =
          ((row.id.startsWith("tableCross") || row.id.startsWith("planBrace")) && mate.id.startsWith("post"))
          || (row.id.startsWith("endBrace") && (mate.id == "frameLeft" || mate.id == "frameRight"));
        var tool = mate.envelope;
        if (relief) {
          final d = mate.end.subtract(mate.start).normalized();
          final x = mate.reference.cross(d).normalized();
          final hw = (mate.profile.width + 2) / 2;
          final hh = (mate.profile.height + 2) / 2;
          final len = mate.end.subtract(mate.start).length() + 2;
          tool =
            materia.machine.component.PartRecordings.evaluate(doc -> doc.placeIn(doc.boxBetween(-hw, hw, -hh, hh, 0,
            len), Plane(mate.start.subtract(d), x, d)));
        }
        final common = body.shape.common(tool.shape);
        final volume = common.volume();
        common.close();
        if (volume < 0.01) {
          if (relief) tool.close();
          continue;
        }
        final cut = body.subtract(tool);
        if (relief) tool.close();
        body.close();
        body = cut;
        cutters.push(mate.id + (relief ? ": 1 mm non-weld cope clearance" : ""));
        removedVolumeMm3 += volume;
      }
      if (body.isEmpty()) failures.push(row.id + ": preparation removed the entire stock");
      final count = body.solidCount();
      preparations.push({
        stock: row.id,
        copeTo: cutters,
        pieces: count,
        blankLengthMm: row.end.subtract(row.start).length()
      });
      for (k in 0...count) {
        final raw = Part(body.shape.subshape(CadKit.ShapeKind.Solid, k));
        final part = raw.named(row.id + "-p" + k);
        raw.close();
        final axis = row.end.subtract(row.start).normalized();
        var lo = Math.POSITIVE_INFINITY;
        var hi = Math.NEGATIVE_INFINITY;
        for (edge in 0...part.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
          final e = part.shape.subshape(CadKit.ShapeKind.Edge, edge);
          for (t in [0.0, 1.0]) {
            final d = Vector.fromNative(e.positionAt(t)).subtract(row.start).dot(axis);
            lo = Math.min(lo, d);
            hi = Math.max(hi, d);
          }
          e.close();
        }
        if (part.volume() < 0.01) failures.push(row.id + ": sliver solid after coping");
        pieces.push({
          id: row.id + "-p" + k,
          stock: row,
          part: part,
          stockLengthMm: hi - lo,
          startMm: point(row.start.add(axis.scale(lo))),
          endMm: point(row.start.add(axis.scale(hi)))
        });
      }
      body.close();
    }
  }
  function add(id:String, a:Vector, b:Vector, reference:Vector, profile:RectTube, raw:Part):Void {
    final direction = b.subtract(a).normalized();
    final x = reference.cross(direction).normalized();
    final hw = profile.width / 2;
    final hh = profile.height / 2;
    final len = b.subtract(a).length();
    final envelope = materia.machine.component.PartRecordings
      .evaluate(doc -> doc.placeIn(doc.boxBetween(-hw, hw, -hh, hh, 0, len), Plane(a, x, direction)));
    stocks.push({id: id, start: a, end: b, reference: reference, profile: profile, raw: raw, envelope: envelope});
  }
  /** Every positive-area prepared contact gets a real B-rep seam and a connected load path. */
  public function findSeams():Void {
    final links:Map<String, Array<String>> = Map();
    for (p in pieces) links.set(p.id, []);
    for (i in 0...pieces.length) {
      for (j in i + 1...pieces.length) {
        final a = pieces[i];
        final b = pieces[j];
        if (!overlap(a.part, b.part)) continue;
        if (a.part.shape.distance(b.part.shape) > 1e-4) continue;
        final common = a.part.shape.common(b.part.shape);
        final volume = common.volume();
        final area = common.area();
        common.close();
        if (volume > 0.1) failures.push('Overlapping prepared solids: ${a.id}/${b.id}: $volume mm3');
        final leg = 5.0;
        final found = WeldSeams.find({id: a.id, part: a.part}, {id: b.id, part: b.part}, leg);
        if (found.length == 0) {
          var contactArea = 0.0;
          for (k in 0...a.part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
            final face = a.part.shape.subshape(CadKit.ShapeKind.Face, k);
            final shared = face.common(b.part.shape);
            contactArea += shared.area();
            shared.close();
            face.close();
          }
          if (contactArea > 0.01) failures.push('Prepared contact without seam: ${a.id}/${b.id}, area=$contactArea');
          continue;
        }
        final jointId = 'J' + (joints.length + 1);
        var length = 0.0;
        for (s in found) {
          final len = s.stop.subtract(s.start).length();
          length += len;
          seams.push({
            id: s.name(),
            joint: jointId,
            a: s.a,
            b: s.b,
            startMm: point(s.start),
            endMm: point(s.stop),
            legMm: leg,
            lengthMm: len,
            type: '${s.joint}'
          });
        }
        joints.push({
          id: jointId,
          a: a.id,
          b: b.id,
          legMm: leg,
          availableSeamMm: length,
          seams: found.length,
          contactAreaMm2: area,
          sequenceGroup: rank(a.stock.id) > rank(b.stock.id) ? rank(a.stock.id) : rank(b.stock.id)
        });
        final linksA = links.get(a.id);
        final linksB = links.get(b.id);
        if (linksA == null || linksB == null) throw 'Missing seam links for ${a.id} or ${b.id}';
        linksA.push(b.id);
        linksB.push(a.id);
      }
    }
    final seen:Map<String, Bool> = Map();
    final todo = [pieces[0].id];
    while (todo.length > 0) {
      final id = todo.pop();
      if (id == null || seen.exists(id)) continue;
      seen.set(id, true);
      final next = links.get(id);
      if (next != null) {
        for (n in next) todo.push(n);
      }
    }
    for (p in pieces) {
      if (!seen.exists(p.id)) failures.push('Disconnected prepared piece: ' + p.id);
    }
  }
  public function close():Void {
    for (p in pieces) p.part.close();
    for (s in stocks) {
      s.raw.close();
      s.envelope.close();
    }
  }
}
