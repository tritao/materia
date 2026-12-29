package materia.process;

import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.skill.WeldPlan;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Offsets a CAD seam chain toward its faces and intersects neighbouring offset lines at their shared corner. */
class WeldPassPath {
  public static function offset(segments:Array<WeldSegment>,
      normals:Array<Array<Vec3>>, faceA:Float, faceB:Float):Array<WeldSegment> {
    if (segments == null || segments.length == 0 || normals == null
      || normals.length != segments.length) {
      throw "A pass offset needs a seam path and its face normals";
    }
    if (!(Math.isFinite(faceA) && Math.isFinite(faceB) && faceA >= 0 && faceB >= 0)) throw "Invalid pass offset";
    if (faceA == 0 && faceB == 0) return segments;
    final starts:Array<Vec3> = [];
    final stops:Array<Vec3> = [];
    for (index in 0...segments.length) {
      final faces = normals[index];
      if (faces == null || faces.length != 2) throw "A pass offset needs two face normals per seam";
      final shift = faces[0].scale(faceA).add(faces[1].scale(faceB));
      starts.push(segments[index].start.translation().add(shift));
      stops.push(segments[index].stop.translation().add(shift));
    }
    for (index in 1...segments.length) join(segments, starts, stops, index - 1, index);
    if (segments.length > 1
      && segments[0].start.translation().sub(segments[segments.length - 1].stop.translation()).norm()
      <= WeldPlan.JOIN) {
      join(segments,
        starts,
        stops,
        segments.length - 1,
        0);
    }
    final result:Array<WeldSegment> = [];
    for (index in 0...segments.length) {
      final segment = segments[index];
      final direction = segment.stop.translation().sub(segment.start.translation()).normalized();
      if (!(stops[index].sub(starts[index]).dot(direction)
        > WeldPlan.JOIN)) {
        throw 'Pass offset consumes seam "${segment.name}"';
      }
      result.push(WeldSegment(Transform3.from(starts[index], segment.start.rotation()),
        Transform3.from(stops[index], segment.stop.rotation()),
        segment.name,
        segment.open,
        segment.joint));
    }
    return result;
  }

  static function join(segments:Array<WeldSegment>,
      starts:Array<Vec3>, stops:Array<Vec3>, previous:Int, next:Int):Void {
    final a = segments[previous];
    final b = segments[next];
    if (a.stop.translation().sub(b.start.translation()).norm() > WeldPlan.JOIN) throw "CAD seam chain has a gap";
    final first = a.stop.translation().sub(a.start.translation()).normalized();
    final second = b.stop.translation().sub(b.start.translation()).normalized();
    final delta = starts[next].sub(stops[previous]);
    final cosine = first.dot(second);
    final denominator = 1 - cosine * cosine;
    if (denominator < 1e-10) {
      if (delta.norm() > WeldPlan.JOIN) throw 'Parallel offset seams "${a.name}" and "${b.name}" do not join';
      starts[next] = stops[previous];
      return;
    }
    final alongFirst = (delta.dot(first) - cosine * delta.dot(second)) / denominator;
    final alongSecond = (cosine * delta.dot(first) - delta.dot(second)) / denominator;
    final onFirst = stops[previous].add(first.scale(alongFirst));
    final onSecond = starts[next].add(second.scale(alongSecond));
    if (onFirst.sub(onSecond).norm() > WeldPlan.JOIN) throw 'Offset seams "${a.name}" and "${b.name}" are skew';
    final bound = Math.min(a.length(), b.length()) * 0.45;
    if (Math.abs(alongFirst) > bound
      || Math.abs(alongSecond) > bound) {
      throw 'Pass offset consumes the corner between "${a.name}" and "${b.name}"';
    }
    final corner = onFirst.add(onSecond).scale(0.5);
    stops[previous] = corner;
    starts[next] = corner;
  }
}
