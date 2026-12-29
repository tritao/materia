import SinglePocketSetup;
import materia.assembly.AssemblyFrames as F;
import materia.machine.tooling.FormerManufacturing;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.FormerConstruction;

class FormerManufacturingTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function box(id:String, width:Float, depth:Float, height:Float):MoldFormer return {
    volume: {
      id: id,
      material: FormerStock,
      profiles: [],
      regions: [],
      cuts: [],
      pieces: [{x: 0, y: 0, z: 0, width: width, depth: depth, height: height}]
    },
    featureIds: [],
    withdrawal: {x: 0, y: 0, z: -1},
    draftDegrees: 0
  };

  static function removal(former:MoldFormer, recipe:materia.tooling.ToolingRecipe, pitch:Float = 0.0002):Void {
    final construction = FormerManufacturing.plan(former, recipe);
    final stock = switch construction.build {
      case Solid(stock, _, _):
        stock;
      default:
        throw "Expected solid former";
    };
    final record = FormerManufacturing.machining(former.volume.id,
      materia.tooling.casting.MoldRegions.tooling(former.volume),
      construction.stockToMold,
      stock,
      former.draftDegrees,
      recipe);
    final settings = MillFabricationSetup.cam([materia.tooling.panel.PanelJoints.blank("board",
      40,
      30,
      recipe.panel,
      6,
      2)]);
    final programs = materia.cam.CamToolingFormers.build(record, settings);
    check(programs.length == (former.draftDegrees == 0 ? 1 : 2),
      "separate tool touch-offs share the existing contour CAM");
    final cache = materia.machine.assembly.PosedParts();
    final local = cache.posed(materia.machine.tooling.ToolingVolume.fromVolume(former.volume),
      F.inverse(record.stockToMold));
    cache.close();
    var meshTolerance = recipe.former.toleranceMm / 20;
    if (former.draftDegrees > 0) meshTolerance *= Math.tan(former.draftDegrees * Math.PI / 180);
    final mesh = local.shape.tessellate(meshTolerance, 0.1);
    local.close();
    final base:Float = settings.spoilboardPlane ?? throw Exception("Missing spoilboard plane");
    final positions = [for (i in 0...mesh.vertexCount * 3) mesh.vertices.getDouble(i * 8) * 0.001 + (i % 3
      == 2 ? base : settings.blankMargin)];
    final indices = [for (i in 0...mesh.indexCount) mesh.indices.getInt32(4 * i)];
    final width = record.widthMm * 0.001 + 2 * settings.blankMargin;
    final depth = record.depthMm * 0.001 + 2 * settings.blankMargin;
    final height = stock.measuredThickness * 0.001;
    final lattice = materia.stock.StockLattice({
      originX: pitch * 0.137,
      originY: pitch * 0.293,
      originZ: base + pitch * 0.419,
      spacing: pitch,
      countX: Math.ceil(width / pitch),
      countY: Math.ceil(depth / pitch),
      countZ: Math.ceil(height / pitch)
    });
    final target = materia.stock.Stock.fromTriangles(lattice, positions, indices);
    final actual = materia.stock.Stock.box(lattice, 0, 0, base, width, depth, base + height);
    actual.setThreads(1);
    defer {
      target.dispose();
      actual.dispose();
    }
    for (program in programs) {
      final code = materia.cnc.CncWriter.write(program.program,
        materia.cnc.CncController(materia.cnc.CncDialect.LinuxCnc, program.program.tools));
      check(code.contains("G54"), "former programs export with the declared controller work offset");
      final report = actual.cut(materia.stock.CutMoves.fromProgram(program.program));
      check(report.rapidContacts().length == 0, "former CAM never rapids through uncut material");
      check(report.collisions().length == 0, "former CAM keeps non-cutting tool zones clear");
    }
    for (axis in actual.compareAll(target)) {
      check(axis.deepestGouge() <= record.toleranceMm * 0.001,
        "former gouge stays within declared tolerance: " + axis.deepestGouge());
      check(axis.thickestLeftover() <= record.toleranceMm * 0.001,
        "former leftover stays within declared tolerance: " + axis.thickestLeftover());
    }
  }

  public static function main():Void {
    materia.tooling.casting.CastingMoldPlanner.setGeometry(materia.machine.tooling.NativeCastingMoldKernel());
    final recipe = SinglePocketSetup.document().recipe;
    final small = FormerManufacturing.plan(box("shallow", 40, 30, 8), recipe);
    check(switch small.build {
      case Solid(stock, depth, _):
        stock.measuredThickness == 18 && depth == 10;
      default:
        false;
    }, "shallow former is faced from one declared sheet");
    final stem = FormerManufacturing.plan(box("stem", 20, 20, 20), recipe);
    check(switch stem.build {
      case Solid(stock, depth, _):
        stock.measuredThickness == 25 && depth == 5;
      default:
        false;
    }, "stem uses the next declared thickness without laminations");
    final tall = box("tall", 111, 110, 120);
    final construction = FormerManufacturing.plan(tall, recipe);
    check(switch construction.build {
      case PanelBox(_, panels, _):
        panels.members.length == 5;
      default:
        false;
    }, "tall former is an open five-panel shell");
    final evidence = FormerManufacturing.boxEvidence(tall, construction, recipe.minimumLigament);
    check(evidence.differenceMm3 < 1e-6,
      "boards plus declared air and rabbet seals exactly reconstruct the former envelope");
    check(evidence.minimumWallMm >= recipe.minimumLigament - 1e-7,
      "hollow interior stays away from closed cavity faces");
    final targets = FormerManufacturing.panelTargets(tall, construction);
    for (target in targets) {
      check(target.part.valid() && target.part.solidCount() == 1,
        "each former board is one manufacturable connected part");
      target.part.close();
    }
    var longId = "";
    for (_ in 0...128) longId += "a";
    final baseNeck = box(longId, 90, 100, 90);
    final nv = baseNeck.volume;
    final neck:MoldFormer = {
      volume: {
        id: nv.id,
        material: nv.material,
        pieces: [
          {x: 10, y: 10, z: 30, width: 90, depth: 100, height: 90},
          {x: 0, y: 0, z: 0, width: 110, depth: 120, height: 12}
        ],
        regions: nv.regions,
        profiles: [{
          panelId: "test-wall",
          operationId: "neck-opening",
          contour: materia.tooling.panel.PanelContours.rectangle(10, 10, 90, 100),
          pose: F.translation(0, 0, 12),
          depth: 18,
          subtract: []
        }],
        cuts: nv.cuts
      },
      featureIds: baseNeck.featureIds,
      withdrawal: baseNeck.withdrawal,
      draftDegrees: baseNeck.draftDegrees
    };
    final castingEnvelope = materia.tooling.casting.MoldRegions.box({
      x: -10,
      y: -10,
      z: 30,
      width: 130,
      depth: 140,
      height: 100
    });
    final neckConstruction = FormerManufacturing.plan(neck, recipe, null, castingEnvelope);
    check(switch neckConstruction.build {
      case PanelBox(_, panels, body):
        panels.members.length == 5 && body.heightMm == 90;
      case Unsupported(reason):
        throw reason;
      default:
        false;
    }, "necked former uses panels around its body only");
    check(neckConstruction.attachments.length == 2, "neck and flange are removable single-sheet parts");
    for (attachment in neckConstruction.attachments) {
      materia.tooling.ToolingIds.validate(attachment.id);
      check(attachment.id.byteLength() <= 128, "derived sheet IDs reserve suffix space for maximum-length source IDs");
    }
    final neckEvidence = FormerManufacturing.boxEvidence(neck, neckConstruction, recipe.minimumLigament);
    check(neckEvidence.differenceMm3 < 1e-6, "necked panel former exactly reconstructs with its separate sheet parts");
    removal(box("solid-cam", 40, 30, 8), recipe);
    final baseTapered = box("tapered-cam", 40, 30, 8);
    final tv = baseTapered.volume;
    final tapered:MoldFormer = {
      volume: {
        id: tv.id,
        material: tv.material,
        pieces: [],
        regions: [materia.casting.CastingRegion.Drafted("tapered-cam",
          materia.casting.CastingProfiles.rectangle(0, 0, 40, 30),
          F.fromRotationMatrix(0, 30, 8, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
          8,
          3)],
        profiles: tv.profiles,
        cuts: tv.cuts
      },
      featureIds: baseTapered.featureIds,
      withdrawal: baseTapered.withdrawal,
      draftDegrees: 3
    };
    removal(tapered, recipe);
    removal(tapered, recipe, 0.0001);
    final baseRounded = box("rounded-taper-cam", 40, 30, 8);
    final rv = baseRounded.volume;
    final rounded:MoldFormer = {
      volume: {
        id: rv.id,
        material: rv.material,
        pieces: [],
        regions: [materia.casting.CastingRegion.Drafted("rounded-taper-cam",
          materia.casting.CastingProfiles.roundedRectangle(0, 0, 40, 30, 6),
          F.fromRotationMatrix(0, 30, 8, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
          8,
          3)],
        profiles: rv.profiles,
        cuts: rv.cuts
      },
      featureIds: baseRounded.featureIds,
      withdrawal: baseRounded.withdrawal,
      draftDegrees: 3
    };
    removal(rounded, recipe, 0.0001);
    final baseDoc = SinglePocketSetup.document();
    final bi = baseDoc.input;
    final bs = baseDoc.setup;
    final br = baseDoc.recipe;
    final docInput:materia.tooling.casting.CastingToolingInput = {
      id: bi.id,
      revision: bi.revision,
      lengthUnit: bi.lengthUnit,
      datumScheme: bi.datumScheme,
      interfaceContext: bi.interfaceContext,
      interfaces: bi.interfaces,
      envelope: bi.envelope,
      features: bi.features.filter(feature -> feature.kind
        != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess),
      postCureInserts: bi.postCureInserts,
      inserts: [],
      liftingPoints: bi.liftingPoints
    };
    final document:materia.tooling.ToolingDocument = {
      input: docInput,
      setup: {
        id: bs.id,
        revision: bs.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(docInput),
        sourceToMold: bs.sourceToMold,
        fillHeightMm: bs.fillHeightMm,
        freeboardMm: bs.freeboardMm
      },
      recipe: {
        former: br.former,
        featureRules: [for (rule in br.featureRules)
          rule.kind == materia.casting.CastingFeature.CastingFeatureKind.Lightening ? {
            kind: rule.kind,
            opening: rule.opening,
            strategy: ReusableFormer,
            priority: rule.priority,
            preferredAxis: rule.preferredAxis,
            useEPSAboveBoardThickness: rule.useEPSAboveBoardThickness
          } : rule],
        designReview: br.designReview,
        id: br.id,
        revision: br.revision,
        panel: br.panel,
        core: br.core,
        jointClearance: br.jointClearance,
        jointLiningAllowance: br.jointLiningAllowance,
        jointMachiningAllowance: br.jointMachiningAllowance,
        hardware: br.hardware,
        coreWireAxis: br.coreWireAxis,
        adhesiveLineThickness: br.adhesiveLineThickness,
        mixDensityKgM3: br.mixDensityKgM3,
        steelDensityKgM3: br.steelDensityKgM3,
        handlingLoadFactor: br.handlingLoadFactor,
        linerThickness: br.linerThickness,
        routerDiameter: br.routerDiameter,
        minimumLigament: br.minimumLigament,
        resinSpec: br.resinSpec,
        releaseSystem: br.releaseSystem,
        adhesiveSpec: br.adhesiveSpec,
        processEvidence: br.processEvidence
      }
    };
    final options:materia.tooling.casting.CastingMoldPlan.CastingMoldOptions = {
      foundationJointProcesses: [],
      replicationJigs: [],
      precision: [],
      compaction: {
        method: materia.tooling.casting.CastingMoldPlan.CompactionMethod.Undeclared,
        bedInterfaceReference: null,
        frequencyHz: null,
        amplitudeMm: null,
        durationSeconds: null,
        evidence: []
      },
      serviceOrientation: document.setup.sourceToMold,
      overlapRule: materia.tooling.casting.CastingMoldPlan.OverlapRule.ReservedThenPriority,
      liftingEvidence: []
    };
    final mold = materia.tooling.casting.CastingMoldPlanner.plan(document, options);
    final report = materia.machine.tooling.FormerShopExport.build(mold);
    check(report.formers.length == 1 && report.formers[0].boards.length == 5,
      "shop report includes the complete panel former stock");
    var fabrication = materia.tooling.export.ToolingFabrication.plan(mold, MillFabricationSetup.spec());
    fabrication = materia.machine.tooling.FormerShopExport.applyValidation(report, fabrication, mold);
    for (board in report.formers[0].boards) {
      check(fabrication.loads.estimates.count(load -> load.id == board.id && load.pressurePa > 0) == 1,
        "each hollow-former board carries the existing peak-pressure demand");
      check(fabrication.validation.count(row -> row.rule == "fabrication.plate." + board.id
        && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
        "each finished hollow-former board exposes the existing structural-model gap");
    }
    for (board in report.formers[0].boards) {
      check(board.machining != null,
        "each panel has an accessible neutral machining record: " + board.reasons.join("; "));
      check(board.sealingFaces.length > 0, "every routed panel lists its sealing faces");
    }
    final directory = std.fs.Files.workingDirectory().toString() + "/build/former-manufacturing-review";
    materia.machine.tooling.ToolingFiles.directory(directory);
    materia.machine.tooling.FormerShopExport.write(report, directory);
    final encoded = std.fs.Files.readText(directory + "/" + report.formers[0].id + ".assembly.json").unwrap();
    final restored = materia.machine.assembly.MachineAssembly.decode(encoded,
      materia.machine.tooling.ToolingComponents.registry());
    check(restored.components().length == 5, "finished clipped boards restore as a repairable assembly");

    final baseDrafted = box("drafted-tall", 111, 110, 120);
    final drafted:MoldFormer = {
      volume: baseDrafted.volume,
      featureIds: baseDrafted.featureIds,
      withdrawal: baseDrafted.withdrawal,
      draftDegrees: 3
    };
    final unsupported = FormerManufacturing.plan(drafted, recipe);
    check(switch unsupported.build {
      case Unsupported(reason):
        reason.contains("leaning wall panels");
      default:
        false;
    }, "drafted tall former reports the missing leaning-panel construction explicitly");
    if (std.process.Environment.arguments().contains("--mill")) {
      final started = std.time.Clock.unixTime();
      final frame = MillProject.smallFrame();
      println("FORMER production frame seconds " + (std.time.Clock.unixTime() - started));
      final plan = materia.tooling.casting.CastingMoldPlanner.plan(MillMoldSetup.document(frame),
        MillMoldSetup.options(frame));
      println("FORMER production plan seconds " + (std.time.Clock.unixTime() - started));
      final sourceCache = materia.machine.assembly.PosedParts();
      final resin = sourceCache.posed(materia.machine.tooling.ToolingSourceCasting.fromInput(plan.document.input),
        plan.document.setup.sourceToMold);
      sourceCache.close();
      for (former in plan.formers) {
        final build = FormerManufacturing.plan(former,
          plan.document.recipe,
          resin,
          materia.tooling.casting.MoldRegions.envelope(plan.document));
        println(former.volume.id + " " + switch build.build {
          case Solid(stock, _, _):
            "solid / " + stock.measuredThickness + " mm";
          case PanelBox(stock, panels, _):
            "panel box / " + panels.members.length + " panels / " + stock.measuredThickness + " mm";
          case Unsupported(reason):
            "unsupported / " + reason;
        });
        check(switch build.build {
          case Unsupported(_):
            false;
          default:
            true;
        }, "production former construction: " + former.volume.id);
      }
      if (std.process.Environment.arguments().contains("--shop")) {
        final shopReport = materia.machine.tooling.FormerShopExport.build(plan);
        for (item in shopReport.formers) {
          for (board in item.boards) {
            final machining = board.machining;
            if (machining == null) {
              println("FORMER-SHOP " + board.id + " unsupported " + board.reasons.join("; "));
            }
            else {
              final settings = MillFabricationSetup.cam([materia.tooling.panel.PanelJoints.blank("board",
                40,
                30,
                recipe.panel,
                6,
                2)]);
              final programs = materia.cam.CamToolingFormers.build(machining, settings);
              final accepted = programs.length > 0;
              check(accepted,
                "Every production board passes cutter-fit without changing its source contact: " + board.id);
              println("FORMER-SHOP " + board.id + " programs " + programs.length);
              final solid = switch item.construction.build {
                case Solid(_, _, _):
                  true;
                default:
                  false;
              };
              if (accepted && solid) {
                final former = plan.formers.filter(former -> former.volume.id == item.id)[0];
                removal(former, plan.document.recipe);
                println("FORMER-STOCKKIT " + board.id + " passed");
              }
            }
          }
        }
      }
      resin.close();
    }
    println('FormerManufacturingTests: $assertions assertions passed');
  }
}
