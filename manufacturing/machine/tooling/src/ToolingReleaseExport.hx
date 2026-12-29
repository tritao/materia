package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.project.FileAccess;
import materia.tooling.ReleasePlan;
import materia.tooling.ReleaseSystem;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.panel.PanelStockSpec;

typedef ReleaseStockFrame = {
  var stock:PanelStockSpec;
  var pose:AssemblyFrame;
}
typedef ReleaseGeometryPart = {
  var id:String;
  var sourceIds:Array<String>;
  var part:Part;
  var substrate:ReleaseSubstrate;
  var stock:Null<ReleaseStockFrame>;
}

/** Actual face/solid intersections define wet tooling and steel bond surfaces.
 * Bounds only cull impossible masking contacts; surviving pairs use exact CAD
 * distance. Native resources remain owned until the final contact query closes.
 */
class ToolingReleaseExport {
  static inline final CONTACT_MM = 1e-6;

  static function bounds(part:Model):materia.casting.Box3 {
    final box = part.shape.bounds();
    final a = box.get_min();
    final b = box.get_max();
    return {
      x: a.get_x(),
      y: a.get_y(),
      z: a.get_z(),
      width: b.get_x() - a.get_x(),
      depth: b.get_y() - a.get_y(),
      height: b.get_z() - a.get_z()
    };
  }

  static function mayTouch(a:materia.casting.Box3, b:materia.casting.Box3):Bool return a.x <= b.x + b.width + CONTACT_MM
    && b.x <= a.x + a.width + CONTACT_MM && a.y <= b.y + b.depth + CONTACT_MM
    && b.y <= a.y + a.depth + CONTACT_MM && a.z <= b.z + b.height + CONTACT_MM && b.z <= a.z + a.height + CONTACT_MM;

  static function exposed(face:Model, context:ReleaseStockFrame):Bool {
    if (face.shape.surfaceKind() != CadKit.SurfaceKind.Plane) return true;
    final inverse = F.inverse(context.pose);
    final worldNormal = face.shape.faceNormal();
    final normal = F.transformVector(inverse, worldNormal.get_x(), worldNormal.get_y(), worldNormal.get_z());
    if (Math.abs(Math.abs(normal.z) - 1) > 1e-8) return true;
    final center = face.shape.center();
    final z = F.transformPoint(inverse, center.get_x(), center.get_y(), center.get_z()).z;
    final stock = context.stock;
    final bottom = Math.abs(z) <= CONTACT_MM;
    final top = Math.abs(z - stock.measuredThickness) <= CONTACT_MM;
    final coated = stock.coatedFace;
    if (bottom && (coated == materia.tooling.ToolingEnums.CoatedFace.Both
      || coated == materia.tooling.ToolingEnums.CoatedFace.NegativeZ)) {
      return false;
    }
    if (top && (coated == materia.tooling.ToolingEnums.CoatedFace.Both
      || coated == materia.tooling.ToolingEnums.CoatedFace.PositiveZ)) {
      return false;
    }
    return true;
  }

