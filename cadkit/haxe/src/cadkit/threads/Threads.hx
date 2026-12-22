package cadkit.threads;

import CadKit;
import cadkit.ElementNames;
import cadkit.Shape;
import cadkit.modeling.Location;
import cadkit.modeling.Model;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.threads.ThreadedFace.ThreadStart;
import materia.project.ThreadRenderData;

/** A named face's visible thread interval and its frame, derived from the current B-rep. */
class ResolvedThread {
  public final attribute:ThreadedFace;
  public final faceIndex:Int;
  public final frame:Plane;
  public final length:Float;
  public final radius:Float;
  public final partial:Bool;
  public final ringAtStart:Bool;
  public final ringAtEnd:Bool;

  public function new(attribute:ThreadedFace,
      faceIndex:Int,
      frame:Plane,
      length:Float,
      radius:Float,
      ringAtStart:Bool,
      ringAtEnd:Bool) {
    this.attribute = attribute;
    this.faceIndex = faceIndex;
    this.frame = frame;
    this.length = length;
    this.radius = radius;
    this.ringAtStart = ringAtStart;
    this.ringAtEnd = ringAtEnd;
    partial = ringAtStart || ringAtEnd;
  }
}

/** Thread identity is topological. Dimensions never select or repair a threaded face. */
class Threads {
  public static function namedIndices(shape:Shape, name:String):Array<Int> {
    if (!ElementNames.isStrong(name)) throw 'Thread face name is weak: $name';
    var names = shape.elementNames(CadKit.ShapeKind.Face);
    var aliases = shape.elementAliases(CadKit.ShapeKind.Face);
    var matches = ElementNames.match(name, names);
    var indices:Array<Int> = [];
    for (index in 0...names.length) {
      var found = matches[index].grade == ElementNames.EXACT;
      if (!found && aliases[index].length > 0) for (match in ElementNames.match(name,
        aliases[index])) if (match.grade == ElementNames.EXACT) found = true;
      if (found) indices.push(index);
    }
    return indices;
  }

  public static function namedIndex(shape:Shape, name:String):Int {
    var indices = namedIndices(shape, name);
    if (indices.length != 1) throw 'Thread face $name is ${indices.length == 0 ? "missing" : "ambiguous"}';
    return indices[0];
  }

  /** Bounds along the actual surface axis, independent of world placement and tessellation. */
  public static function extent(face:Shape):{minimum:Float, maximum:Float} {
    var kind = face.surfaceKind();
    if (kind != CadKit.SurfaceKind.Cylinder
      && kind != CadKit.SurfaceKind.Cone) throw "Thread needs a cylindrical or conical face";
    var axis = face.faceAxis();
    var origin = Vector.fromNative(axis.get_origin());
    var direction = Vector.fromNative(axis.get_direction());
    var aligned = new Location(new Plane(origin,
      Vector.fromNative(axis.get_reference()), direction)).inverse().apply(face);
    var bounds:CadKit.Bounds;
    try {
      bounds = aligned.bounds();
      aligned.close();
    } catch (error:Exception) {
      aligned.close();
      throw error;
    }
    var minimum = bounds.get_min().get_z(), maximum = bounds.get_max().get_z();
    if (!Math.isFinite(minimum) || maximum <= minimum) throw "Thread face has no axial extent";
    return {minimum: minimum, maximum: maximum};
  }

  /**
   * The faces a thread bound to `name` covers: the face of that name, or, when a cut split it (a tapped bore breaking into a
   * cross hole or a cavity), the pieces it was split into. Empty when neither survives.
   */
  public static function boundFaces(shape:Shape, name:String):Array<Int> {
    var exact = namedIndices(shape, name);
    if (exact.length > 0) return exact;
    var names = shape.elementNames(CadKit.ShapeKind.Face), matches = ElementNames.match(name, names);
    return [for (index in 0...names.length) if (matches[index].grade == ElementNames.RELATIVE) index];
  }

  /** The thread that survives on the faces bound to `name` (`boundFaces`), mm along the axis: what a screw can engage. */
  public static function boundLength(shape:Shape, name:String):Float {
    var faces = boundFaces(shape, name), total = 0.0;
    for (thread in ofShape(shape)) if (faces.indexOf(thread.faceIndex) >= 0) total += thread.length;
    return total;
  }

