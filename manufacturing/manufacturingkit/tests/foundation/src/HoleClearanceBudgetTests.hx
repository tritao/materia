import materia.casting.CastingInput;
import materia.casting.HoleClearanceBudget;
import materia.casting.HoleClearanceBudget.HoleClearanceBudgets;
import materia.casting.InsertManufacturing.InsertHoleRoute;
import materia.casting.InsertMountHoleRequirement.InsertMountHoleRequirements;
import materia.casting.InsertHole;
import materia.casting.InsertHole.HoleExtent;
import materia.casting.InsertHole.InsertThreadHand;
import materia.casting.InsertHole.InsertThreadProfile;
import materia.assembly.AssemblyFrames as F;

class HoleClearanceBudgetTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function budget(?placementOffsetMm:CastingInput, ?placementAngleRad:CastingInput, ?cureBowMm:CastingInput,
      ?machiningErrorMm:CastingInput, ?requiredMarginMm:CastingInput):HoleClearanceBudget return {
        boltDiameterMm: 4,
        clearanceDiameterMm: Known(4.5),
        distanceFromDatumMm: 200,
        placementOffsetMm: placementOffsetMm != null ? placementOffsetMm : Known(0.02),
        placementAngleRad: placementAngleRad != null ? placementAngleRad : Known(0),
        assemblyAdjustmentMm: Known(0.02),
        cureBowMm: cureBowMm != null ? cureBowMm : Known(0.03),
        machiningErrorMm: machiningErrorMm != null ? machiningErrorMm : Known(0.03),
        pitchAccumulationMm: Known(0.01),
        requiredMarginMm: requiredMarginMm != null ? requiredMarginMm : Known(0.02)
      };
  static function withBudget(b:HoleClearanceBudget, ?machiningErrorMm:CastingInput,
      ?requiredMarginMm:CastingInput):HoleClearanceBudget return {
        boltDiameterMm: b.boltDiameterMm,
        clearanceDiameterMm: b.clearanceDiameterMm,
        distanceFromDatumMm: b.distanceFromDatumMm,
        placementOffsetMm: b.placementOffsetMm,
        placementAngleRad: b.placementAngleRad,
        assemblyAdjustmentMm: b.assemblyAdjustmentMm,
        cureBowMm: b.cureBowMm,
        machiningErrorMm: machiningErrorMm != null ? machiningErrorMm : b.machiningErrorMm,
        pitchAccumulationMm: b.pitchAccumulationMm,
        requiredMarginMm: requiredMarginMm != null ? requiredMarginMm : b.requiredMarginMm
      };
  static function withFrame(h:InsertHole, frame:materia.assembly.AssemblyRecord.AssemblyFrame):InsertHole return {
    id: h.id,
    frame: frame,
    diameter: h.diameter,
    depth: h.depth,
    extent: h.extent,
    thread: h.thread,
    tapDrill: h.tapDrill,
    threadDepth: h.threadDepth,
    clearanceDiameter: h.clearanceDiameter,
    counterbore: h.counterbore,
    relief: h.relief,
    limits: h.limits
  };
  static function withFrameXY(f:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float,
      y:Float):materia.assembly.AssemblyRecord.AssemblyFrame return {
        x: x,
        y: y,
        z: f.z,
        qx: f.qx,
        qy: f.qy,
        qz: f.qz,
        qw: f.qw
      };
  static function withManufacturing(m:materia.casting.InsertManufacturing,
      ?holeRoutes:Array<{holeId:String, route:InsertHoleRoute}>,
      ?mountingRequirements:Array<materia.casting.InsertMountHoleRequirement>):materia.casting
    .InsertManufacturing return {
      material: m.material,
      blank: m.blank,
      holeRoutes: holeRoutes != null ? holeRoutes : m.holeRoutes,
      mountingRequirements: mountingRequirements != null ? mountingRequirements : m.mountingRequirements,
      inspections: m.inspections,
      processReference: m.processReference
    };
  static function withRequirementBudget(r:materia.casting.InsertMountHoleRequirement,
      b:HoleClearanceBudget):materia.casting.InsertMountHoleRequirement return {
        holeId: r.holeId,
        componentPath: r.componentPath,
        componentFingerprint: r.componentFingerprint,
        connectorId: r.connectorId,
        connectorFrame: r.connectorFrame,
        clearanceReference: r.clearanceReference,
        permittedRoutes: r.permittedRoutes,
        budget: b
      };
  static function withInsertOrigin(i:materia.tooling.casting.CastingToolingInput.CastingToolingInsert,
      origin:materia.casting.InsertOrigin):materia.tooling.casting.CastingToolingInput.CastingToolingInsert return {
        id: i.id,
        body: i.body,
        holes: i.holes,
        origin: origin,
        anchorage: i.anchorage,
        interfaces: i.interfaces,
        material: i.material,
        pose: i.pose,
        role: i.role,
        label: i.label,
        positionTolerance: i.positionTolerance,
        finish: i.finish
      };

  public static function run():Void {
    var both = [InsertHoleRoute.BeforeCasting, InsertHoleRoute.TransferAfterCasting];
    var source = budget();
    check(switch HoleClearanceBudgets.choose(source, both) {
      case UsePreCast(margin):
        Math.abs(margin - 0.12) < 1e-12;
      default:
        false;
    }, "closed worst-case budget selects pre-cast drilling");
    source = budget(null, Known(0.001));
    check(switch HoleClearanceBudgets.choose(source, both) {
      case UseTransfer(margin):
        Math.abs(margin - 0.2) < 1e-12;
      default:
        false;
    }, "rotation over the real lever arm requires transfer drilling");
    check(switch HoleClearanceBudgets.choose(source, [InsertHoleRoute.BeforeCasting]) {
      case ChangeDesign(_):
        true;
      default:
        false;
    }, "a forbidden transfer route cannot silently rescue pre-cast drilling");
    source = budget(Unresolved("placementOffsetMm"));
    check(switch HoleClearanceBudgets.choose(source, both) {
      case UseTransfer(_):
        true;
      default:
        false;
    }, "transfer eliminates unresolved insert placement error");
    check(switch HoleClearanceBudgets.choose(source, [InsertHoleRoute.BeforeCasting]) {
      case AwaitInputs(missing):
        missing.indexOf("placementOffsetMm") >= 0;
      default:
        false;
    }, "unknown pre-cast error stays pending when transfer is forbidden");
    source = budget(Unresolved("placementOffsetMm"), null, null, Unresolved("machiningErrorMm"));
    check(switch HoleClearanceBudgets.choose(source, both) {
      case ProposeTransfer(missing):
        missing.join(",") == "machiningErrorMm";
      default:
        false;
    }, "proposed transfer still requires its guide and machining budget");
    source = budget(Unresolved("placementOffsetMm"), null, null, Known(0.3));
    check(switch HoleClearanceBudgets.choose(source, both) {
      case ChangeDesign(_):
        true;
      default:
        false;
    }, "inadequate machining accuracy fails both routes even with unknown placement");
    check(switch HoleClearanceBudgets.choose(budget(), []) {
      case ChangeDesign(_):
        true;
      default:
        false;
    }, "no route permission requires a source design change");
    var error = "";
    source = budget(null, null, Known(-0.1));
    try HoleClearanceBudgets.assess(source) catch (e:Exception) error = '$e';
    check(error.indexOf("cureBowMm") >= 0, "negative error bounds are rejected by field name");
    error = "";
    try HoleClearanceBudgets.choose(budget(),
      [InsertHoleRoute.BeforeCasting, InsertHoleRoute.BeforeCasting]) catch (e:Exception) error = '$e';
    check(error.indexOf("Duplicate") >= 0, "route permissions are unique");
    var requirement:materia.casting.InsertMountHoleRequirement = {
      holeId: "rail-mount-1",
      componentPath: "xyStage/railYLeft",
      componentFingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("test rail recipe")).toHex(),
      connectorId: "mount1",
      connectorFrame: F.alongY(0, 200, 35, 0, 0, 1),
      clearanceReference: materia.casting.CastingInput.CastingTextInput.Known("test reference"),
      permittedRoutes: both,
      budget: budget()
    };
    var copied = InsertMountHoleRequirements.copy([requirement]);
    check(copied[0].componentPath == requirement.componentPath && copied[0].connectorFrame.z == 35,
      "placed component and connector lineage survive the strict codec");
    var hole:InsertHole = {
      id: "rail-mount-1",
      frame: F.fromRotationMatrix(0, 200, 20, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      diameter: 3.3,
      depth: 17,
      extent: HoleExtent.Blind,
      thread: {
        designation: "M4",
        majorDiameter: 4,
        pitch: 0.7,
        starts: 1,
        hand: InsertThreadHand.Right,
        internal: true,
        toleranceClass: "6H",
        profile: InsertThreadProfile.Metric
      },
      tapDrill: 3.3,
      threadDepth: 16,
      clearanceDiameter: 4.5,
      counterbore: null,
      relief: null,
      limits: {
        policyId: "test-thread-policy",
        threaded: {minEngagement: 5.2, minTipGap: 1},
        minBack: 3,
        minWall: 4,
        minClearance: 1,
        overrides: []
      }
    };
    var holes = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]));
    InsertMountHoleRequirements.references(copied, holes);
    check(holes[0].frame.z == 20, "validation preserves the one source entry frame below the rail connector");
    holes[0] = withFrame(holes[0], withFrameXY(holes[0].frame, 1, Math.sqrt(200 * 200 - 1)));
    error = "";
    try InsertMountHoleRequirements.references(copied, holes) catch (e:Exception) error = '$e';
    check(error.indexOf("not coaxial") >= 0,
      "a shifted hole breaks only the connector line, preserving its datum distance");
    holes[0] = withFrame(holes[0], F.alongY(0, 200, 20, 0, 0, 1));
    error = "";
    try InsertMountHoleRequirements.references(copied, holes) catch (e:Exception) error = '$e';
    check(error.indexOf("axis differs") >= 0, "a rotated hole breaks connector lineage independently");
    error = "";
    try InsertMountHoleRequirements.snapshot(std.json.JsonValue
      .List(InsertMountHoleRequirements.records([requirement, requirement]))) catch (e:Exception) error = '$e';
    check(error.indexOf("Duplicate mounting-hole") >= 0, "one requirement per source hole");
    var changed = materia.casting.CastingRecordCodec.withField(InsertMountHoleRequirements.records([requirement])[0],
      "future", true);
    error = "";
    try InsertMountHoleRequirements.snapshot(std.json.JsonValue.List([changed])) catch (e:Exception) error = '$e';
    check(error.length > 0, "unknown mounting requirement fields are rejected");
    holes = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]));
    var material =
      materia.casting.InsertMaterial.InsertMaterials.specification(materia.casting.InsertMaterial.C45Bright);
    var manufacturing = withManufacturing(materia.casting.InsertManufacturing.InsertManufacturingCodec.draft(material),
      [{holeId: hole.id, route: InsertHoleRoute.BeforeCasting}],
      copied);
    materia.casting.InsertManufacturing.InsertManufacturingCodec.references(manufacturing, holes, []);
    var insert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: "rail-seat",
      body: Primitive(materia.casting.CastingSolid.Box(40, 500, 20)),
      holes: holes,
      origin: Fabricated(manufacturing),
      anchorage: Undeclared,
      interfaces: [],
      material: material,
      pose: F.identity(),
      role: materia.casting.InsertSpec.InsertRole.GuideSeat,
      label: "test guide seat",
      positionTolerance: 0.01,
      finish: materia.casting.InsertSpec.InsertFinish.AsSupplied
    };
    var job = materia.tooling.casting.InsertManufacturingPlan.build(insert);
    check(job.holeBudgets.length == 1
      && job.holeBudgets[0].status == "pass" && job.holeBudgets[0].route == InsertHoleRoute.BeforeCasting,
      "source budget drives the manufacturing report");
    var pendingReq = withRequirementBudget(manufacturing.mountingRequirements[0],
      withBudget(manufacturing.mountingRequirements[0].budget,
      Unresolved("machiningErrorMm"),
      Unresolved("requiredMarginMm")));
    manufacturing = withManufacturing(manufacturing, null, [pendingReq]);
    error = "";
    try materia.casting.InsertManufacturing.InsertManufacturingCodec.references(manufacturing,
      holes, []) catch (e:Exception) error = '$e';
    check(error.indexOf("differs from clearance budget") >= 0,
      "stale pre-cast route cannot survive missing budget inputs");
    manufacturing = withManufacturing(manufacturing, [{holeId: hole.id, route: InsertHoleRoute.TransferAfterCasting}]);
    insert = withInsertOrigin(insert, Fabricated(manufacturing));
    job = materia.tooling.casting.InsertManufacturingPlan.build(insert);
    check(job.holeBudgets[0].status == "pending" && job.holeBudgets[0].missingInputs.indexOf("machiningErrorMm") >= 0,
      "post-cast proposal retains unresolved guide accuracy");
    var transfer = job.operations.filter(operation -> operation.kind
      == materia.tooling.casting.InsertManufacturingPlan.InsertOperationKind.TransferDrill);
    check(transfer.length == 1
      && materia.tooling.casting.InsertManufacturingPlan.instructions(transfer[0]).join(" ").indexOf("guide bushing")
      >= 0,
      "transfer operation names the bushing and swarf protection");
    var before = materia.casting.InsertStages.holes({
      body: insert.body,
      holes: holes,
      origin: insert.origin,
      anchorage: insert.anchorage,
      interfaces: []
    },
      materia.casting.InsertStages.InsertStage.BeforeCasting);
    check(before.length == 0, "proposed transfer holes never enter pre-cast geometry");
    var raw = materia.casting.CastingRecordCodec.withoutField(materia.casting.InsertManufacturing
      .InsertManufacturingCodec.record(manufacturing), "mountingRequirements");
    error = "";
    try materia.casting.InsertManufacturing.InsertManufacturingCodec.snapshot(raw) catch (e:Exception) error =
      '$e';
    check(error.length > 0, "old manufacturing encoding has no compatibility default");
    println('HoleClearanceBudgetTests: $assertions assertions passed');
  }

  public static function main():Void run();
}
