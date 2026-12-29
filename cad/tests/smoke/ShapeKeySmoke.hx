import CadKit;
import materia.cad.Geometry;
import materia.cad.Mesh;
import materia.cad.PhysicalProperties;
import materia.cad.Shape;
import materia.cad.ShapeKey;
import materia.cad.cache.DiskStore;
import materia.cad.cache.OpCache;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.threads.Details;
import materia.cad.threads.SurfaceDetail;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;
import std.bytes.Bytes;
import std.text.StringBuilder;

/** Construction-history keys and the persistent boolean cache: keys name how a shape was made; hits equal recomputations. */
class ShapeKeySmoke {
  static var passed = 0;
  static var serial = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw "shape key: " + message;
    passed++;
  }

  /** A stored entry: its payload's length, then the payload (a bare payload would read as damaged, a miss). */
  static function entry(payload:Bytes):Bytes {
    final framed = Bytes.alloc(8 + payload.length);
    framed.setInt32(0, 0x4D454D31);
    framed.setInt32(4, payload.length);
    framed.blit(8, payload, 0, payload.length);
    return framed;
  }

  static function hex(b:Bytes):String {
    final out = StringBuilder();
    for (i in 0...b.length) out.append(std.text.Format.hex(b.get(i), 2).toUpperCase());
    return out.toString();
  }

  static function freshStore():DiskStore {
    serial++;
    var root = std.process.Environment.variable("TMPDIR");
    if (root == null || root == "") root = "/tmp";
    final store = DiskStore(root + "/materia-shapekey-test-" + std.process.Environment.id() + "-" + serial, 1e9);
    store.clear();
    return store;
  }

  /** A result that never settles into a byte-stable form is returned unkeyed, uncached and marked, never an error. */
  static function noCanonicalForm():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final reference = Shape.box(10, 10, 10).cut(Shape.box(4, 4, 20)).volume();
    OpCache.resetStats();
    store.clear();
    OpCache.simulateNoCanonicalForm = true;
    final first = Shape.box(10, 10, 10).cut(Shape.box(4, 4, 20));
    OpCache.simulateNoCanonicalForm = false;
    final s1 = OpCache.snapshot();
    check(first.key == null && first.gap != null && first.gap.contains("canonical form"),
      "a result with no canonical form is unkeyed with that reason");
    check(Math.abs(first.volume() - reference) < 1e-9, "and it is the same solid the cache would have given");
    check(s1.unkeyedCount == 1 && s1.misses == 0 && s1.hits == 0,
      "it counts as one unkeyed boolean, not a miss: " + s1.unkeyedCount + "/" + s1.misses + "/" + s1.hits);
    check(store.count() == 1, "a marker was stored so later runs skip the attempt");
    // Later, with canonicalization working again, the marker is honoured: built every time, never cached.
    final second = Shape.box(10, 10, 10).cut(Shape.box(4, 4, 20));
    final s2 = OpCache.snapshot();
    check(second.key == null && s2.unkeyedCount == 2 && s2.misses == 0,
      "the marker makes the next run build it unkeyed too: " + s2.unkeyedCount + "/" + s2.misses);
    check(store.count() == 1, "and nothing else was stored");
    check(Math.abs(second.volume() - reference) < 1e-9, "with the same volume");
    // Other operations are unaffected.
    final other = Shape.box(10, 10, 10).fuse(Shape.box(4, 4, 20));
    check(other.key != null && OpCache.snapshot().misses == 1, "another operation is still keyed and cached");
    DiskStore.useProcess(null);
    store.clear();
  }

  static function negativeZero():Float {
    return 1.0 / Math.NEGATIVE_INFINITY;
  }

  static function v(x:Float, y:Float, z:Float):CadKit.Vec3 return Geometry.vec3(x, y, z);

  /** A drilled block: a box less two cylinders, built only from keyed operations. */
  static function block(width:Float):Shape {
    final box = Shape.box(width, 20, 30);
    final moved = box.translate(v(0, 0, 0));
    box.close();
    final hole = Shape.cylinder(4, 40).translate(v(2, 3, -5));
    final other = Shape.cylinder(2, 40).translate(v(-3, -6, -5));
    final holes = hole.fuse(other);
    final result = moved.cut(holes);
    for (s in [moved, hole, other, holes]) s.close();
    return result;
  }

  static function keys():Void {
    final a = Shape.box(1, 2, 3);
    final b = Shape.box(1, 2, 3);
    final c = Shape.box(1, 2, 4);
    check(a.key != null && a.key == b.key, "equal construction, equal keys");
    check(a.key != c.key, "another parameter, another key");
    check(Shape.cylinder(1, 2).key != Shape.box(1, 1, 2).key, "another primitive, another key");
    check(a.translate(v(0.0, 0, 0)).key != a.translate(v(negativeZero(), 0, 0)).key,
      "signed zero is taken as bits (a miss, never a wrong hit)");
    final t1 = a.translate(v(1, 2, 3));
    final t2 = b.translate(v(1, 2, 3));
    final t3 = b.translate(v(1, 2, 4));
    check(t1.key == t2.key && t1.key != t3.key && t1.key != a.key, "translate keys follow input and parameters");
    final f1 = a.fuse(t1);
    final f2 = b.fuse(t2);
    check(f1.key != null && f1.key == f2.key, "equal boolean, equal key");
    check(a.cut(t1).key != f1.key, "another operation, another key");
    check(t1.fuse(a).key != f1.key, "operand order matters");
    // Names are part of the history.
    final n1 = a.stamped("alpha", []);
    final n2 = a.stamped("beta", []);
    final n3 = b.stamped("alpha", []);
    check(n1.key != null && n1.key == n3.key && n1.key != n2.key, "stamp tags are part of the key");
    check(a.withElementNames(CadKit.ShapeKind.Face, ["x", "", "", "", "", ""]).key
      != a.withElementNames(CadKit.ShapeKind.Face,
      ["y", "", "", "", "", ""]).key,
      "seeded names are part of the key");
    check(a.cloneShape().key == a.key, "a clone is the same shape");
    // Placement and parts.
    final p1 = Part.box(1, 2, 3);
    final p2 = Part.box(1, 2, 3);
    final p3 = Part.box(1, 2, 3, Min, Center, Max);
    check(p1.shape.key != null && p1.shape.key == p2.shape.key && p1.shape.key != p3.shape.key,
      "Part.box keys follow alignment");
    final l1 = p1.placed(Location.translation(Vector(1, 2, 3)));
    final l2 = p2.placed(Location.translation(Vector(1,
      2,
      3)));
    check(l1.shape.key != null && l1.shape.key == l2.shape.key && l1.shape.key != p1.shape.key, "placement keys");
    final pr1 = Part.prism([Vector(0, 0), Vector(5, 0), Vector(5, 3)], 0, 2);
    final pr2 = Part.prism([
      Vector(0, 0),
      Vector(5, 0),
      Vector(5, 3)
    ],
      0,
      2);
    final pr3 = Part.prism([
      Vector(0, 0),
      Vector(5, 0),
      Vector(5, 4)
    ],
      0,
      2);
    check(pr1.shape.key != null && pr1.shape.key == pr2.shape.key && pr1.shape.key != pr3.shape.key,
      "prism keys follow the polygon");
    check(Part.cylinderAlongY(2, 0, 5, 1, 1).shape.key != null, "cylinderAlongY is keyed");
    check(p1.named("one").shape.key != p1.named("two").shape.key, "Part.named tags differ");
    // Unkeyed sources and propagation.
    final spline = Curve.spline([Vector(0, 0, 0), Vector(1, 1, 0), Vector(2, 0, 0)]);
    check(spline.shape.key != null && spline.shape.key == Curve.spline([
      Vector(0, 0, 0),
      Vector(1, 1, 0),
      Vector(2, 0, 0)
    ]).shape.key,
      "equal splines, equal keys");
    check(spline.shape.key != Curve.spline([Vector(0, 0, 0), Vector(1, 1, 0), Vector(2, 0, 1)]).shape.key,
      "another point, another spline key");
    final raw = Shape.fromOwnedHandle(CadKit.boxChecked(1, 1, 1));
    check(raw.key == null, "a raw native shape has no key");
    check(raw.translate(v(1, 0, 0)).key == null && raw.fuse(a).key == null && a.cut(raw).key == null,
      "null propagates through operations");
    check(Shape.compound([a, b]).key == null, "a compound has no key");
    check(a.fillet(0.1).key != null && a.fillet(0.1).key == b.fillet(0.1).key, "whole-shape fillet is keyed");
    final cs = Curve.polyline([Vector(0, 0, 0), Vector(1, 0, 0)]);
    final ds = Curve.polyline([
      Vector(0, 0, 0),
      Vector(1, 0, 0)
    ]);
    check(cs.shape.key == ds.shape.key, "equal polylines, equal keys");
  }

  /** A shank with a thread on its side face: a keyed primitive carrying a face attribute. */
  static function shank(length:Float = 40, pitch:Float = 1):Shape {
    final part = Part.cylinderSpan(3, -length, 0);
    final attached = Threads.attach(part.shape,
      "cyl.side",
      ThreadSpec("M6", 6, pitch, {starts: 1, hand: RightHand, internal: false}),
      AxisMaximum,
      18,
      22);
    part.close();
    return attached;
  }

  static function attributeText(shape:Shape):String {
    return hex(materia.cad.threads.FaceAttributeCodec.encode(shape.faceAttributes()));
  }

  static function cutter(z:Float):Shape {
    final box = Shape.box(20, 20, 30);
    final moved = box.translate(v(0, 0, z));
    box.close();
    return moved;
  }

  /** Face attributes are part of a shape's key: kept, equal for equal attributes, another for any other. */
  static function attributed():Void {
    final a = shank();
    check(a.faceAttributes().length == 1, "the shank carries its thread");
    check(a.key != null, "an attributed shape keeps a key");
    final b = shank();
    check(b.key == a.key, "the same construction and attributes give the same key");
    check(shank(40, 1.5).key != a.key, "another thread spec gives another key");
    check(shank(41, 1).key != a.key, "another construction gives another key");
    final plain = Part.cylinderSpan(3, -40, 0);
    check(plain.shape.key != null && plain.shape.key != a.key,
      "the plain shape and the threaded one are different keys");
    final detailed = Details.attach(plain.shape, "cyl.side", Knurl(24, 0.3));
    final detailed2 = Details.attach(plain.shape, "cyl.side", Knurl(24, 0.3));
    check(detailed.key != null && detailed.key == detailed2.key && detailed.key != a.key
      && detailed.key != plain.shape.key,
      "a surface detail is keyed the same way");
    check(Details.attach(plain.shape, "cyl.side", Knurl(25, 0.3)).key != detailed.key, "another detail is another key");
    // A clone is the same shape; a canonical form is another shape (as for unattributed ones).
    check(a.cloneShape().key == a.key, "a clone of an attributed shape has its key");
    final canonical = a.canonical();
    check(canonical.key != null && canonical.key != a.key && attributeText(canonical) == attributeText(a),
      "the canonical form of an attributed shape keeps its attributes and has its own key");
    // Operations: attributed inputs make keyed results.
    final cut = a.cut(cutter(-10));
    check(cut.key != null, "a cut of an attributed shape is keyed");
    check(Shape.compound([a, shank(41)]).key == null, "a compound stays unkeyed");
    for (s in [a, b, plain.shape, detailed, detailed2, canonical, cut]) s.close();
  }

  /** Cached booleans of attributed shapes: same bytes and attributes as the uncached history path, and no boolean on a hit. */
  static function attributedBooleans():Void {
    final store = freshStore();
    DiskStore.useProcess(null);
    // The reference: with the tier off the result is the canonical form of the history path.
    final tool = cutter(-10);
    final base = shank();
    final reference = base.cut(tool);
    final referenceBytes = hex(reference.toBytes());
    final referenceAttributes = attributeText(reference);
    // The history path's own result (not through the cache) carries the same attributes by name and spec.
    final operation = base.cutOperation(tool);
    final history = operation.resultShape();
    operation.close();
    check(history.faceAttributes().length == reference.faceAttributes().length && history.faceAttributes().length > 0,
      "the history path carries the thread into the cut");
    check(attributeText(history) == referenceAttributes, "the cached path's attributes are the history path's");
    final names = [for (attribute in history.faceAttributes()) attribute.faceName];
    final restoredNames = [for (attribute in reference.faceAttributes()) attribute.faceName];
    check(names.join(",") == restoredNames.join(","),
      "and the same face names: " + names.join(",") + " vs " + restoredNames.join(","));
    for (attribute in reference.faceAttributes()) {
      check(Threads.namedIndices(reference, attribute.faceName).length == 1,
        "every attribute's face still resolves by name in the result");
    }
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final first = shank().cut(cutter(-10));
    final s1 = OpCache.snapshot();
    check(s1.misses == 1 && s1.hits == 0 && s1.unkeyedCount == 0,
      "the attributed cut is a keyed miss: " + s1.misses + "/" + s1.hits + "/" + s1.unkeyedCount);
    check(hex(first.toBytes()) == referenceBytes && attributeText(first) == referenceAttributes,
      "the cached miss equals the tier-off result in bytes and attributes");
    final second = shank().cut(cutter(-10));
    final s2 = OpCache.snapshot();
    check(s2.misses == 1 && s2.hits == 1,
      "the second build is a hit that runs no boolean: " + s2.misses + "/" + s2.hits);
    check(hex(second.toBytes()) == referenceBytes
      && attributeText(second) == referenceAttributes && second.key == first.key,
      "the hit returns the same bytes, attributes and key");
    check(shank(40, 1.5).cut(cutter(-10)).key != first.key, "another attribute is another result key");
    // Fuse of attributed shapes, and through Part.fuseAll / subtractAll (the path PosedParts.box takes).
    final fused = shank().fuse(cutter(-50));
    check(fused.key != null && fused.faceAttributes().length == 1,
      "a fuse of an attributed shape is keyed and keeps its thread");
    final partA = Part(shank());
    final partB = Part(cutter(-50));
    OpCache.resetStats();
    final viaAll = Part.fuseAll([partA, partB]);
    final s3 = OpCache.snapshot();
    check(s3.unkeyedCount == 0 && s3.historyUnkeyed == 0,
      "fuseAll of an attributed part uses the cached boolean: " + s3.unkeyedCount + "/" + s3.historyUnkeyed);
    check(hex(viaAll.shape.toBytes()) == hex(fused.toBytes()) && attributeText(viaAll.shape) == attributeText(fused),
      "and gives the same result as Shape.fuse");
    // Verify mode accepts an honest entry, refuses a planted one.
    DiskStore.forceVerify(true);
    final verified = shank().cut(cutter(-10));
    check(hex(verified.toBytes()) == referenceBytes && OpCache.snapshot().verified >= 1,
      "verify mode recomputes an attributed hit and agrees");
    final files = [for (name in [for (_e in std.fs.Files.list(store.directory).unwrap()) _e.name])
      if (name.endsWith(".memo")) name];
    final planted = Shape.box(7, 7, 7).toBytes();
    for (name in files) std.fs.Files.write(store.directory + "/" + name, entry(planted)).unwrap();
    var message = "";
    try shank().cut(cutter(-10)) catch (error:Exception) message = '$error';
    DiskStore.forceVerify(null);
    check(message.contains("stale"), "verify mode refuses a planted wrong entry for an attributed cut: " + message);
    DiskStore.useProcess(null);
    store.clear();
  }

  static function cache():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final first = block(10);
    final bytes = first.toBytes();
    final s1 = OpCache.snapshot();
    check(first.key != null && s1.misses == 2 && s1.hits == 0,
      "two keyed booleans, both misses: " + s1.misses + "/" + s1.hits);
    check(store.count() == 2, "each stored once: " + store.count());
    check(hex(first.canonical().toBytes()) == hex(bytes), "a keyed result is already the canonical form");
    final second = block(10);
    final s2 = OpCache.snapshot();
    check(s2.misses == 2 && s2.hits == 2, "the second build runs no boolean: " + s2.misses + "/" + s2.hits);
    check(hex(second.toBytes()) == hex(bytes) && second.key == first.key, "and returns the same bytes and key");
    check(hex(block(11).toBytes()) != hex(bytes), "another parameter is another result");
    // The persistent tier off gives the same bytes.
    DiskStore.useProcess(null);
    final off = block(10);
    check(hex(off.toBytes()) == hex(bytes), "with the tier off the result is the same canonical bytes");
    // A hit returns what the store holds; verify mode refuses a planted wrong entry.
    DiskStore.useProcess(store);
    final files = [for (name in [for (_e in std.fs.Files.list(store.directory).unwrap()) _e.name])
      if (name.endsWith(".memo")) name];
    check(files.length == 3, "three entries now (block 11 added one cut; its fuse of the holes hit): " + files.length);
    final planted = Shape.box(7, 7, 7).toBytes();
    block(10);
    OpCache.resetStats();
    // Overwrite every entry with a wrong shape: the next build reads it back.
    for (name in files) std.fs.Files.write(store.directory + "/" + name, entry(planted)).unwrap();
    final fooled = block(10);
    check(OpCache.snapshot().hits >= 1 && hex(fooled.toBytes()) != hex(bytes),
      "a hit returns what is stored (so the key must be right)");
    DiskStore.forceVerify(true);
    var message = "";
    try block(10) catch (error:Exception) message = '$error';
    DiskStore.forceVerify(null);
    check(message.contains("stale"), "verify mode refuses a planted wrong entry: " + message);
    store.clear();
    DiskStore.forceVerify(true);
    final honest = block(10);
    final verified = OpCache.snapshot().verified;
    final again = block(10);
    DiskStore.forceVerify(null);
    check(hex(honest.toBytes()) == hex(bytes) && hex(again.toBytes()) == hex(bytes),
      "verify mode accepts honest entries");
    check(OpCache.snapshot().verified > verified, "and counts the verified hits");
    store.clear();
    DiskStore.useProcess(null);
  }

  static function parts():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    function build():Part {
      final base = Part.box(20, 20, 10);
      final tools = [
        Part.cylinderSpan(3, -1, 12, 4, 4),
        Part.cylinderSpan(2, -1, 12, -4, -4),
        Part.cylinderAlongY(1.5, -15, 15, 0, 5)
      ];
      final result = base.subtractAll(tools);
      base.close();
      for (t in tools) t.close();
      return result;
    }
    final a = build();
    check(a.shape.key != null && a.solidCount() == 1, "subtractAll of keyed parts is keyed");
    final s1 = OpCache.snapshot();
    check(s1.misses > 0 && s1.unkeyedCount == 0, "its booleans were cached ones: " + s1.misses + "/" + s1.unkeyedCount);
    final b = build();
    final s2 = OpCache.snapshot();
    check(s2.misses == s1.misses && s2.hits == s1.misses && hex(a.shape.toBytes()) == hex(b.shape.toBytes()),
      "a rebuild is all hits with the same bytes");
    final fused = Part.fuseAll([
      Part.box(1, 1, 1),
      Part.box(1, 1, 1).translated(Vector(5, 0, 0)),
      Part.box(2, 2, 2).translated(Vector(0, 5, 0))
    ]);
    check(fused.shape.key != null && fused.solidCount() == 3, "fuseAll of keyed parts is keyed");
    // combine keeps its operation history (the parametric layer relies on it).
    final combined = Part.box(2, 2, 2).combine(Part.box(1, 1, 1), Subtract);
    check(combined.operation != null && combined.shape.key != null, "combine keeps its history and is keyed");
    store.clear();
    DiskStore.useProcess(null);
  }

  /** Sections like the hob's: closed polylines at stepped heights and twists. */
  static function sections(twist:Float):Array<Curve> {
    final out:Array<Curve> = [];
    for (i in 0...4) {
      final z = i * 3.0;
      final r = 4 + 0.2 * i;
      final a = twist * i;
      final points = [for (k in 0...6) Vector(r * Math.cos(a + k * Math.PI / 3),
        r * Math.sin(a + k * Math.PI / 3), z)];
      out.push(Curve.polyline(points, true));
    }
    return out;
  }

  static function closeAll(curves:Array<Curve>):Void for (c in curves) c.close();

  static function loftClip(twist:Float):Part {
    final s = sections(twist);
    final base = Part.loft(s, false);
    closeAll(s);
    final blank = Part.cylinderSpan(6, -1, 11);
    final clipped = base.combineKept(blank, materia.cad.modeling.Mode.Intersect);
    final tool = Part.cylinderSpan(1, -2, 12, 0.5, 0);
    final result = clipped.subtractAll([tool]);
    base.close();
    blank.close();
    clipped.close();
    tool.close();
    return result;
  }

  /** Lofts and splines are keyed; a clipped loft is cached like any other keyed boolean. */
  static function lofts():Void {
    final a = sections(0.1);
    final b = sections(0.1);
    final c = sections(0.2);
    final la = Part.loft(a, false);
    final lb = Part.loft(b, false);
    final lc = Part.loft(c, false);
    final lr = Part.loft(sections(0.1),
      true);
    check(la.shape.key != null && la.shape.key == lb.shape.key, "equal sections, equal loft keys");
    check(la.shape.key != lc.shape.key, "other sections, another loft key");
    check(la.shape.key != lr.shape.key, "the ruled flag is part of the loft key");
    final reordered = sections(0.1);
    reordered.reverse();
    check(Part.loft(reordered, false).shape.key != la.shape.key, "section order is part of the loft key");
    // A section with no key makes an unkeyed loft, with the reason carried along.
    final rawSection = Curve(Shape.fromOwnedHandle(CadKit.polylineChecked([
      v(0, 0, 0),
      v(2, 0, 0),
      v(2, 2, 0),
      v(0, 2, 0)
    ],
      1)));
    final other = Curve.polyline([Vector(0, 0, 3), Vector(2, 0, 3), Vector(2, 2, 3), Vector(0, 2, 3)],
      true);
    final unkeyed = Part.loft([rawSection, other], false);
    check(unkeyed.shape.key == null, "a loft with an unkeyed section is unkeyed");
    // combineKept: cached when keyed, exactly `combine` (with history) when not.
    final kept = la.combineKept(Part.cylinderSpan(6, -1, 11), materia.cad.modeling.Mode.Intersect);
    check(kept.shape.key != null && kept.operation == null,
      "combineKept of keyed parts is a keyed result without history");
    final plain = unkeyed.combineKept(Part.box(1, 1, 1), materia.cad.modeling.Mode.Add);
    check(plain.operation != null && plain.shape.key == null,
      "combineKept of an unkeyed part is combine, with its history");
    closeAll(a);
    closeAll(b);
    closeAll(c);
    // Cached: the second build runs no boolean and gives the same bytes; with the tier off the bytes are the same again.
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final first = loftClip(0.1);
    final s1 = OpCache.snapshot();
    check(first.shape.key != null && s1.misses >= 2 && s1.unkeyedCount == 0,
      "a clipped loft was all cached booleans: " + s1.misses + "/" + s1.unkeyedCount);
    final bytes = first.shape.toBytes();
    final second = loftClip(0.1);
    final s2 = OpCache.snapshot();
    check(s2.misses == s1.misses && s2.hits == s1.misses, "the rebuild ran no boolean: " + s2.misses + "/" + s2.hits);
    check(hex(second.shape.toBytes()) == hex(bytes) && second.shape.key == first.shape.key,
      "and gave the same bytes and key");
    check(hex(loftClip(0.2).shape.toBytes()) != hex(bytes), "another twist is another result");
    DiskStore.useProcess(null);
    final off = loftClip(0.1);
    check(hex(off.shape.toBytes()) == hex(bytes), "with the tier off the clipped loft has the same canonical bytes");
    DiskStore.forceVerify(true);
    DiskStore.useProcess(store);
    try {
      final verified = loftClip(0.1);
      check(hex(verified.shape.toBytes()) == hex(bytes), "verify mode accepts a clipped loft");
    } catch (error:Exception) {
      DiskStore.forceVerify(null);
      DiskStore.useProcess(null);
      throw error;
    }
    DiskStore.forceVerify(null);
    DiskStore.useProcess(null);
    store.clear();
  }

  static function loftKeptBytes(twist:Float, ruled:Bool = false):String {
    final s = sections(twist);
    final part = Part.loftKept(s, ruled);
    closeAll(s);
    final bytes = hex(part.shape.toBytes());
    part.close();
    return bytes;
  }

  /** `Part.loftKept` is a cached constructor: miss then hit equal to the bit, no native loft on a hit, history-free. */
  static function loftCache():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final s = sections(0.1);
    final first = Part.loftKept(s, false);
    closeAll(s);
    final s1 = OpCache.snapshot();
    check(first.shape.key != null && first.operation == null && s1.misses == 1 && s1.hits == 0,
      "a keyed loftKept is one miss, a keyed result without history: " + s1.misses + "/" + s1.hits);
    check(store.count() == 1, "stored once");
    final plain = sections(0.1);
    final history = Part.loft(plain, false);
    closeAll(plain);
    check(history.shape.key != first.shape.key,
      "loftKept and loft name different result forms, so they have different keys");
    final bytes = hex(first.shape.toBytes());
    check(hex(first.shape.canonical().toBytes()) == bytes, "the kept loft is already the canonical form");
    check(loftKeptBytes(0.1) == bytes, "a rebuild gives the same bytes");
    final s2 = OpCache.snapshot();
    check(s2.misses == 1 && s2.hits == 1, "and runs no native loft: " + s2.misses + "/" + s2.hits);
    check(loftKeptBytes(0.2) != bytes, "other sections are another entry");
    check(loftKeptBytes(0.1, true) != bytes, "the ruled flag is another entry");
    check(store.count() == 3, "three entries: " + store.count());
    // A section with no key bypasses the cache and is exactly `loft`.
    final raw = Curve(Shape.fromOwnedHandle(CadKit.polylineChecked([v(0, 0, 0), v(2, 0, 0), v(2, 2, 0), v(0, 2, 0)],
      1)));
    final top = Curve.polyline([Vector(0,
      0, 3), Vector(2, 0, 3), Vector(2, 2, 3), Vector(0, 2, 3)], true);
    OpCache.resetStats();
    final bypass = Part.loftKept([raw, top], false);
    check(bypass.shape.key == null && bypass.operation != null && OpCache.snapshot().misses == 0,
      "an unkeyed section behaves exactly like loft, with its history");
    // The persistent tier off gives the same bytes.
    DiskStore.useProcess(null);
    check(loftKeptBytes(0.1) == bytes, "with the tier off the loft has the same canonical bytes");
    // Verify mode accepts an honest entry and refuses a planted wrong one.
    DiskStore.useProcess(store);
    DiskStore.forceVerify(true);
    try {
      check(loftKeptBytes(0.1) == bytes, "verify mode accepts an honest loft entry");
      final files =
        [for (name in [for (_e in std.fs.Files.list(store.directory).unwrap()) _e.name]) if (name.endsWith(".memo"))
        name];
      final planted = Shape.box(7, 7, 7).toBytes();
      for (name in files) std.fs.Files.write(store.directory + "/" + name, entry(planted)).unwrap();
      var message = "";
      try loftKeptBytes(0.1) catch (error:Exception) message = '$error';
      check(message.contains("stale"), "verify mode refuses a planted wrong loft entry: " + message);
    } catch (error:Exception) {
      DiskStore.forceVerify(null);
      DiskStore.useProcess(null);
      throw error;
    }
    DiskStore.forceVerify(null);
    DiskStore.useProcess(null);
    store.clear();
  }

  static function sameProps(a:PhysicalProperties,
      b:PhysicalProperties):Bool return hex(a.toBytes()) == hex(b.toBytes());

  static function queryStats(name:String):materia.cad.cache.OpCache.OpQuery {
    return OpCache.snapshot().queries.get(name) ?? materia.cad.cache.OpCache.OpQuery(0, 0, 0, 0.0);
  }

  /** Mass properties and face descriptors of keyed shapes: kept on disk, equal to a recomputation, independent of meshing. */
  static function queries():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    // The answers do not depend on whether the shape was meshed: that is what lets them be a function of the key.
    final probe = block(10);
    final meshed = block(10);
    meshed.tessellate(0.1, 0.5);
    DiskStore.useProcess(null);
    final plainProps = probe.massProperties();
    final meshedProps = meshed.massProperties();
    final plainFaces = GeometricConnectors.describeFaces(probe);
    final meshedFaces = GeometricConnectors.describeFaces(meshed);
    check(sameProps(plainProps, meshedProps), "mass properties are the same before and after meshing");
    check(plainFaces == meshedFaces, "face descriptors are the same before and after meshing");
    DiskStore.useProcess(store);
    OpCache.resetStats();
    // Mass properties.
    final a = block(10);
    final b = block(10);
    final c = block(11);
    final base = store.count();
    final p1 = a.massProperties();
    check(queryStats("mass").misses == 1 && queryStats("mass").hits == 0 && store.count() == base + 1,
      "a first query is a miss and is stored");
    final p2 = b.massProperties();
    check(queryStats("mass").misses == 1 && queryStats("mass").hits == 1,
      "the same construction, another shape object: a hit, no recomputation");
    check(sameProps(p1, p2) && sameProps(p1, plainProps), "a hit equals the computed answer to the bit");
    c.massProperties();
    check(queryStats("mass").misses == 2 && store.count() == base + 2, "another shape is another entry");
    // The tier off, an unkeyed shape: computed as always, nothing stored or counted.
    DiskStore.useProcess(null);
    check(sameProps(block(10).massProperties(), p1), "with the tier off the answer is the same");
    DiskStore.useProcess(store);
    final unkeyed = block(10).unkeyed("test");
    final before = queryStats("mass");
    check(sameProps(unkeyed.massProperties(), p1) && queryStats("mass").hits == before.hits
      && queryStats("mass").misses == before.misses && store.count() == base + 2,
      "an unkeyed shape bypasses the cache");
    // Face descriptors.
    final f1 = GeometricConnectors.describeFaces(a);
    check(queryStats("describe-faces").misses == 1 && f1 == plainFaces, "descriptors: first query is a miss");
    final f2 = GeometricConnectors.describeFaces(b);
    check(queryStats("describe-faces").hits == 1 && f2 == f1, "descriptors: a hit equals the computed text");
    check(GeometricConnectors.describeFaces(c) != f1 && queryStats("describe-faces").misses == 2,
      "descriptors: another shape, another entry");
    DiskStore.useProcess(null);
    check(GeometricConnectors.describeFaces(block(10)) == f1, "descriptors: tier off, same text");
    DiskStore.useProcess(store);
    // A hit returns what is stored; verify mode accepts an honest entry and refuses a planted one.
    DiskStore.forceVerify(true);
    final honest = block(10).massProperties();
    DiskStore.forceVerify(null);
    check(sameProps(honest, p1) && queryStats("mass").verified == 1, "verify mode accepts an honest entry");
    final kmass = OpCache.queryKey("mass", "materia.cad.Shape", a, "");
    final kfaces = OpCache.queryKey("describe-faces",
      "materia.cad.parametric.GeometricConnectors",
      a,
      "");
    check(kmass != null && kfaces != null && kmass != kfaces, "each query has its own store key");
    check(OpCache.queryKey("mass", "materia.cad.Shape", unkeyed, "") == null, "an unkeyed shape has no store key");
    if (kmass != null && kfaces != null) {
      store.write(kmass, c.massProperties().toBytes());
      DiskStore.forceVerify(true);
      var message = "";
      try block(10).massProperties() catch (error:Exception) message = '$error';
      DiskStore.forceVerify(null);
      check(message.contains("stale"), "verify mode refuses a planted wrong mass entry: " + message);
      store.write(kfaces, Bytes.ofString("[]"));
      DiskStore.forceVerify(true);
      message = "";
      try GeometricConnectors.describeFaces(block(10)) catch (error:Exception) message = '$error';
      DiskStore.forceVerify(null);
      check(message.contains("stale"), "verify mode refuses planted wrong descriptors: " + message);
      // Damaged bytes are a miss, recomputed and rewritten.
      store.write(kmass, Bytes.ofString("junk"));
      check(sameProps(block(10).massProperties(), p1), "a damaged entry is a miss");
      check(sameProps(block(10).massProperties(), p1), "and was rewritten whole");
    }
    store.clear();
    DiskStore.useProcess(null);
  }

  static function meshHex(m:Mesh):String return hex(m.toBytes());

  static function boundsText(s:Shape):String {
    final b = s.bounds();
    final lo = b.get_min();
    final hi = b.get_max();
    return [lo.get_x(), lo.get_y(), lo.get_z(), hi.get_x(), hi.get_y(), hi.get_z()].join(",");
  }

  /** Area of the triangles a mesh puts in the range of face `index`. */
  static function rangeArea(m:Mesh, first:Int, count:Int):Float {
    var total = 0.0;
    var t = 0;
    while (t < count) {
      final pts = [for (k in 0...3) {
        final vi = m.indices.getInt32((first + t + k) * 4);
        [for (c in 0...3) m.vertices.getDouble((vi * 3 + c) * 8)];
      }];
      final ux = pts[1][0] - pts[0][0];
      final uy = pts[1][1] - pts[0][1];
      final uz = pts[1][2] - pts[0][2];
      final wx = pts[2][0] - pts[0][0];
      final wy = pts[2][1] - pts[0][1];
      final wz = pts[2][2] - pts[0][2];
      final cx = uy * wz - uz * wy;
      final cy = uz * wx - ux * wz;
      final cz = ux * wy - uy * wx;
      total += 0.5 * Math.sqrt(cx * cx + cy * cy + cz * cz);
      t += 3;
    }
    return total;
  }

  /** Tessellation is pure (meshes a copy) and a keyed shape's mesh is kept on disk. */
  static function tessellation():Void {
    DiskStore.useProcess(null);
    // Purity: the shape is not changed by meshing, and a mesh does not depend on what was meshed before.
    final s = block(10);
    final before = boundsText(s);
    final fine = s.tessellate(0.01, 0.5);
    check(boundsText(s) == before, "meshing leaves bounds() as they were");
    final coarse = s.tessellate(1.0, 0.5);
    check(meshHex(coarse) == meshHex(block(10).tessellate(1.0, 0.5)),
      "a coarse mesh after a fine one equals a fresh coarse mesh");
    check(meshHex(fine) == meshHex(block(10).tessellate(0.01, 0.5)), "and the fine one equals a fresh fine mesh");
    check(s.tessellate(1.0, 0.5) == coarse, "the same request returns the same mesh");
    final rel = s.tessellateRelative(0.005, 0.5);
    check(meshHex(rel) == meshHex(block(10).tessellateRelative(0.005, 0.5)),
      "a relative mesh does not depend on earlier meshes");
    final ball = Shape.sphere(7);
    final tight = boundsText(ball);
    ball.tessellate(0.001, 0.2);
    check(boundsText(ball) == tight, "a sphere's bounds stay tight after meshing");
    // The mesh's face indices are the shape's own: each range's triangles have the area of that face.
    var worst = 0.0;
    for (r in fine.faceRanges) {
      final face = s.subshape(CadKit.ShapeKind.Face, r.faceIndex);
      final area = face.area();
      worst = Math.max(worst, Math.abs(rangeArea(fine, r.firstIndex, r.indexCount) - area) / Math.max(area, 1e-9));
    }
    check(fine.faceRanges.length == s.subshapeCount(CadKit.ShapeKind.Face) && worst < 0.01,
      "mesh face ranges map to the shape's faces by area: " + worst);
    final edgeCount = s.subshapeCount(CadKit.ShapeKind.Edge);
    var badEdge = false;
    for (i in 0...(fine.edgeIds.length / 4).toInt()) {
      final id = fine.edgeIds.getInt32(i * 4);
      if (id < 0 || id >= edgeCount) badEdge = true;
    }
    check(!badEdge, "mesh edge ids are the shape's edge indices");
    // The mesh round-trips as bytes, exactly.
    final back = Mesh.fromBytes(fine.toBytes());
    check(meshHex(back) == meshHex(fine) && back.vertexCount == fine.vertexCount && back.indexCount == fine.indexCount
      && back.linearDeflection == fine.linearDeflection && back.faceRanges.length == fine.faceRanges.length,
      "a mesh round-trips through bytes in every field");
    var failed = false;
    try Mesh.fromBytes(Bytes.ofString("xx")) catch (_:Exception) failed = true;
    check(failed, "a short mesh buffer is refused");
    final extra = fine.toBytes();
    final padded = Bytes.alloc(extra.length + 1);
    padded.blit(0, extra, 0, extra.length);
    failed = false;
    try Mesh.fromBytes(padded) catch (_:Exception) failed = true;
    check(failed, "a mesh buffer with trailing bytes is refused");
    // The persistent tier.
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final a = block(10);
    final b = block(10);
    final c = block(11);
    final m1 = a.tessellate(0.05, 0.5);
    check(queryStats("tessellate").misses == 1 && queryStats("tessellate").hits == 0, "a first mesh is a miss");
    final m2 = b.tessellate(0.05, 0.5);
    check(queryStats("tessellate").hits == 1 && queryStats("tessellate").misses == 1,
      "the same construction, another shape object: a hit, no tessellation");
    check(meshHex(m1) == meshHex(m2), "a hit equals the computed mesh to the bit");
    a.tessellate(0.05, 0.5);
    check(queryStats("tessellate").hits == 1, "the shape's own memory answers a repeat without touching the store");
    a.tessellate(0.5, 0.5);
    check(queryStats("tessellate").misses == 2, "other deflections are other entries");
    a.tessellate(0.05, 0.25);
    check(queryStats("tessellate").misses == 3, "another angular deflection is another entry");
    c.tessellate(0.05, 0.5);
    check(queryStats("tessellate").misses == 4, "another shape is another entry");
    final relA = a.tessellateRelative(0.01, 0.5);
    final relB = block(10).tessellateRelative(0.01, 0.5);
    check(meshHex(relA) == meshHex(relB) && queryStats("tessellate").hits >= 2,
      "relative meshes are cached by their resolved deflection");
    DiskStore.useProcess(null);
    check(meshHex(block(10).tessellate(0.05, 0.5)) == meshHex(m1), "with the tier off the mesh is the same");
    DiskStore.useProcess(store);
    final unkeyed = block(10).unkeyed("test");
    final seen = queryStats("tessellate");
    check(meshHex(unkeyed.tessellate(0.05, 0.5)) == meshHex(m1)
      && queryStats("tessellate").hits == seen.hits && queryStats("tessellate").misses == seen.misses,
      "an unkeyed shape bypasses the cache and gives the same mesh");
    // Verify mode and damage.
    DiskStore.forceVerify(true);
    final honest = block(10).tessellate(0.05, 0.5);
    DiskStore.forceVerify(null);
    check(meshHex(honest) == meshHex(m1) && queryStats("tessellate").verified == 1,
      "verify mode accepts an honest entry");
    final params = ShapeKey.number(0.05) + "," + ShapeKey.number(0.5);
    final key = OpCache.queryKey("tessellate", "materia.cad.Shape", a, params);
    check(key != null, "a keyed shape has a mesh store key");
    if (key != null) {
      store.write(key, c.tessellate(0.05, 0.5).toBytes());
      DiskStore.forceVerify(true);
      var message = "";
      try block(10).tessellate(0.05, 0.5) catch (error:Exception) message = '$error';
      DiskStore.forceVerify(null);
      check(message.contains("stale"), "verify mode refuses a planted wrong mesh: " + message);
      store.write(key, Bytes.ofString("junk"));
      check(meshHex(block(10).tessellate(0.05, 0.5)) == meshHex(m1), "a damaged entry is a miss");
      check(meshHex(block(10).tessellate(0.05, 0.5)) == meshHex(m1), "and was rewritten whole");
    }
    store.clear();
    DiskStore.useProcess(null);
  }

  /** `canonical` is an operation on the key: another shape to anything keyed on how it was made. */
  static function canonicalKeys():Void {
    final a = block(10);
    final b = block(10);
    final ca = a.canonical();
    final cb = b.canonical();
    check(ca.key != null && ca.key != a.key, "the canonical form has its own key");
    check(ca.key == cb.key, "equal construction, equal canonical keys");
    check(block(11).canonical().key != ca.key, "another shape, another canonical key");
    check(ca.canonical().key != ca.key && ca.canonical().key == ca.canonical().key,
      "canonical of canonical is a further, deterministic key");
    final un = Shape.box(1, 2, 3).unkeyed("test").canonical();
    check(un.key == null, "an unkeyed shape stays unkeyed");
    // Queries on a canonical keyed shape are cached under its own key.
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final m1 = ca.massProperties();
    final m2 = cb.massProperties();
    check(queryStats("mass").misses == 1 && queryStats("mass").hits == 1 && sameProps(m1, m2),
      "queries on canonical keyed shapes are cached");
    store.clear();
    DiskStore.useProcess(null);
  }

  /** Several tools in one native cut: the same solid as fusing the tools first, kept in the cache. */
  static function cutMany():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    function tools():Array<Part> return [
      Part.cylinderSpan(3, -1, 21, -8, 0),
      Part.cylinderSpan(3, -1, 21, -5, 0),
      Part.cylinderSpan(2, -1, 21, 10, 10),
      Part.box(6, 6, 6).translated(Vector(0, -12, 0))
    ];
    final base = Part.box(40, 40, 20);
    final many = tools();
    final fused = Part.fuseAll(many);
    final reference = base.combineKept(fused, Subtract);
    final kept = base.subtractAll(many);
    check(kept.shape.key != null, "a keyed multi-tool cut is keyed");
    check(Math.abs(kept.volume() - reference.volume()) < 1e-6 * reference.volume(),
      "same volume as fusing the tools first: " + kept.volume() + " vs " + reference.volume());
    check(kept.shape.subshapeCount(CadKit.ShapeKind.Face) == reference.shape.subshapeCount(CadKit.ShapeKind.Face),
      "same face count");
    check(kept.shape.subshapeCount(CadKit.ShapeKind.Solid) == 1, "one solid");
    final before = OpCache.snapshot();
    final again = base.subtractAll(tools());
    final after = OpCache.snapshot();
    check(hex(again.shape.toBytes()) == hex(kept.shape.toBytes()), "a second cut gives the same bytes");
    check(after.hits == before.hits + 1 && after.misses == before.misses,
      "and is a cache hit: " + after.hits + "/" + after.misses);
    final order = tools();
    order.reverse();
    check(base.subtractAll(order).shape.key != kept.shape.key, "the tool order is part of the key");
  }

  /** `common` of shapes whose bounding boxes are apart is the empty shape without a native boolean. */
  static function commonApart():Void {
    final store = freshStore();
    DiskStore.useProcess(store);
    OpCache.resetStats();
    final box = Part.box(10, 10, 10);
    final far = Part.box(10, 10, 10).translated(Vector(30, 0, 0));
    final empty = box.shape.common(far.shape);
    final snapshot = OpCache.snapshot();
    check(empty.key != null && empty.key == box.shape.common(far.shape).key,
      "an apart common is keyed, the same key each time");
    check(snapshot.misses == 0 && snapshot.hits == 0, "and runs no boolean: " + snapshot.misses + "/" + snapshot.hits);
    check(Math.abs(empty.volume()) < 1e-9 && empty.subshapeCount(CadKit.ShapeKind.Solid) == 0, "it is empty");
    check(hex(empty.canonical().toBytes()) == hex(empty.toBytes()), "in canonical form");
    final near = Part.box(10, 10, 10).translated(Vector(10, 0, 0));
    final touching = box.shape.common(near.shape);
    check(OpCache.snapshot().misses == 1, "boxes that touch still go to the kernel");
    check(Math.abs(touching.volume()) < 1e-9, "and share no volume");
    final overlapping = Part.box(10, 10, 10).translated(Vector(5, 0, 0));
    check(Math.abs(box.shape.common(overlapping.shape).volume() - 500) < 1e-6, "overlapping boxes give their overlap");
  }

  public static function main():Void run();

  public static function run():Void {
    keys();
    noCanonicalForm();
    attributed();
    cache();
    attributedBooleans();
    parts();
    lofts();
    loftCache();
    queries();
    canonicalKeys();
    tessellation();
    cutMany();
    commonApart();
    println("shape key smoke: " + passed + " checks passed");
  }
}
