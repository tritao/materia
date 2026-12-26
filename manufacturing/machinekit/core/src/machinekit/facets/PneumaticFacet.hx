package machinekit.facets;

import componentkit.Blueprint;
import std.expression.Value;
import std.units.Area;
import std.units.Force;
import std.units.Pressure;
import std.units.Torque;

/** Pneumatic / vacuum role mirroring MachineKit's `pneumatic.*Facet` domain classes. */
enum PneumaticRole {
  Suction(effectiveArea:Null<Area>, ratedMoment:Null<Torque>, vacuumPort:String, contactConnector:String);
  VacuumSource(ratedVacuum:Null<Pressure>, outputPort:String);
  VacuumActuator(inletPort:String);
  VacuumValve(controlPort:String);
  VacuumPressureSensor(vacuumPort:String, signalPort:String);
}

/**
 * Pure-data pneumatic/vacuum facet (`machinekit.pneumatic`).
 *
 * Covers suction cups, vacuum sources, vacuum actuators/ejectors, vacuum valves, and vacuum
 * pressure sensors with `std.units` (`Area`, `Torque`, `Pressure`, `Force`) and zero native deps.
 */
struct PneumaticFacet {
  public static inline final KIND = "machinekit.pneumatic";

  public final role:PneumaticRole;

  public static function suction(effectiveArea:Null<Area>, ratedMoment:Null<Torque>, vacuumPort:String,
      contactConnector:String):PneumaticFacet
    return new PneumaticFacet(Suction(effectiveArea, ratedMoment, vacuumPort, contactConnector));

  public static function vacuumSource(ratedVacuum:Null<Pressure>, outputPort:String):PneumaticFacet
    return new PneumaticFacet(VacuumSource(ratedVacuum, outputPort));

  public static function vacuumActuator(inletPort:String):PneumaticFacet
    return new PneumaticFacet(VacuumActuator(inletPort));

  public static function vacuumValve(controlPort:String):PneumaticFacet
    return new PneumaticFacet(VacuumValve(controlPort));

  public static function vacuumPressureSensor(vacuumPort:String, signalPort:String):PneumaticFacet
    return new PneumaticFacet(VacuumPressureSensor(vacuumPort, signalPort));

  /** Theoretical axial holding force `vacuum * effectiveArea` for a `Suction` facet with known area. */
  public function holdingForceAt(vacuum:Pressure):Null<Force> {
    return switch role {
      case Suction(area, _, _, _) if (area != null):
        final force:Force = vacuum * area;
        force;
      default: null;
    };
  }

  public function validate():Result<Void, String> {
    return switch role {
      case Suction(effectiveArea, ratedMoment, vacuumPort, contactConnector):
        if (vacuumPort.trim() == "") return Err("Suction PneumaticFacet needs a vacuumPort");
        if (contactConnector.trim() == "") return Err("Suction PneumaticFacet needs a contactConnector");
        if (effectiveArea != null && (!effectiveArea.isFinite() || effectiveArea <= Area.zero()))
          return Err("Suction PneumaticFacet effectiveArea must be positive");
        if (ratedMoment != null && (!ratedMoment.isFinite() || ratedMoment <= Torque.zero()))
          return Err("Suction PneumaticFacet ratedMoment must be positive");
        Ok();
      case VacuumSource(ratedVacuum, outputPort):
        if (outputPort.trim() == "") return Err("VacuumSource PneumaticFacet needs an outputPort");
        if (ratedVacuum != null && (!ratedVacuum.isFinite() || ratedVacuum <= Pressure.zero()))
          return Err("VacuumSource PneumaticFacet ratedVacuum must be positive");
        Ok();
      case VacuumActuator(inletPort):
        if (inletPort.trim() == "") return Err("VacuumActuator PneumaticFacet needs an inletPort");
        Ok();
      case VacuumValve(controlPort):
        if (controlPort.trim() == "") return Err("VacuumValve PneumaticFacet needs a controlPort");
        Ok();
      case VacuumPressureSensor(vacuumPort, signalPort):
        if (vacuumPort.trim() == "" || signalPort.trim() == "")
          return Err("VacuumPressureSensor PneumaticFacet needs vacuumPort and signalPort");
        Ok();
    };
  }

  public function toFacet():BlueprintFacet {
    final fields = new Map<String, Value>();
    switch role {
      case Suction(effectiveArea, ratedMoment, vacuumPort, contactConnector):
        fields.set("role", Text("suction"));
        if (effectiveArea != null) fields.set("effectiveArea", FacetCodec.areaValue(effectiveArea));
        if (ratedMoment != null) fields.set("ratedMoment", FacetCodec.torqueValue(ratedMoment));
        fields.set("vacuumPort", Text(vacuumPort));
        fields.set("contactConnector", Text(contactConnector));
      case VacuumSource(ratedVacuum, outputPort):
        fields.set("role", Text("vacuum-source"));
        if (ratedVacuum != null) fields.set("ratedVacuum", FacetCodec.pressureValue(ratedVacuum));
        fields.set("outputPort", Text(outputPort));
      case VacuumActuator(inletPort):
        fields.set("role", Text("vacuum-actuator"));
        fields.set("inletPort", Text(inletPort));
      case VacuumValve(controlPort):
        fields.set("role", Text("vacuum-valve"));
        fields.set("controlPort", Text(controlPort));
      case VacuumPressureSensor(vacuumPort, signalPort):
        fields.set("role", Text("vacuum-pressure-sensor"));
        fields.set("vacuumPort", Text(vacuumPort));
        fields.set("signalPort", Text(signalPort));
    }
    return new BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<PneumaticFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final roleKind = try FacetCodec.requireText(f, "role");
    final decoded = switch roleKind {
      case "suction":
        suction(try FacetCodec.optionalArea(f, "effectiveArea"), try FacetCodec.optionalTorque(f, "ratedMoment"),
          try FacetCodec.requireText(f, "vacuumPort"), try FacetCodec.requireText(f, "contactConnector"));
      case "vacuum-source":
        vacuumSource(try FacetCodec.optionalPressure(f, "ratedVacuum"), try FacetCodec.requireText(f, "outputPort"));
      case "vacuum-actuator":
        vacuumActuator(try FacetCodec.requireText(f, "inletPort"));
      case "vacuum-valve":
        vacuumValve(try FacetCodec.requireText(f, "controlPort"));
      case "vacuum-pressure-sensor":
        vacuumPressureSensor(try FacetCodec.requireText(f, "vacuumPort"),
          try FacetCodec.requireText(f, "signalPort"));
      default:
        return Err('Unknown PneumaticRole "$roleKind"');
    };
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<PneumaticFacet>, String> {
    final out:Array<PneumaticFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }
}
