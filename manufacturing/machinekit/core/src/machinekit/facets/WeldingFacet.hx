package machinekit.facets;

import componentkit.Blueprint;
import std.expression.Value;
import std.units.Current;
import std.units.Length;
import std.units.Power;
import std.units.Speed;
import std.units.Voltage;

/** Arc welding process (matches `machinekit.welding.WeldingProcess`). */
enum WeldingProcessKind {
  Mig;
  Mag;
  FluxCored;
}

/** Controller interface to a welding power source (matches `machinekit.welding.WeldingControlInterface`). */
enum WeldingControlKind {
  AnalogIo;
  ModbusTcp;
}

/** Welding subsystem role mirroring MachineKit's `welding.*Facet` domain classes. */
enum WeldingRole {
  ArcTorch(tcpConnector:String, controlPort:String, stickout:Length, maxCurrent:Null<Current>, cooling:Null<String>);
  WeldingSupply(processes:Array<WeldingProcessKind>, maxCurrent:Current, controlInterface:WeldingControlKind,
    efficiency:Float, nominalVoltage:Null<Voltage>);
  WireFeed(wireDiameter:Length, maxSpeed:Speed, depositionEfficiency:Float, mode:Null<String>);
  WorkReturn(leadPort:String, contactConnector:String);
}

/**
 * Pure-data welding subsystem facet (`machinekit.welding`).
 *
 * Covers arc torches, welding power supplies, wire feeders, and work-return clamps using
 * `std.units` (`Length`, `Current`, `Voltage`, `Power`, `Speed`) with zero CadKit deps.
 */
struct WeldingFacet {
  public static inline final KIND = "machinekit.welding";

  public final role:WeldingRole;

  public static function arcTorch(tcpConnector:String, controlPort:String, stickout:Length, ?maxCurrent:Current,
      ?cooling:String):WeldingFacet
    return new WeldingFacet(ArcTorch(tcpConnector, controlPort, stickout, maxCurrent, cooling));

  public static function weldingSupply(processes:Array<WeldingProcessKind>, maxCurrent:Current,
      controlInterface:WeldingControlKind, efficiency:Float, ?nominalVoltage:Voltage):WeldingFacet
    return new WeldingFacet(WeldingSupply(processes, maxCurrent, controlInterface, efficiency, nominalVoltage));

  public static function wireFeed(wireDiameter:Length, maxSpeed:Speed, depositionEfficiency:Float,
      ?mode:String):WeldingFacet
    return new WeldingFacet(WireFeed(wireDiameter, maxSpeed, depositionEfficiency, mode));

  public static function workReturn(leadPort:String, contactConnector:String):WeldingFacet
    return new WeldingFacet(WorkReturn(leadPort, contactConnector));

  /** Maximum arc output power (`nominalVoltage * maxCurrent`) for a `WeldingSupply` with nominal voltage. */
  public function maxArcPower():Null<Power> {
    return switch role {
      case WeldingSupply(_, maxCurrent, _, _, nominalVoltage) if (nominalVoltage != null):
        final power:Power = nominalVoltage * maxCurrent;
        power;
      default: null;
    };
  }

  /** Mains input power at rated arc output (`maxArcPower / efficiency`). */
  public function maxInputPower():Null<Power> {
    return switch role {
      case WeldingSupply(_, maxCurrent, _, efficiency, nominalVoltage) if (nominalVoltage != null && efficiency > 0.0):
        final power:Power = (nominalVoltage * maxCurrent) / efficiency;
        power;
      default: null;
    };
  }

  public function validate():Result<Void, String> {
    return switch role {
      case ArcTorch(tcpConnector, controlPort, stickout, maxCurrent, _):
        if (tcpConnector.trim() == "") return Err("ArcTorch WeldingFacet needs a tcpConnector");
        if (controlPort.trim() == "") return Err("ArcTorch WeldingFacet needs a controlPort");
        if (!stickout.isFinite() || stickout <= Length.zero())
          return Err("ArcTorch WeldingFacet stickout must be positive");
        if (maxCurrent != null && (!maxCurrent.isFinite() || maxCurrent <= Current.zero()))
          return Err("ArcTorch WeldingFacet maxCurrent must be positive");
        Ok();
      case WeldingSupply(processes, maxCurrent, _, efficiency, nominalVoltage):
        if (processes.length == 0) return Err("WeldingSupply WeldingFacet needs at least one process");
        if (!maxCurrent.isFinite() || maxCurrent <= Current.zero())
          return Err("WeldingSupply WeldingFacet maxCurrent must be positive");
        if (!Math.isFinite(efficiency) || efficiency <= 0.0 || efficiency > 1.0)
          return Err("WeldingSupply WeldingFacet efficiency must be in (0, 1]");
        if (nominalVoltage != null && (!nominalVoltage.isFinite() || nominalVoltage <= Voltage.zero()))
          return Err("WeldingSupply WeldingFacet nominalVoltage must be positive");
        Ok();
      case WireFeed(wireDiameter, maxSpeed, depositionEfficiency, _):
        if (!wireDiameter.isFinite() || wireDiameter <= Length.zero())
          return Err("WireFeed WeldingFacet wireDiameter must be positive");
        if (!maxSpeed.isFinite() || maxSpeed <= Speed.zero())
          return Err("WireFeed WeldingFacet maxSpeed must be positive");
        if (!Math.isFinite(depositionEfficiency) || depositionEfficiency <= 0.0 || depositionEfficiency > 1.0)
          return Err("WireFeed WeldingFacet depositionEfficiency must be in (0, 1]");
        Ok();
      case WorkReturn(leadPort, contactConnector):
        if (leadPort.trim() == "" || contactConnector.trim() == "")
          return Err("WorkReturn WeldingFacet needs leadPort and contactConnector");
        Ok();
    };
  }

