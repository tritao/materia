package materia.toolpath.printing;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrintingHeader;
import std.bytes.Bytes;
import std.wire.MessagePack;

/**
 * A print job as a scene artifact extension. `validate` checks it against the artifact that carries it; the artifact
 * codec itself does not. The payload is the header's length (little-endian), the `@:wire` header, then the program as
 * raw UTF-8: a program is far larger than MessagePack's writer takes.
 */
class PrintingArtifact {
  public static inline final ID:String = "materia.process.printing";
  static inline final MAX_HEADER_BYTES:Int = 1000000;
  static inline final MAX_SOURCE_BYTES:Int = 40000000;

  public static function printingExtension(job:SceneArtifactPrinting):SceneArtifactExtension {
    final record:SceneArtifactPrintingHeader = {
      axes: job.axes,
      extruder: job.extruder,
      filamentDiameter: job.filamentDiameter,
      gearRadius: job.gearRadius,
      maxFlow: job.maxFlow,
      pressureAdvance: job.pressureAdvance,
      pressureAdvanceWindow: job.pressureAdvanceWindow,
      meltLag: job.meltLag,
      rampLength: job.rampLength,
      heaters: job.heaters,
      controller: job.controller,
      minExtrusionTemperature: job.minExtrusionTemperature,
      deposit: job.deposit,
      shaping: job.shaping
    };
    final header = MessagePack.encode(record);
    if (header.length > MAX_HEADER_BYTES) throw "Scene artifact print job header is too large";
    final source = Bytes.ofString(job.source);
    if (source.length > MAX_SOURCE_BYTES) throw "Scene artifact print job is too large";
    final payload = Bytes.alloc(4 + header.length + source.length);
    payload.setInt32(0, header.length);
    payload.blit(4, header, 0, header.length);
    payload.blit(4 + header.length, source, 0, source.length);
    return {id: ID, payload: payload};
  }

  public static function printing(extensions:Null<Array<SceneArtifactExtension>>):Null<SceneArtifactPrinting> {
    final payload = SceneArtifactExtensions.find(extensions, ID);
    if (payload == null) return null;
    if (payload.length < 4) throw "Scene print job payload is corrupt";
    final headerLength = payload.getInt32(0);
    if (headerLength <= 0 || headerLength > MAX_HEADER_BYTES || headerLength > payload.length - 4
      || payload.length - 4 - headerLength > MAX_SOURCE_BYTES) {
      throw "Scene print job payload is corrupt";
    }
    final header:SceneArtifactPrintingHeader =
      switch MessagePack.decode<SceneArtifactPrintingHeader>(payload.sub(4, headerLength)) {
        case Ok(value): value;
        case Err(_): throw "Scene print job header is corrupt";
      };
    return {
      source: payload.getString(4 + headerLength, payload.length - 4 - headerLength),
      axes: header.axes,
      extruder: header.extruder,
      filamentDiameter: header.filamentDiameter,
      gearRadius: header.gearRadius,
      maxFlow: header.maxFlow,
      pressureAdvance: header.pressureAdvance,
      pressureAdvanceWindow: header.pressureAdvanceWindow,
      meltLag: header.meltLag,
      rampLength: header.rampLength,
      heaters: header.heaters,
      controller: header.controller,
      minExtrusionTemperature: header.minExtrusionTemperature,
      deposit: header.deposit,
      shaping: header.shaping
    };
  }

  /** Gives `data` the job, and answers `data`. */
  public static function attach(data:SceneArtifactData, job:SceneArtifactPrinting):SceneArtifactData {
    data.extensions = SceneArtifactExtensions.put(data.extensions, printingExtension(job));
    return data;
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check the print job of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final job = printing(data.extensions);
    if (job == null) return;
    if (SceneArtifactExtensions.find(data.extensions, MachiningArtifact.ID) != null || data.missions != null)
      throw "Scene artifact cannot combine a print job with machining or a mission";
    final motion = data.machineMotion;
    if (motion != null && (motion.hobbing != null || motion.enclosureGuard != null))
      throw "Scene artifact print job needs exclusive execution ownership";
    validateJob(job, data);
    final controllers = data.controllers;
    if (controllers == null) return;
    for (axis in job.axes) {
      for (controller in controllers) {
        if (controller.joints.contains(axis) != controller.joints.contains(job.extruder))
          throw 'Scene artifact print axis "$axis" and the extruder belong to different controllers';
      }
    }
  }

