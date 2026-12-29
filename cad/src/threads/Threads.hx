package materia.cad.threads;

import CadKit;
import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.project.ThreadRenderData;

/** A named face's visible thread interval and its frame, derived from the current B-rep. */
class ResolvedThread {
  public final partial:Bool;

  public function new(public final attribute:ThreadedFace,
      public final faceIndex:Int,
      public final frame:Plane,
      public final length:Float,
      public final radius:Float,
      public final ringAtStart:Bool,
      public final ringAtEnd:Bool) {
    partial = ringAtStart || ringAtEnd;
  }
}

/** Thread identity is topological. Dimensions never select or repair a threaded face. */
class Threads {
  public static function namedIndices(shape:Shape, name:String):Array<Int> {
    if (!ElementNames.isStrong(name)) throw 'Thread face name is weak: $name';
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final aliases = shape.elementAliases(CadKit.ShapeKind.Face);
    final matches = ElementNames.match(name, names);
    final indices:Array<Int> = [];
    for (index in 0...names.length) {
      var found = matches[index].grade == ElementNames.EXACT;
      if (!found && aliases[index].length > 0) {
        for (match in ElementNames.match(name,
          aliases[index])) {
          if (match.grade == ElementNames.EXACT) found = true;
        }
      }
      if (found) indices.push(index);
    }
    return indices;
  }

  public static function namedIndex(shape:Shape, name:String):Int {
    final indices = namedIndices(shape, name);
    if (indices.length != 1) throw 'Thread face $name is ${indices.length == 0 ? "missing" : "ambiguous"}';
    return indices[0];
  }

  /** Bounds along the actual surface axis, independent of world placement and tessellation. */
  public static function extent(face:Shape):{minimum:Float, maximum:Float} {
    final kind = face.surfaceKind();
    if (kind != CadKit.SurfaceKind.Cylinder
      && kind != CadKit.SurfaceKind.Cone) {
      throw "Thread needs a cylindrical or conical face";
    }
    final axis = face.faceAxis();
    final origin = Vector.fromNative(axis.get_origin());
    final direction = Vector.fromNative(axis.get_direction());
    final aligned = Location(Plane(origin,
      Vector.fromNative(axis.get_reference()), direction)).inverse().apply(face);
    var bounds:CadKit.Bounds;
    {
      defer aligned.close();
      bounds = aligned.bounds();
    }
    final minimum = bounds.get_min().get_z(), maximum = bounds.get_max().get_z();
    if (!Math.isFinite(minimum) || maximum <= minimum) throw "Thread face has no axial extent";
    return {minimum: minimum, maximum: maximum};
  }

  /**
   * The faces a thread bound to `name` covers: the face of that name, or, when a cut split it (a tapped bore breaking into a
   * cross hole or a cavity), the pieces it was split into. Empty when neither survives.
   */
  public static function boundFaces(shape:Shape, name:String):Array<Int> {
    final exact = namedIndices(shape, name);
    if (exact.length > 0) return exact;
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final matches = ElementNames.match(name, names);
    return [for (index in 0...names.length) if (matches[index].grade == ElementNames.RELATIVE) index];
  }

  /** The thread that survives on the faces bound to `name` (`boundFaces`), mm along the axis: what a screw can engage. */
  public static function boundLength(shape:Shape, name:String):Float {
    final faces = boundFaces(shape, name);
    var total = 0.0;
    for (thread in ofShape(shape)) {
      if (faces.contains(thread.faceIndex)) total += thread.length;
    }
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
    final indices = boundFaces(shape, name);
    if (indices.length == 0) throw 'Thread face $name is missing';
    if (indices.length > 1 && namedIndices(shape, name).length > 1) throw 'Thread face $name is ambiguous';
    final pieces:Array<{name:String, origin:Vector, direction:Vector, minimum:Float, maximum:Float}> = [];
    for (index in indices) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final axis = face.faceAxis();
      final span = extent(face);
      pieces.push({
        name: indices.length == 1 ? name : shape.elementName(CadKit.ShapeKind.Face, index),
        origin: Vector.fromNative(axis.get_origin()),
        direction: Vector.fromNative(axis.get_direction()),
        minimum: span.minimum,
        maximum: span.maximum
      });
    }
    // The whole face's span along the first piece's axis; every piece must lie on that axis.
    final axis = pieces[0];
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (piece in pieces) {
      final along = piece.direction.dot(axis.direction);
      final shift = piece.origin.subtract(axis.origin);
      final across = shift.subtract(axis.direction.scale(shift.dot(axis.direction)));
      if (Math.abs(Math.abs(along) - 1) > 1e-9
        || across.length() > 1e-6) {
        throw 'Thread face $name was split into pieces that are not coaxial';
      }
      for (end in [piece.minimum, piece.maximum]) {
        final at = shift.dot(axis.direction) + along * end;
        low = Math.min(low, at);
        high = Math.max(high, at);
      }
    }
    final direction = start == AxisMinimum ? 1 : -1;
    final mouth = axis.origin.add(axis.direction.scale((direction == 1 ? low : high) + direction * offset));
    final attributes = shape.faceAttributes().copy();
    for (piece in pieces) {
      // The interval in the piece's own axial parameter: the same start point and the same sense along the bore.
      final sense = piece.direction.dot(axis.direction) > 0 ? 1 : -1;
      attributes.push(ThreadedFace(piece.name, spec, mouth.subtract(piece.origin).dot(piece.direction),
        direction * sense, length));
    }
    final copy = shape.cloneShape();
    copy.setThreadedFaces(attributes);
    return copy;
  }

  /** Common tap-drill tool, from z=0 into -Z. Its name survives into the cut. */
  public static function tappedBore(spec:ThreadSpec, tapDrill:Float, depth:Float):Part {
    if (!spec.internal) throw "Tapped bore needs an internal thread";
    if (!Math.isFinite(tapDrill) || tapDrill <= 0 || tapDrill
      >= spec.majorDiameter) {
      throw 'Tap drill for ${spec.designation} must be positive and below its major diameter';
    }
    final base = Part.cylinderSpan(tapDrill / 2, -depth, 0);
    defer base.close();
    final named = base.named("bore");
    defer named.close();
    final result = Part(attach(named.shape, "bore:cyl.side", spec, AxisMaximum, depth));
    return result;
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
    final result:Array<ResolvedThread> = [];
    for (attribute in shape.threadedFaces()) {
      final index = namedIndex(shape, attribute.faceName);
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      try {
        final span = extent(face);
        final axis = face.faceAxis();
        final end = if (attribute.length == null)(if (attribute.direction
          == 1) span.maximum else span.minimum) else attribute.start + attribute.direction * attribute.length;
        final minimum = Math.max(span.minimum, Math.min(attribute.start, end));
        final maximum = Math.min(span.maximum, Math.max(attribute.start, end));
        if (maximum > minimum + 1e-8) {
          final start = attribute.direction == 1 ? minimum : maximum;
          final direction = Vector.fromNative(axis.get_direction());
          final origin = Vector.fromNative(axis.get_origin()).add(direction.scale(start));
          final frame = Plane(origin, Vector.fromNative(axis.get_reference()), direction.scale(attribute.direction));
          result.push(ResolvedThread(attribute,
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