  public function toFacet():BlueprintFacet {
    final fields = new Map<String, Value>();
    switch role {
      case ArcTorch(tcpConnector, controlPort, stickout, maxCurrent, cooling):
        fields.set("role", Text("arc-torch"));
        fields.set("tcpConnector", Text(tcpConnector));
        fields.set("controlPort", Text(controlPort));
        fields.set("stickout", FacetCodec.lengthValue(stickout));
        if (maxCurrent != null) fields.set("maxCurrent", FacetCodec.currentValue(maxCurrent));
        if (cooling != null && cooling.trim() != "") fields.set("cooling", Text(cooling));
      case WeldingSupply(processes, maxCurrent, controlInterface, efficiency, nominalVoltage):
        fields.set("role", Text("welding-supply"));
        fields.set("processes", List([for (p in processes) Text(processToString(p))]));
        fields.set("maxCurrent", FacetCodec.currentValue(maxCurrent));
        fields.set("controlInterface", Text(controlToString(controlInterface)));
        fields.set("efficiency", Number(FacetCodec.round6(efficiency), ""));
        if (nominalVoltage != null) fields.set("nominalVoltage", FacetCodec.voltageValue(nominalVoltage));
      case WireFeed(wireDiameter, maxSpeed, depositionEfficiency, mode):
        fields.set("role", Text("wire-feed"));
        fields.set("wireDiameter", FacetCodec.lengthValue(wireDiameter));
        fields.set("maxSpeed", FacetCodec.speedValue(maxSpeed));
        fields.set("depositionEfficiency", Number(FacetCodec.round6(depositionEfficiency), ""));
        if (mode != null && mode.trim() != "") fields.set("mode", Text(mode));
      case WorkReturn(leadPort, contactConnector):
        fields.set("role", Text("work-return"));
        fields.set("leadPort", Text(leadPort));
        fields.set("contactConnector", Text(contactConnector));
    }
    return new BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<WeldingFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final roleKind = try FacetCodec.requireText(f, "role");
    final decoded = switch roleKind {
      case "arc-torch":
        arcTorch(try FacetCodec.requireText(f, "tcpConnector"), try FacetCodec.requireText(f, "controlPort"),
          try FacetCodec.requireLength(f, "stickout"), try FacetCodec.optionalCurrent(f, "maxCurrent"),
          try FacetCodec.optionalText(f, "cooling"));
      case "welding-supply":
        final rawProcs = try FacetCodec.requireList(f, "processes");
        final procs:Array<WeldingProcessKind> = [];
        for (item in rawProcs) {
          switch item {
            case Text(name): procs.push(try processFromString(name));
            default: return Err("WeldingSupply processes must be strings");
          }
        }
        weldingSupply(procs, try FacetCodec.requireCurrent(f, "maxCurrent"),
          try controlFromString(try FacetCodec.requireText(f, "controlInterface")),
          try FacetCodec.requireNumber(f, "efficiency"), try FacetCodec.optionalVoltage(f, "nominalVoltage"));
      case "wire-feed":
        wireFeed(try FacetCodec.requireLength(f, "wireDiameter"), try FacetCodec.requireSpeed(f, "maxSpeed"),
          try FacetCodec.requireNumber(f, "depositionEfficiency"), try FacetCodec.optionalText(f, "mode"));
      case "work-return":
        workReturn(try FacetCodec.requireText(f, "leadPort"), try FacetCodec.requireText(f, "contactConnector"));
      default:
        return Err('Unknown WeldingRole "$roleKind"');
    };
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<WeldingFacet>, String> {
    final out:Array<WeldingFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }

  static function processToString(p:WeldingProcessKind):String {
    return switch p {
      case Mig: "mig";
      case Mag: "mag";
      case FluxCored: "flux-cored";
    };
  }

  static function processFromString(name:String):Result<WeldingProcessKind, String> {
    return switch name {
      case "mig": Ok(Mig);
      case "mag": Ok(Mag);
      case "flux-cored": Ok(FluxCored);
      default: Err('Unknown WeldingProcessKind "$name"');
    };
  }

  static function controlToString(c:WeldingControlKind):String {
    return switch c {
      case AnalogIo: "analog-io";
      case ModbusTcp: "modbus-tcp";
    };
  }

  static function controlFromString(name:String):Result<WeldingControlKind, String> {
    return switch name {
      case "analog-io": Ok(AnalogIo);
      case "modbus-tcp": Ok(ModbusTcp);
      default: Err('Unknown WeldingControlKind "$name"');
    };
  }
}