  static function validateJob(job:SceneArtifactPrinting, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact print job $detail';
    final assemblyDefinition = data.assemblyDefinition;
    if (assemblyDefinition == null) {
      fail("needs the printer's assembly definition");
      return;
    }
    final definition = AssemblyDefinitionFlattener.flattenView(assemblyDefinition);
    final joints = Map<String, String>();
    for (joint in definition.joints) joints.set(joint.id, '${joint.type}');
    final occurrences = [for (item in definition.occurrences) item.id];
    if (job.source == null || job.source == "") fail("has no program");
    if (job.axes == null || job.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      final axis = job.axes[index];
      if (!joints.exists(axis) || joints.get(axis) != "prismatic"
        || job.axes.indexOf(axis) != index) {
        fail('axis "$axis" is not a distinct prismatic joint');
      }
    }
    if (!joints.exists(job.extruder)
      || job.axes.contains(job.extruder)) {
      fail('extruder "${job.extruder}" is not a joint of its own');
    }
    for (value in [job.filamentDiameter,
      job.gearRadius, job.maxFlow, job.rampLength, job.pressureAdvanceWindow]) {
      if (!Math.isFinite(value)
        || value <= 0.0) {
        fail("has a filament, gear, flow, ramp or window size that is not positive");
      }
    }
    if (!Math.isFinite(job.pressureAdvance)
      || job.pressureAdvance < 0.0 || job.pressureAdvance > 1.0) {
      fail("has a pressure advance outside 0 to 1 s");
    }
    if (!Math.isFinite(job.meltLag) || job.meltLag < 0.0
      || job.meltLag > 1.0) {
      fail("has a melt lag outside 0 to 1 s");
    }
    if (!Math.isFinite(job.minExtrusionTemperature)
      || job.minExtrusionTemperature < 0.0) {
      fail("has a minimum extrusion temperature below 0");
    }
    if (job.controller == null || job.controller.stepTickHz <= 0) fail("needs a controller step rate");
    if (job.deposit != null && !occurrences.contains(job.deposit))
      fail('shows what is printed on "${job.deposit}", which is no occurrence');
    final shaped = Map<String, Bool>();
    if (job.shaping != null) {
      for (shaper in job.shaping) {
        if (!job.axes.contains(shaper.axis) || shaped.exists(shaper.axis))
          fail('shapes axis "${shaper.axis}", which is not one of its axes or is shaped twice');
        shaped.set(shaper.axis, true);
        if ((switch shaper.kind {
          case "zv" | "mzv" | "ei": false;
          default: true;
        })) {
          fail('has an input shaper of unknown kind "${shaper.kind}"');
        }
        if (!Math.isFinite(shaper.frequency) || shaper.frequency < 1.0
          || shaper.frequency > 1000.0) {
          fail("has an input shaper frequency outside 1 to 1000 Hz");
        }
        if (!Math.isFinite(shaper.damping)
          || shaper.damping < 0.0 || shaper.damping > 0.9) {
          fail("has an input shaper damping outside 0 to 0.9");
        }
      }
    }
    if (job.heaters == null || job.heaters.length == 0 || job.heaters.length > 2) fail("needs one or two heaters");
    final slots = Map<Int, Bool>();
    final channels = Map<String, Bool>();
    for (heater in job.heaters) {
      if (heater.slot < 0 || heater.slot > 7
        || slots.exists(heater.slot)) {
        fail('heater "${heater.name}" has a bad or repeated sensor slot');
      }
      slots.set(heater.slot, true);
      if (!occurrences.contains(heater.mount)) fail('heater "${heater.name}" is mounted on no occurrence');
      for (channel in [heater.target, heater.fan]) {
        if (channel != null) {
          if (channel == "" || channels.exists(channel)) fail('channel "$channel" is empty or repeated');
          channels.set(channel, true);
        }
      }
      for (value in [
        heater.r0Ohm,
        heater.t0Celsius,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.kp,
        heater.ki,
        heater.kd,
        heater.maxDuty,
        heater.maxTemperature,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainWindowSeconds,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss,
        heater.fanLoss,
        heater.ambient
      ]) {
        if (!Math.isFinite(value)) fail('heater "${heater.name}" has a value that is not a number');
      }
      // The board's own rules (`HeaterConfig::valid`, `Plant::valid`), so a job the device would refuse is refused when it is read.
      for (value in [
        heater.r0Ohm,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.maxDuty,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.maxTemperature,
        heater.gainWindowSeconds,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss
      ]) {
        if (!(value
          > 0.0)) {
          fail('heater "${heater.name}" needs its thermistor, limits, windows and plant to be positive');
        }
      }
      if (heater.kp < 0.0 || heater.ki < 0.0
        || heater.kd < 0.0 || heater.fanLoss < 0.0) {
        fail('heater "${heater.name}" has a negative gain or fan loss');
      }
      if (heater.maxDuty > 1.0) fail('heater "${heater.name}" has a duty limit above 1');
      if (!(heater.t0Celsius > -273.0)) fail('heater "${heater.name}" has a reference temperature below absolute zero');
      if (!(heater.ambient > -50.0
        && heater.ambient < 60.0)) {
        fail('heater "${heater.name}" has a room temperature outside -50 to 60 C');
      }
      if (job.minExtrusionTemperature >= heater.maxTemperature && heater.feedsExtruder)
        fail('heater "${heater.name}" cannot reach the minimum extrusion temperature of its material');
    }
  }
}
