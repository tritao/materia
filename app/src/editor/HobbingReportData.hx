package app.editor;


import std.Observable;
import std.text.StringBuilder;

import gearkit.GearMeasurement;
import gearkit.GearTrace;
import std.Diffable;
import std.Hashable;

/** Presentation snapshot; numerical inspection and its qualification stay in GearKit. */
class HobbingReportData implements Observable {
  public var telemetry = new HobbingTelemetry();
  public var measurement:Null<GearMeasurement>;

  public function new() {}

  public function quality():String {
    if (measurement == null) return telemetry.complete ? "Inspection incomplete" : "Inspection pending";
    var grade = measurement.overallGrade;
    return (grade == null ? "Grade estimate incomplete or worse than 11" : 'Candidate grade $grade')
      + (measurement.isoClass == null ? " · ISO class not qualified" : ' · ISO class ${measurement.isoClass}');
  }

  public function warnings():Map<String, Array<String>> {
    var groups:Map<String, Array<String>> = ["Sampling" => [], "Coverage" => [], "Assessment" => []];
    if (measurement == null) return groups;
    for (warning in measurement.warnings.concat(measurement.extrapolation)) {
      var text = warning.toLowerCase();
      var group = text.indexOf("sampl") >= 0 || text.indexOf("spacing") >= 0
        || text.indexOf("cutoff") >= 0 ? "Sampling" : text.indexOf("unchecked") >= 0 || text.indexOf("coverage") >= 0
        || text.indexOf("covered") >= 0 || text.indexOf("profile control") >= 0 ? "Coverage" : "Assessment";
      // Missing face endpoints are a coverage issue as well as missing samples.
      if (text.indexOf("endpoints") >= 0) group = "Coverage";
      var bucket = groups.get(group);
      if (bucket != null) bucket.push(warning);
    }
    return groups;
  }

  public static function number(value:Float):String return Std.string(Math.round(value * 1000) / 1000);

  /** Lossless sample coverage: every tooth, both trace families, raw and filtered deviations. */
  public function csv():String {
    var out = new StringBuilder();
    out.append("trace,tooth,flank,position_mm,raw_um,filtered_um\n");
    var measured = measurement;
    if (measured != null) {
      appendCsv(out, "profile", measured.profiles);
      appendCsv(out, "lead", measured.helices);
    }
    return out.toString();
  }

  static function appendCsv(out:StringBuilder, kind:String, traces:Array<GearTrace>):Void {
    for (trace in traces) for (i in 0...trace
      .x.length) out.append('$kind,${trace.tooth},${trace.flank},${trace.x[i]},${trace.raw[i]},${trace.filtered[i]}\n');
  }
}

/** Reusable live readings, separate from the immutable inspection result. */
struct HobbingTelemetry implements Hashable implements Diffable {
  public var status:String = "Cutting";
  public var complete:Bool = false;
  public var failure:Null<String>;
  public var inspectionFailure:Null<String>;
  public var seconds:Float = 0.0;
  public var syncArcsec:Float = 0.0;
  public var contacts:Int = 0;
  public var windows:Int = 0;
  public var poses:Int = 0;
  public var buffered:Int = 0;
  public var stockKiB:Int = 0;
  public var cutting:Float = 0.0;
  public var radial:Float = 0.0;
  public var power:Float = 0.0;
  public var hobTorque:Float = 0.0;
  public var tableTorque:Float = 0.0;
  public var materialBasis:String = "";
  public function new() {
    status = "Cutting";
    complete = false;
    failure = null;
    inspectionFailure = null;
    seconds = 0.0;
    syncArcsec = 0.0;
    contacts = 0;
    windows = 0;
    poses = 0;
    buffered = 0;
    stockKiB = 0;
    cutting = 0.0;
    radial = 0.0;
    power = 0.0;
    hobTorque = 0.0;
    tableTorque = 0.0;
    materialBasis = "";
  }
}
