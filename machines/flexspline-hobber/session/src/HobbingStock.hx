package hobber.session;

import NativeKitScene;
import materia.gear.ConjugateRack;
import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.GearSpec;
import materia.gear.GearTrace;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.project.SceneArtifact.SceneArtifactHobbing;
import materia.spatial.LengthUnit;
import materia.stock.hobbing.HobbingAxes;
import materia.stock.hobbing.HobbingStream;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.forces.HobbingForces;
import materia.stock.ring.RingPreviewWorker;
import materia.stock.ring.RingStock;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** Actual measured six-axis stock removal, with a worker-owned display snapshot. */
class HobbingStock implements std.Disposable {
  public final spec:GearSpec;
  public final hob:HobDesign;
  public final stock:RingStock;
  public final sweep:HobbingSweep;
  public final stream:HobbingStream;
  public final forces:HobbingForces;
  public final preview:RingPreviewWorker;
  public private(set) var measurement:Null<GearMeasurement> = null;
  public private(set) var measurementFailure:Null<String> = null;
  public private(set) var maxBytes:Float = 0;
  public private(set) var collisions:Int = 0;
  public private(set) var report:String = "Cutting";
  final centerMetres:Array<Float>;
  final initialBand:GeometryData;
  final cupBody:Null<GeometryData>;
  var displayedBand:GeometryData;
  final blankGeometry:GeometryData;
  var cutGeometry:Null<GeometryData>;
  var presented = false;
  public private(set) var displayMeshUpdates = 0;
  var lastBlank = false;
  var previewPasses = -1;
  var lastPreviewTime = Math.NEGATIVE_INFINITY;
  var finalPreview = false;
  var disposed = false;
  var lastMaster:Null<Float> = null;
  var streamStarted = false;
  var streamStopped = false;
  /** RingStock coordinates are mm; the centred scene-geometry offset is explicitly metres. */
  public function new(final config:SceneArtifactHobbing, centerMetres:Array<Float>) {
    this.centerMetres = centerMetres.copy();
    spec = GearSpec(config.module, config.teeth, config.width, Involute(config.pressureAngle));
    hob = HobDesign(ConjugateRack.of(spec.profile()), config.starts, config.outside, config.gashes);
    stock = RingStock.fromGearBlank(spec, config.wall, config.radialStep, config.axialStep);
    stock.setThreads(1);
    final span = Math.ceil(config.length / (2 * hob.axialPitch)) + 2;
    sweep = HobbingSweep(hob, -span, span, config.tolerance);
    final distance = spec.pitchRadius() + hob.pitchDiameter / 2;
    final half = Math.acos(Math.max(-1,
      Math.min(1, (distance - stock.grid.radiusMax) / (config.outside / 2)))) + Math.abs(hob.rake) + 0.01;
    stream = HobbingStream(stock, sweep, Math.min(Math.PI / 2 - 1e-6, half));
    // HB10 assumed effective edge width; changing it requires force calibration.
    forces = HobbingForces(stock, spec.pitchRadius(), spec.form.pressureAngle(), 1);
    stream.onPass = (pass, start, end) -> {
      forces.afterPass(pass, start, end, config.outside / 2);
    };
    preview = RingPreviewWorker(stock);
    maxBytes = stock.bytes() + forces.retainedBytes();
    initialBand = buildRingGeometry(stock.contour(), stock, centerMetres);
    displayedBand = initialBand;
    final height = config.cupLength;
    final thickness = config.cupEndThickness;
    if (height == null) {
      cupBody = null;
    }
    else {
      if (height == null) throw "Invalid cup body dimensions";
      final cupHeight:Float = height;
      final end:Float = thickness ?? 2;
      if (!Math.isFinite(cupHeight) || end <= 0 || cupHeight <= config.width + end) throw "Invalid cup body dimensions";
      cupBody = HobbingCupDisplay.body(stock.grid.radiusMin,
        spec.rootRadius(),
        config.width,
        cupHeight,
        end,
        centerMetres);
    }
    blankGeometry = cupBody == null ? initialBand : HobbingCupDisplay.combine(initialBand,
      cupBody,
      centerMetres,
      spec.rootRadius(),
      config.width);
    cutGeometry = blankGeometry;
  }
  public function follow(time:Float, axes:HobbingAxes, spindleReady:Bool):Void {
    // A compliant transmission can settle in either direction before spin-up. Start phase windows at measured
    // spindle readiness, then retain every sample through the cut, even if speed later drops out of the ready band.
    streamStarted = streamStarted || spindleReady;
    if (streamStarted && !streamStopped) {
      final previous = lastMaster;
      if (previous != null && axes.b < previous - 1e-8 && axes.x > stock.grid.radiusMax + config.outside / 2) {
        stream.finish();
        streamStopped = true;
      } else {
        stream.push(time, axes);
      }
      lastMaster = axes.b;
    }
    maxBytes = Math.max(maxBytes, stock.bytes() + forces.retainedBytes());
    // Independent circular fixture separating planes, evaluated at measured coordinates.
    if (axes.x - config.outside / 2 < spec.rootRadius() - config.wall - 0.025) collisions++;
    final lowest = axes.z - Math.abs(axes.y * Math.sin(axes.a))
      - config.length / 2 * Math.abs(Math.sin(axes.a)) - config.outside / 2 * Math.abs(Math.cos(axes.a));
    if (lowest < -55) collisions++;
  }
  public function finish(seconds:Float, sync:Float):Void {
    stream.finish();
    finalPreview = true;
    maxBytes = Math.max(maxBytes, stock.bytes() + forces.retainedBytes());
    try {
      // The coarse preview grid cannot resolve the generating root transition.
      // This is an explicitly limited diagnostic profile, never a full active-profile acceptance.
      final diagnostic = config.tolerance >= 0.001;
      final inspection:Null<GearInspection> = diagnostic ? GearInspection(spec, spec.pitchRadius()) : null;
      measurement = GearMeasurement.fromRings(stock, spec, inspection);
      if (diagnostic) {
        measurement.warnings
          .push("Coarse app diagnostic: profile inspected from pitch to tip only; full active profile unchecked");
      }
    } catch (e:Exception) {
      measurementFailure = '$e';
    }
    final m = measurement;
    report =
      'Cycle ${seconds.roundTo(3)} s · sync ${(sync*648000/Math.PI).roundTo(3)} arcsec · fixture contacts $collisions\n'
      + '${stream.passes} gash windows · ${stream.poses} poses · peak ${stream.peakFrames} buffered samples · ${Math.round(maxBytes/1024)} KiB stock';
    report +=
      '\nAssumed Kienzle window loads: ${Math.round(forces.maxTangential)} N cutting, ${Math.round(forces.maxRadial)} N radial; '
      + '${Math.round(forces.maxPower)} W; B ${forces.maxHobTorque.roundTo(3)} Nm; '
      + 'C bound ${forces.maxTableTorqueBound.roundTo(3)} Nm\n'
      + forces.material.basis + '; effective edge width 1 mm assumed; overlap summed, instantaneous peaks unresolved';
    if (m == null) {
      report += '\nInspection incomplete: ' + measurementFailure;
    }
    else {
      report +=
        '\nCandidate grade ${m.overallGrade==null?"worse than 11 / incomplete":("" + m.overallGrade)}; ISO class ${m.isoClass==null?"not qualified":("" + m.isoClass)}\n'
        + m.warnings.concat(m.extrapolation).join("\n");
      for (trace in m.profiles.slice(0,
        2)) {
        report += '\nProfile tooth ${trace.tooth} flank ${trace.flank} [um]: ' + traceText(trace);
      }
      for (trace in m.helices.slice(0,
        2)) {
        report += '\nLead tooth ${trace.tooth} flank ${trace.flank} [um]: ' + traceText(trace);
      }
    }
  }
  static function traceText(trace:GearTrace):String {
    final values:Array<String> = [];
    final stride = Math.max(1, Math.floor(trace.filtered.length / 16)).toInt();
    var i = 0;
    while (i < trace.filtered.length) {
      values.push('${trace.filtered[i].roundTo(3)}');
      i += stride;
    }
    return values.join(" ");
  }
  /** Only material/inspection changes produce a mesh. Handling belongs to the scene transform. */
  public function geometry(blank:Bool = false):Null<GeometryData> {
    if (stream.passes > 0 && stream.passes != previewPasses
      && (finalPreview || stream.lastTime - lastPreviewTime >= 0.1) && preview.refresh()) {
      previewPasses = stream.passes;
      lastPreviewTime = stream.lastTime;
      finalPreview = false;
    }
    final mesh = preview.take();
    if (mesh != null) {
      displayedBand = ringGeometry(mesh);
      cutGeometry = null;
    }
    if (presented && lastBlank == blank && (blank || mesh == null)) return null;
    presented = true;
    lastBlank = blank;
    if (!blank && cutGeometry == null) {
      cutGeometry = cupBody == null
        ? displayedBand : HobbingCupDisplay.combine(displayedBand,
        cupBody,
        centerMetres,
        spec.rootRadius(),
        config.width);
    }
    displayMeshUpdates++;
    return blank ? blankGeometry : cutGeometry;
  }
  function ringGeometry(mesh:materia.stock.StockMesh):GeometryData
    return buildRingGeometry(mesh, stock, centerMetres);
  static function buildRingGeometry(mesh:materia.stock.StockMesh,
      stock:RingStock,
      centerMetres:Array<Float>):GeometryData {
    final positions = Bytes.alloc(mesh.vertexCount * 12);
    for (i in 0...mesh.vertexCount) {
      for (axis in 0...3) {
        positions.setFloat(i * 12 + axis * 4,
          LengthUnit.mmToMetres(mesh.positions.getFloat(i * 12 + axis * 4)) - centerMetres[axis]);
      }
    }
    final g = GeometryData();
    g.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, mesh.vertexCount, 12);
    g.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, mesh.normals, mesh.vertexCount, 12);
    g.addStream(NksceneVertexSemantic.Color0, NksceneVertexFormat.Unorm8x4, mesh.colors, mesh.vertexCount, 4);
    g.setIndexBuffer(mesh.indices, mesh.triangleCount * 3);
    g.setBounds(
      -LengthUnit.mmToMetres(stock.grid.radiusMax) - centerMetres[0],
      -LengthUnit.mmToMetres(stock.grid.radiusMax) - centerMetres[1],
      LengthUnit.mmToMetres(stock.grid.zMin) - centerMetres[2],
      LengthUnit.mmToMetres(stock.grid.radiusMax) - centerMetres[0],
      LengthUnit.mmToMetres(stock.grid.radiusMax) - centerMetres[1],
      LengthUnit.mmToMetres(stock.grid.zMax) - centerMetres[2]);
    return g;
  }
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    preview.dispose();
    forces.dispose();
    sweep.dispose();
    stock.dispose();
  }
}