  /** Borrowed geometry; a single exact surface query serves mold and fixture
   * assemblies. Each contact query uses its own copies and closes on throw.
   */
  public static function fromGeometry(sourceId:String,
      system:ReleaseSystem,
      coveringThicknessMm:Float,
      resin:Part,
      parts:Array<ReleaseGeometryPart>):ReleasePlan {
    final scope = Scope();
    final faces:Array<ReleaseFace> = [];
    final contacts:Array<{face:ReleaseFace, part:Model, bounds:materia.casting.Box3}> = [];
    defer scope.close();
    function add(id:String,
        sourceIds:Array<String>,
        part:Part,
        substrate:ReleaseSubstrate,
        stock:Null<ReleaseStockFrame>):Void {
      part = scope.own(Part(part.shape.cloneShape()));
      // These are physical contact queries, not machining/thread records.
      part.shape.setThreadedFaces([]);
      for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = scope.own(Model(part.shape.subshape(CadKit.ShapeKind.Face, index)));
        final area = face.shape.area();
        if (area <= 0) continue;
        final wet = scope.own(Model(face.shape.common(resin.shape)));
        final wetArea = wet.shape.area();
        final stockModel = stock;
        final seal = substrate == Board && (stockModel == null || exposed(face, stockModel));
        // Keep dry exposed board faces for sealing and all source steel
        // for clean handling; only real wet patches receive release.
        if (wetArea <= 0 && !seal && !ReleasePlans.isBonding(substrate) && substrate != EPSCovering) continue;
        final record:ReleaseFace = {
          id: materia.tooling.ToolingIds.derive("", id, "-release-face-" + index),
          partId: id,
          sourceIds: sourceIds.copy(),
          faceIndex: index,
          areaMm2: area,
          wettedAreaMm2: wetArea,
          bounds: bounds(face),
          substrate: substrate,
          needsSealing: seal,
          adjacentCoatedFaceIds: []
        };
        faces.push(record);
        if (wetArea > 0) contacts.push({face: record, part: wet, bounds: bounds(wet)});
      }
    }
    for (entry in parts) add(entry.id, entry.sourceIds, entry.part, entry.substrate, entry.stock);
    for (steel in contacts) {
      if (ReleasePlans.isBonding(steel.face.substrate)) {
        for (tool in contacts) {
          if (!ReleasePlans.isBonding(tool.face.substrate) && mayTouch(steel.bounds,
            tool.bounds) && steel.part.shape.distance(tool.part.shape)
            <= CONTACT_MM) {
            steel.face.adjacentCoatedFaceIds.push(tool.face.id);
          }
        }
        std.Comparison.sort(steel.face.adjacentCoatedFaceIds);
      }
    }
    final result = ReleasePlans.build(sourceId, system, coveringThicknessMm, faces);
    return result;
  }

  public static function build(plan:CastingMoldPlan, shop:FormerShopExport.FormerShopReport):ReleasePlan {
    final scope = Scope();
    final parts:Array<ReleaseGeometryPart> = [];
    final seen = Map<String, Bool>();
    defer scope.close();
    final source = scope.own(CastingMoldCad.source(plan));
    final box = bounds(source);
    final height = Math.min(box.height, plan.document.setup.fillHeightMm - box.z);
    if (height <= 0) throw "Release surfaces need resin below the declared fill plane";
    final fill = scope.own(ToolingBlock.placedBox({
      x: box.x,
      y: box.y,
      z: box.z,
      width: box.width,
      depth: box.depth,
      height: height
    }));
    final resin = scope.own(source.intersect(fill));
    function add(id:String,
        sourceIds:Array<String>,
        part:Part,
        substrate:ReleaseSubstrate,
        stock:Null<ReleaseStockFrame>):Void {
      scope.own(part);
      seen.set(id, true);
      parts.push({id: id, sourceIds: sourceIds, part: part, substrate: substrate, stock: stock});
    }
    final posed = materia.machine.assembly.PosedParts();
    defer posed.close();
    for (member in plan.panels.members.concat(plan.supportPanels)) {
      add(member.panel.id,
        [plan.document.input.id],
        posed.posed(ToolingPanel.fromPlan(member.panel), member.pose),
        Board,
        {stock: member.panel.stock, pose: member.pose});
    }
    for (core in plan.cores) {
      add(core.id,
        [core.featureId],
        materia.machine.structural.CastingRegionCad.part(core.cavity),
        EPSCovering,
        null);
    }
    for (former in plan.formers) {
      final items = shop.formers.filter(item -> item.id == former.volume.id);
      if (items.length != 1) throw "Missing former construction for release surfaces: " + former.volume.id;
      final item = items[0];
      seen.set(former.volume.id, true);
      if (item.boards.length == 0) {
        // The missing manufacturing route stays Unsupported elsewhere;
        // its required exposed-board sealing is still explicit here.
        add(former.volume.id,
          former.featureIds,
          ToolingVolume.geometryOf(former.volume),
          Board,
          {stock: plan.document.recipe.panel, pose: item.construction.stockToMold});
      } else {
        for (board in item.boards) {
          add(board.id,
            former.featureIds,
            materia.machine.structural.CastingRegionCad.part(board.region),
            Board,
            {stock: board.stock, pose: board.pose});
        }
      }
    }
    for (seal in plan.seals) {
      add(seal.volume.id,
        [seal.insertId],
        ToolingVolume.geometryOf(seal.volume),
        SealedCompound,
        null);
    }
    for (fixture in plan.fixtures) {
      for (volume in MoldFixtures.volumes(fixture)) {
        add(volume.id,
          [fixture.insertId],
          ToolingVolume.geometryOf(volume),
          ToolingMetal,
          null);
      }
    }
    for (insert in plan.document.input.inserts) {
      add(materia.tooling.ToolingIds.derive("insert-", insert.id),
        [insert.id],
        CastingMoldCad.steel(plan, insert.id),
        BondingSteel,
        null);
    }
    for (hardware in CastingMoldCad.anchorComponents(plan)) {
      add(hardware.id,
        [hardware.insertId, hardware.anchorId],
        posed.posed(hardware.part, hardware.pose),
        BondingSteel,
        null);
    }
    // Reuse the actual shared hardware builders, including threaded masks,
    // end caps and fixture screws. No second screw-stack implementation.
    final assembly = CastingMoldCad.assembly(plan);
    final poses = assembly.solvedPoses();
    for (row in assembly.components()) {
      if (!seen.exists(row.id)) {
        final rowPose = poses.get(row.id);
        if (rowPose == null) throw 'Missing solved pose for "${row.id}"';
        add(row.id,
          [plan.document.input.id],
          posed.posed(row.component, rowPose),
          ToolingMetal,
          null);
      }
    }
    final result = fromGeometry(plan.document.input.id,
      plan.document.recipe.releaseSystem,
      plan.document.recipe.linerThickness,
      resin,
      parts);
    return result;
  }

  /** Fixture assemblies supply their already-built source casting and parts.
   * Surface extraction and process planning are the same path as mold tooling.
   */
  public static function fromAssembly(document:materia.tooling.ToolingDocument,
      assembly:materia.machine.assembly.MachineAssembly):ReleasePlan {
    final scope = Scope();
    final parts:Array<ReleaseGeometryPart> = [];
    var resin:Null<Part> = null;
    final poses = assembly.solvedPoses();
    final posed = materia.machine.assembly.PosedParts();
    defer {
      posed.close();
      scope.close();
    }
    for (row in assembly.components()) {
      final pose = poses.get(row.id);
      if (pose == null) throw 'Missing solved pose for "${row.id}"';
      final part = scope.own(posed.posed(row.component, pose));
      if ((row.component is ToolingSourceCasting)) {
        if (resin != null) throw "Release fixture has more than one source casting";
        resin = part;
        continue;
      }
      final insert = document.input.inserts.filter(item -> materia.tooling.ToolingIds.derive("insert-",
        item.id) == row.id);
      var kind:ReleaseSubstrate = insert.length > 0 ? BondingSteel : ToolingMetal;
      var stock:Null<ReleaseStockFrame> = null;
      final panel = row.component as? ToolingPanel;
      if (panel != null) {
        stock = {stock: panel.plan().stock, pose: pose};
        kind = Board;
      }
      parts.push({
        id: row.id,
        sourceIds: insert.length > 0 ? [insert[0].id] : [document.input.id],
        part: part,
        substrate: kind,
        stock: stock
      });
    }
    if (resin == null) throw "Release fixture needs its source casting geometry";
    final result = fromGeometry(document.input.id,
      document.recipe.releaseSystem,
      document.recipe.linerThickness,
      resin,
      parts);
    return result;
  }

  static function timing(input:Null<materia.casting.CastingInput>):String {
    if (input == null) return "";
    final value:materia.casting.CastingInput = input;
    return switch value {
      case Known(seconds):
        '$seconds' + " s";
      case Unresolved(reason):
        "Pending: " + reason;
    };
  }

  public static function write(plan:CastingMoldPlan,
      shop:FormerShopExport.FormerShopReport,
      dir:String,
      ?chemical:materia.tooling.ToolingValidation):Array<materia.tooling.ToolingValidation> return writeReport(build(plan,
    shop),
    materia.tooling.casting.CastingMoldPlanner.fingerprint(plan),
    dir,
    chemical);

  public static function writeAssembly(document:materia.tooling.ToolingDocument,
      assembly:materia.machine.assembly.MachineAssembly,
      dir:String):Array<materia.tooling.ToolingValidation> {
    final fingerprint = materia.tooling.ToolingCodec.digest({
      document: materia.tooling.ToolingCodec.documentFingerprint(document),
      assembly: assembly.encode()
    });
    return writeReport(fromAssembly(document, assembly), fingerprint, dir, null);
  }

  static function writeReport(release:ReleasePlan,
      fingerprint:String,
      dir:String,
      chemical:Null<materia.tooling.ToolingValidation>):Array<materia.tooling.ToolingValidation> {
    final checks = ReleasePlans.validate(release);
    var resolvedChemical = chemical;
    if (resolvedChemical == null) {
      resolvedChemical =
        materia.tooling.ToolingValidation.ToolingReadiness.pending("fabrication.materials.compatibility",
        [release.sourceId],
        "Physical resin/EPS/adhesive/release coupon evidence has not been supplied to this review export.");
      checks.push(resolvedChemical);
    }
    final baseObj = materia.casting.CastingRecordCodec.requireObject(ReleasePlans.record(release), "release plan");
    final fields = [for (entry in baseObj) entry];
    for (entry in [
      std.json.JsonField("format", std.json.JsonValue.Text("materia.tooling.release-system")),
      std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
      std.json.JsonField("sourceFingerprint", std.json.JsonValue.Text(fingerprint)),
      std.json.JsonField("chemicalCompatibilityRule",
        std.json.JsonValue.Text("fabrication.materials.compatibility")),
      std.json.JsonField("chemicalCompatibility", materia.project.CanonicalJson.toJsonValue(chemical)),
      std.json.JsonField("validation", materia.project.CanonicalJson.toJsonValue(checks))
    ]) {
      fields.push(entry);
    }
    FileAccess.writeText(dir + "/release-system.json",
      materia.tooling.ToolingCodec.canonical(std.json.JsonValue.Object(std.json.JsonObject.of(fields)))
      + "\n");
    final rows = [["sequence", "part_id", "action", "coat", "time", "face_ids"]];
    final lines = [
      "# Release and sealing procedure",
      "",
      "Complete every preparation step below before fitting any insert or anchored steel assembly. Then follow the "
        + "checked geometric assembly order. Keep source steel out of the coating area; never coat insert or anchor "
        + "bonding faces.",
      "",
      "Resolve the declared product references and manufacturer times before work. Chemical compatibility of resin, "
        + "EPS, adhesive and release remains Pending until the existing fabrication materials rule has a passing physical"
        + " coupon-trial reference. Product declarations alone are insufficient.",
      "",
      "Cover the resin-wetted EPS portions continuously across stock glue seams, and seal the covering at mold "
        + "penetrations with the declared seam process. Keep dry carrier/foot adhesive and clamp contacts free of "
        + "covering and release agent. Complete and cure support bonds before applying release. The covering thickness is"
        + " already included in core geometry; do not add another dimensional allowance.",
      ""
    ];
    for (index in 0...release.steps.length) {
      final step = release.steps[index];
      final time = timing(step.seconds);
      rows.push([
        '${index + 1}',
        step.partId,
        (step.action:String),
        step.coat == 0 ? "" : '${step.coat}',
        time,
        step.faceIds.join(";")
      ]);
      lines.push((index + 1) + ". `" + step.partId + "`: " + (step.action:String) + (step.coat == 0
        ? "" : " coat " + step.coat) + (time == "" ? "" : " — " + time) + ". Faces: " + step.faceIds.join(", ") + ".");
    }
    lines.push("\nDo not coat the must-not-coat faces in release-system.json. Mask the listed adjacent bonding faces, protect "
      + "clean steel during handling, and remove temporary masks without contaminating bonding surfaces before the "
      + "pour. Board/grip, product timing and physical coupon qualification remain required.");
    FileAccess.writeText(dir + "/release-operations.csv",
      materia.tooling.export.ToolingFabrication.csv(rows));
    FileAccess.writeText(dir + "/release-system.md", lines.join("\n") + "\n");
    return checks;
  }
}
