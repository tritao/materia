import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.stock.hobbing.GashPass;
import materia.stock.hobbing.HobbingKeyframe;
import materia.stock.hobbing.HobbingMotion;
import materia.stock.hobbing.HobbingStream;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.forces.HobbingForces;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingPreviewWorker;
import materia.stock.ring.RingStock;
class HobbingStreamTests {
  public static function main():Void {
    final spec = GearSpec(1, 40, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final ideal = IdealHobbingJob(spec, hob, 3000, 1.05, 0, 1);
    final grid = RingGrid(spec.rootRadius() - 0.6, spec.tipRadius(), 0, 2, 0.1, 1);
    final actual = RingStock.annulus(grid);
    final oracle = RingStock.annulus(grid);
    final sweep = HobbingSweep(hob,
      -12,
      12,
      0.000025);
    actual.setThreads(1);
    oracle.setThreads(1);
    final half = Math.acos((ideal.centerDistance - grid.radiusMax) / 16) + 0.01;
    final stream = HobbingStream(actual, sweep, half);
    final frames:Array<HobbingKeyframe> = [];
    final forces = HobbingForces(actual, spec.pitchRadius(), spec.form.pressureAngle(), 1);
    stream.onPass = (pass, start, end) -> {
      forces.afterPass(pass, start, end, 16);
    };
    defer {
      forces.dispose();
      sweep.dispose();
      actual.dispose();
      oracle.dispose();
    }
    final count = Math.ceil(ideal.duration * 4000);
    for (i in 0...count + 1) {
      final time = ideal.duration * i / count;
      final axes = ideal.axesAt(time);
      frames.push(HobbingKeyframe(time, axes));
      stream.push(time, axes);
    }
    stream.finish();
    if (forces.passes != stream.passes || Math.abs(forces.volume - oracle.compareStock(actual).leftoverVolume())
      > 1e-8) {
      throw "force observer missed or double-counted streamed material removal";
    }
    final motion = HobbingMotion(frames);
    final passes = GashPass.fromMotion(motion, hob.gashes, half);
    for (pass in passes) sweep.cutPass(oracle, motion.at, pass, sweep.tolerance / 16, 0.001, motion.times());
    final c = actual.compareStock(oracle);
    var worst = 0.0;
    for (z in 0...grid.axialCount) {
      for (r in 0...grid.radialCount) {
        final index = z * grid.radialCount + r;
        worst = Math.max(worst, (c.leftover[index] + c.gouge[index]) * grid.radius(r));
      }
    }
    if (worst > 0.0001) throw 'stream differs from HB3 by $worst mm';
    if (stream.peakFrames > 100 || actual.bytes() > 8000000) throw "stream allocation budget";
    final worker = RingPreviewWorker(actual);
    {
      defer worker.dispose();
      if (!worker.refresh()) throw "preview refresh";
      worker.wait();
      final mesh = worker.take();
      if (mesh == null || mesh.triangleCount == 0) throw "missing ring preview";
    }
    println('Hobbing stream: HB3 difference ${worst*1000} um; ${stream.passes} exact windows; peak ${stream.peakFrames} samples; ${actual.bytes()} bytes');
  }
}