  /**
   * Bind once at creation. Cuts later clip this interval without moving its start. A face that was split takes the thread on
   * each piece, over the one interval from the end of the whole face, so the pieces read as one thread with gaps.
   */
  public static function attach(shape:Shape,
      name:String,
      spec:ThreadSpec,
      start:ThreadStart,
      length:Null<Float> = null,
      offset:Float = 0):Shape {
    if (!Math.isFinite(offset) || offset < 0) throw 'Invalid thread offset on $name';
    var indices = boundFaces(shape, name);
    if (indices.length == 0) throw 'Thread face $name is missing';
    if (indices.length > 1 && namedIndices(shape, name).length > 1) throw 'Thread face $name is ambiguous';
    var pieces:Array<{name:String, origin:Vector, direction:Vector, minimum:Float, maximum:Float}> = [];
    for (index in indices) {
      var face = shape.subshape(CadKit.ShapeKind.Face, index);
      try {
        var axis = face.faceAxis(), span = extent(face);
        pieces.push({
          name: indices.length == 1 ? name : shape.elementName(CadKit.ShapeKind.Face, index),
          origin: Vector.fromNative(axis.get_origin()),
          direction: Vector.fromNative(axis.get_direction()),
          minimum: span.minimum,
          maximum: span.maximum
        });
        face.close();
      } catch (error:Exception) {
        face.close();
        throw error;
      }
    }
    // The whole face's span along the first piece's axis; every piece must lie on that axis.
    var axis = pieces[0], low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
    for (piece in pieces) {
      var along = piece.direction.dot(axis.direction), shift = piece.origin.subtract(axis.origin);
      var across = shift.subtract(axis.direction.scale(shift.dot(axis.direction)));
      if (Math.abs(Math.abs(along) - 1) > 1e-9
        || across.length() > 1e-6) throw 'Thread face $name was split into pieces that are not coaxial';
      for (end in [piece.minimum, piece.maximum]) {
        var at = shift.dot(axis.direction) + along * end;
        low = Math.min(low, at);
        high = Math.max(high, at);
      }
    }
    var direction = start == AxisMinimum ? 1 : -1;
    var mouth = axis.origin.add(axis.direction.scale((direction == 1 ? low : high) + direction * offset));
    var attributes = shape.faceAttributes();
    for (piece in pieces) {
      // The interval in the piece's own axial parameter: the same start point and the same sense along the bore.
      var sense = piece.direction.dot(axis.direction) > 0 ? 1 : -1;
      attributes.push(new ThreadedFace(piece.name, spec, mouth.subtract(piece.origin).dot(piece.direction),
        direction * sense, length));
    }
    var copy = shape.cloneShape();
    copy.setThreadedFaces(attributes);
    return copy;
  }

  /** Common tap-drill tool, from z=0 into -Z. Its name survives into the cut. */
  public static function tappedBore(spec:ThreadSpec, tapDrill:Float, depth:Float):Part {
    if (!spec.internal) throw "Tapped bore needs an internal thread";
    if (!Math.isFinite(tapDrill) || tapDrill <= 0 || tapDrill
      >= spec.majorDiameter) throw 'Tap drill for ${spec.designation} must be positive and below its major diameter';
    var base = Part.cylinderSpan(tapDrill / 2, -depth, 0);
    var named = base.named("bore");
    base.close();
    try {
      var result = new Part(attach(named.shape, "bore:cyl.side", spec, AxisMaximum, depth));
      named.close();
      return result;
    } catch (error:Exception) {
      named.close();
      throw error;
    }
  }

  /** Portable display data is derived on every mesh rebuild, alongside its face ranges. */
  public static function renderData(shape:Shape):Array<ThreadRenderData> {
    return [for (thread in ofShape(shape)) {
      faceName: thread.attribute.faceName, faceIndex: thread.faceIndex, spec: thread.attribute.spec.data(), origin: [
        thread.frame.origin.x,
        thread.frame.origin.y,
        thread.frame.origin.z
      ], xDirection: [
        thread.frame.xDirection.x,
        thread.frame.xDirection.y,
        thread.frame.xDirection.z
      ], direction: [
        thread.frame.normal.x,
        thread.frame.normal.y,
        thread.frame.normal.z
      ], length: thread.length, ringAtStart: thread.ringAtStart, ringAtEnd: thread.ringAtEnd
    }];
  }

  public static function of(part:Model):Array<ResolvedThread> return ofShape(part.shape);

  public static function ofShape(shape:Shape):Array<ResolvedThread> {
    var result:Array<ResolvedThread> = [];
    for (attribute in shape.threadedFaces()) {
      var index = namedIndex(shape, attribute.faceName);
      var face = shape.subshape(CadKit.ShapeKind.Face, index);
      try {
        var span = extent(face), axis = face.faceAxis();
        var end = attribute.length == null ? (attribute.direction
          == 1 ? span.maximum : span.minimum) : attribute.start + attribute.direction * attribute.length;
        var minimum = Math.max(span.minimum, Math.min(attribute.start, end));
        var maximum = Math.min(span.maximum, Math.max(attribute.start, end));
        if (maximum > minimum + 1e-8) {
          var start = attribute.direction == 1 ? minimum : maximum;
          var direction = Vector.fromNative(axis.get_direction());
          var origin = Vector.fromNative(axis.get_origin()).add(direction.scale(start));
          var frame = new Plane(origin, Vector.fromNative(axis.get_reference()), direction.scale(attribute.direction));
          result.push(new ResolvedThread(attribute,
            index,
            frame,
            maximum - minimum,
            axis.get_radius(),
            attribute.direction == 1 ? minimum > span.minimum + 1e-7 : maximum < span.maximum - 1e-7,
            attribute.direction == 1 ? maximum < span.maximum - 1e-7 : minimum > span.minimum + 1e-7));
        }
        face.close();
      } catch (error:Exception) {
        face.close();
        throw 'Thread ${attribute.faceName}: $error';
      }
    }
    return result;
  }
}
