package materia.cam.foam;

import materia.cam.foam.RuledProfiles.ProfileSync;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireSet;
import materia.toolpath.tool.ToolLibrary;

typedef FoamCopiesOptions = {
  ?sync:Array<ProfileSync>,
  ?featureRef:String
}

/** Stacked copies from a shared wire program, optionally over several
    indexed passes. Per-wire protected target boxes prevent one wire or lead
    from cutting another copy. Mandatory stops permit removal between passes.
    Bounds are conservative: interlocking target boxes are refused. */
class FoamCopies {
  public final program:ToolpathProgram;
  public final placements:Array<Vec3>;

  public function new(setup:Setup, initial:StationPoints, settings:FoamCutSettings, a:FoamProfile, b:FoamProfile,
      passes:Array<Vec3>, ?options:FoamCopiesOptions) {
    final sync = options?.sync;
    final featureRef = options?.featureRef ?? "copies";
    final frame = setup.wireFrame;
    if (frame == null || passes.length == 0) throw "Profile copies need a wire frame and indexed passes";
    final wires = setup.wireSet ?? WireSet.single();
    final offsets = wires.offsets;
    placements = [];
    final boxes:Array<Fixture> = [];
    for (pass in passes) {
      if (!Math.isFinite(pass.x) || !Math.isFinite(pass.y) || pass.z != 0) {
        throw "Copy pass offsets must be finite transverse wire-frame vectors";
      }
      for (offset in offsets) {
        final at = Vec3(pass.x + offset.x, pass.y + offset.y, 0);
        placements.push(at);
        boxes.push(bounds(a, b, at, setup, settings, boxes.length));
      }
    }
    for (i in 0...boxes.length) {
      for (j in i + 1...boxes.length) {
        if (overlap(boxes[i], boxes[j])) {
          throw 'Overlapping target copies $i and $j need different wire slots or indexed passes';
        }
      }
    }
    final ops:Array<ToolpathOp> = [];
    var cursor = initial;
    for (index in 0...passes.length) {
      final guards:Array<Array<Fixture>> = [for (wire in 0...offsets.length) [
        for (i in 0...boxes.length) if (i != index * offsets.length + wire) boxes[i]
      ]];
      final producer = FoamJob(setup, cursor, settings, "wire", guards);
      final pass = passes[index];
      final root = translated(a, pass);
      final tip = translated(b, pass);
      final path = producer.ruled(root, tip, sync, featureRef).finish();
      final source = Provenance.cam(index, featureRef);
      for (op in path.ops) {
        switch op {
          case Move(k, g, f, t, _): ops.push(Move(k, g, f, t, source));
          case Heat(h, p, w, _): ops.push(Heat(h, p, w, source));
          case Dwell(t, _): ops.push(Dwell(t, source));
          case End(_):
          case _: throw "Unexpected phase in a generated foam copy pass";
        }
      }
      cursor = producer.position();
      if (index + 1 < passes.length) ops.push(ProgramStop(Provenance.cam(index, "remove finished copies")));
    }
    ops.push(End(Provenance.cam(passes.length)));
    program = ToolpathProgram(ops, ToolLibrary(), [setup]);
  }

  static function translated(profile:FoamProfile, offset:Vec3):FoamProfile
    return FoamProfile([for (curve in profile.segments) GeometryOffset.translate(curve,
      [offset.x, offset.y, 0.0])]);

  static function bounds(a:FoamProfile, b:FoamProfile, offset:Vec3, setup:Setup, settings:FoamCutSettings,
      index:Int):Fixture {
    final frame = setup.wireFrame;
    if (frame == null) throw "Copy bounds need a wire frame";
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (profile in [a, b]) {
      for (point in translated(profile, offset).sample(settings.tolerance / 8, settings.maxSegments).contour.vertices) {
        final world = frame.point(point);
        final values = [world.x, world.y, world.z];
        for (i in 0...3) {
          lo[i] = Math.min(lo[i], values[i]);
          hi[i] = Math.max(hi[i], values[i]);
        }
      }
    }
    // Arc sampling is bounded; padding encloses the exact nominal contour.
    final d = settings.tolerance / 8;
    return Fixture('copy-$index', lo[0] - d, hi[0] + d, lo[1] - d, hi[1] + d, lo[2] - d, hi[2] + d);
  }

  static function overlap(a:Fixture, b:Fixture):Bool return a.minX < b.maxX && b.minX < a.maxX
    && a.minY < b.maxY && b.minY < a.maxY && a.minZ < b.maxZ && b.minZ < a.maxZ;
}
