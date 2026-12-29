package materia.process.moonraker;

import materia.assembly.BeltCalibration.ResonanceMeasurement;
import materia.process.moonraker.MoonrakerError;

/** Artifact paths and analysis window for importing a recorded Klipper resonance measurement. */
typedef ResonanceImportSpec = {
  root:String,
  spectrum:String,
  decay:String,
  axis:String,
  start:Float,
  end:Float
}

/** Read recorded artifacts through Moonraker. Acquisition/movement and publishing /tmp files are explicit external steps.
 * Never run SHAPER_CALIBRATE or SAVE_CONFIG as a side effect of importing measurements. */
class ResonanceImport {
  public static function read(client:MoonrakerClient,
      spec:ResonanceImportSpec,
      complete:(ResonanceMeasurement) -> Void,
      ?failed:(MoonrakerError) -> Void):Void {
    client.downloadFile(spec.root, spec.spectrum, psd -> {
      client.downloadFile(spec.root,
        spec.decay,
        raw -> complete(KlipperResonance.measure(spec.axis, psd, raw, spec.start, spec.end,
        spec.root + "/" + spec.spectrum, spec.root + "/" + spec.decay)), failed);
    }, failed);
  }
}
