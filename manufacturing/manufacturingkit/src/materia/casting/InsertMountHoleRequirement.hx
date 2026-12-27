package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.HoleClearanceBudget.HoleClearanceBudgets;
import materia.casting.InsertManufacturing.InsertHoleRoute;
import materia.project.Patterns;

/** A source mounting-hole interface: permissions and accuracy allocations are
 * independent of the precision face's finishing route. The hole owns its entry
 * frame (+Z into steel); the placed bought part's connector supplies its
 * nominal +Y axis lineage, following the assembly connector convention.
 */
typedef InsertMountHoleRequirement = {
  var holeId:String;
  var componentPath:String;
  var componentFingerprint:String;
  var connectorId:String;
  var connectorFrame:AssemblyFrame;
  var clearanceReference:CastingInput.CastingTextInput;
  var permittedRoutes:Array<InsertHoleRoute>;
  var budget:HoleClearanceBudget;
}

class InsertMountHoleRequirements {
  public static function records(rows:Array<InsertMountHoleRequirement>):Array<std.json.JsonValue> {
    return [for (row in rows) materia.project.CanonicalJson.toJsonValue({
      holeId: row.holeId,
      componentPath: row.componentPath,
      componentFingerprint: row.componentFingerprint,
      connectorId: row.connectorId,
      connectorFrame: materia.assembly.AssemblyFrames.record(row.connectorFrame),
      clearanceReference: CastingInput.CastingInputs.textRecord(row.clearanceReference),
      permittedRoutes: row.permittedRoutes.copy(),
      budget: HoleClearanceBudgets.record(row.budget)
    })];
  }

  public static function copy(rows:Array<InsertMountHoleRequirement>):Array<InsertMountHoleRequirement>
    return snapshot(std.json.JsonValue.List(records(rows)));

  public static function snapshot(raw:std.json.JsonValue):Array<InsertMountHoleRequirement> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid mounting-hole requirements";
    if (rows.length > 256) throw "Too many mounting-hole requirements";
    final result:Array<InsertMountHoleRequirement> = [];
    final seen:Map<String, Bool> = [];
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "mounting-hole requirement");
      CastingRecordCodec.jsonFields(row,
        [
          "holeId",
          "componentPath",
          "componentFingerprint",
          "connectorId",
          "connectorFrame",
          "clearanceReference",
          "permittedRoutes",
          "budget"
        ]);
      final id = CastingRecordCodec.jsonString(row, "holeId");
      CastingFeatureCodec.identifier(id);
      if (seen.exists(id)) throw "Duplicate mounting-hole requirement: " + id;
      seen.set(id, true);
      final component = CastingRecordCodec.jsonString(row, "componentPath");
      CastingRecordCodec.referencePath(component);
      if (component.byteLength() > 512) throw "Mounting component path is too long: " + id;
      final fingerprint = CastingRecordCodec.jsonString(row, "componentFingerprint");
      if (!Patterns.compile("^[a-f0-9]{64}$").isMatch(fingerprint))
        throw "Invalid mounting component fingerprint: " + id;
      final connector = CastingRecordCodec.jsonString(row, "connectorId");
      CastingFeatureCodec.identifier(connector);
      final clearanceRaw = CastingRecordCodec.jsonField(row, "clearanceReference");
      final reference = CastingInput.CastingInputs.text(clearanceRaw ?? std.json.JsonValue.Null);
      if (reference is Known(value)) {
        if (value.byteLength() > 2048) throw "Invalid mounting clearance reference: " + id;
      }
      final routes:Array<InsertHoleRoute> = [];
      for (value in CastingRecordCodec.jsonArray(row, "permittedRoutes")) {
        final text = value.asText();
        if (text == null) throw "Invalid permitted mounting-hole route: " + id;
        final route:InsertHoleRoute = switch text {
          case "before-casting": BeforeCasting;
          case "transfer-after-casting": TransferAfterCasting;
          default: throw "Unknown permitted mounting-hole route: " + id;
        };
        if (routes.contains(route)) throw "Duplicate permitted mounting-hole route: " + id;
        routes.push(route);
      }
      std.Comparison.sort(routes);
      final budgetRaw = CastingRecordCodec.jsonField(row, "budget");
      result.push({
        holeId: id,
        componentPath: component,
        componentFingerprint: fingerprint,
        connectorId: connector,
        connectorFrame: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(row, "connectorFrame")),
        clearanceReference: reference,
        permittedRoutes: routes,
        budget: HoleClearanceBudgets.snapshot(budgetRaw ?? std.json.JsonValue.Null)
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
    return result;
  }

  /** Validate lineage, without changing the one stored hole frame. These are
   * numerical checks of nominal source geometry, not physical accuracy evidence.
   */
  public static function references(requirements:Array<InsertMountHoleRequirement>, holes:Array<InsertHole>):Void {
    for (requirement in requirements) {
      final matches = holes.filter(hole -> hole.id == requirement.holeId);
      if (matches.length != 1) throw "Mounting requirement names an unknown source hole: " + requirement.holeId;
      final hole = matches[0];
      final thread = hole.thread;
      final lever = Math.sqrt(hole.frame.x * hole.frame.x + hole.frame.y * hole.frame.y);
      if (Math.abs(lever - requirement.budget.distanceFromDatumMm)
        > 1e-8) {
        throw "Mounting budget datum distance differs from source hole: " + requirement.holeId;
      }
      if (thread == null || requirement.budget.boltDiameterMm
        != thread.majorDiameter) {
        throw "Mounting bolt differs from the source thread: " + requirement.holeId;
      }
      final axis = F.transformVector(requirement.connectorFrame, 0, 1, 0);
      final drill = F.transformVector(hole.frame, 0, 0, 1);
      final ax = axis.y * drill.z - axis.z * drill.y;
      final ay = axis.z * drill.x - axis.x * drill.z;
      final az = axis.x * drill.y - axis.y * drill.x;
      if (ax * ax + ay * ay + az * az
        > 1e-18) {
        throw "Mounting connector axis differs from source hole: " + requirement.holeId;
      }
      final dx = hole.frame.x - requirement.connectorFrame.x;
      final dy = hole.frame.y - requirement.connectorFrame.y;
      final dz = hole.frame.z - requirement.connectorFrame.z;
      final x = dy * axis.z - dz * axis.y;
      final y = dz * axis.x - dx * axis.z;
      final z = dx * axis.y - dy * axis.x;
      if (x * x + y * y + z * z
        > 1e-12) {
        throw "Mounting connector is not coaxial with source hole: " + requirement.holeId;
      }
    }
  }
}
