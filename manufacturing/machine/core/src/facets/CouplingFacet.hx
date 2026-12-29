package materia.machine.facets;

import materia.component.Blueprint;
import std.expression.Value;
import std.units.AngularVelocity;
import std.units.Length;
import std.units.Torque;

/**
 * Pure-data mechanical coupling half facet (`machinekit.coupling`).
 *
 * Mirrors `materia.machine.component.CouplingFacet`: mates at `connector` with any opposing coupling
 * half carrying the same `key`, with optional bore, torque, and speed ratings in `std.units`.
 */
struct CouplingFacet {
  public static inline final KIND = "machinekit.coupling";

  public final key:String;
  public final connector:String;
  public final boreDiameter:Null<Length> = null;
  public final maxTorque:Null<Torque> = null;
  public final maxSpeed:Null<AngularVelocity> = null;

  /** Whether this coupling half can mate with `other` (matching non-empty key). */
  public function canMateWith(other:CouplingFacet):Bool return key.trim() != "" && key == other.key;

  public function validate():Result<Void, String> {
    if (key.trim() == "") return Err("CouplingFacet needs a non-empty key");
    if (connector.trim() == "") return Err('CouplingFacet "$key" needs a non-empty connector port name');
    if (boreDiameter != null && (!boreDiameter.isFinite() || boreDiameter <= Length.zero()))
      return Err('CouplingFacet "$key" boreDiameter must be positive');
    if (maxTorque != null && (!maxTorque.isFinite() || maxTorque <= Torque.zero()))
      return Err('CouplingFacet "$key" maxTorque must be positive');
    if (maxSpeed != null && (!maxSpeed.isFinite() || maxSpeed <= AngularVelocity.zero()))
      return Err('CouplingFacet "$key" maxSpeed must be positive');
    return Ok();
  }

  public function toFacet():BlueprintFacet {
    final fields:Map<String, Value> = [
      "key" => Text(key),
      "connector" => Text(connector)
    ];
    if (boreDiameter != null) fields.set("boreDiameter", FacetCodec.lengthValue(boreDiameter));
    if (maxTorque != null) fields.set("maxTorque", FacetCodec.torqueValue(maxTorque));
    if (maxSpeed != null) fields.set("maxSpeed", FacetCodec.rpmValue(maxSpeed));
    return BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<CouplingFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final decoded = CouplingFacet(try FacetCodec.requireText(f, "key"),
      try FacetCodec.requireText(f, "connector"), try FacetCodec.optionalLength(f, "boreDiameter"),
      try FacetCodec.optionalTorque(f, "maxTorque"), try FacetCodec.optionalRpm(f, "maxSpeed"));
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<CouplingFacet>, String> {
    final out:Array<CouplingFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }
}
