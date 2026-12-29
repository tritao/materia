package materia.cad.sheetmetal.ir;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.sheetmetal.ir.SceneArtifactBend;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactPressBending;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactRegrip;
import materia.cad.sheetmetal.ir.SceneArtifactSheet;
import materia.cad.sheetmetal.ir.SheetDefinition.SheetDefinitions;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.SceneArtifactMissionValidator;
import materia.project.SceneArtifactValidator;
import std.bytes.Bytes;
import std.wire.MessagePack;

/**
 * Sheet stock and press bending as scene artifact extensions: stock on the artifact, the installed press process on its
 * press binding and each bend or regrip on its mission step. `validate` checks them against the artifact that carries
 * them; the artifact codec itself does not.
 */
class SheetBendingArtifact {
  public static inline final STOCK:String = "materia.sheetmetal.stock";
  public static inline final PRESS:String = "materia.sheetmetal.press-bending";
  public static inline final BEND:String = "materia.sheetmetal.bend";
  public static inline final REGRIP:String = "materia.sheetmetal.regrip";

  public static function stockExtension(sheets:Array<SceneArtifactSheet>):SceneArtifactExtension
    return {id: STOCK, payload: MessagePack.encode(sheets)};

  public static function pressExtension(binding:SceneArtifactPressBending):SceneArtifactExtension
    return {id: PRESS, payload: MessagePack.encode(binding)};

  public static function bendExtension(bend:SceneArtifactBend):SceneArtifactExtension
    return {id: BEND, payload: MessagePack.encode(bend)};

  public static function regripExtension(regrip:SceneArtifactRegrip):SceneArtifactExtension
    return {id: REGRIP, payload: MessagePack.encode(regrip)};

  /** The authored stock, empty when the artifact has none. */
  public static function sheets(extensions:Null<Array<SceneArtifactExtension>>):Array<SceneArtifactSheet> {
    final payload = SceneArtifactExtensions.find(extensions, STOCK);
    if (payload == null) return [];
    return switch MessagePack.decode<Array<SceneArtifactSheet>>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene sheet stock payload is corrupt";
    };
  }

  public static function pressBending(press:Null<SceneArtifactPressBrake>):Null<SceneArtifactPressBending> {
    final payload = SceneArtifactExtensions.find(press?.extensions, PRESS);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactPressBending>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene press bending payload is corrupt";
    };
  }

  public static function bend(step:SceneArtifactMissionStep):Null<SceneArtifactBend> {
    final payload = SceneArtifactExtensions.find(step.extensions, BEND);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactBend>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene bend payload is corrupt";
    };
  }

  public static function regrip(step:SceneArtifactMissionStep):Null<SceneArtifactRegrip> {
    final payload = SceneArtifactExtensions.find(step.extensions, REGRIP);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactRegrip>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene regrip payload is corrupt";
    };
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check every sheet and bending record of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final stocks = sheets(data.extensions);
    if (SceneArtifactExtensions.find(data.extensions, STOCK) != null) {
      validateSheets(stocks, data);
      // Named by ID: sheet stock must not depend on the wire-cutting owner to refuse its job.
      if (SceneArtifactExtensions.find(data.extensions, "materia.process.wire-cutting") != null)
        throw "Scene artifact wire cutting needs exclusive execution ownership";
    }
    final press = data.machineMotion?.pressBrake;
    final binding = pressBending(press);
    final assembly = data.assemblyDefinition;
    if (binding != null) {
      if (press == null || assembly == null) throw "Scene bending has no installed press binding";
      final definition = AssemblyDefinitionFlattener.flattenView(assembly);
      final occurrences = [for (item in definition.occurrences) item.id];
      SceneBending.validatePress(binding, at -> SceneArtifactValidator.frameExists(definition, at),
        id -> occurrences.contains(id));
      for (step in press.steps) {
        if ([for (station in binding.stations) if (station.id == step.station) station].length != 1)
          throw 'Press program station "${step.station}" has no unique installed process binding';
      }
    }
    final missions = data.missions;
    if (missions != null) {
      for (mission in missions) validateMission(mission, data, stocks, binding);
    }
  }

  static function validateSheets(stocks:Array<SceneArtifactSheet>, data:SceneArtifactData):Void {
    final assembly = data.assemblyDefinition;
    final project = data.project;
    if (stocks.length == 0 || stocks.length > 1000 || assembly == null || project == null)
      throw "Scene sheet stock needs an assembly and dynamic project occurrences";
    final flat = AssemblyDefinitionFlattener.flattenView(assembly);
    final seen = Map<String, Bool>();
    for (stock in stocks) {
      if (stock.occurrence == null || seen.exists(stock.occurrence)
        || !project.dynamicParts.contains(stock.occurrence)
        || [for (item in flat.occurrences) if (item.id == stock.occurrence) item].length != 1) {
        throw "Scene sheet stock needs one distinct dynamic occurrence";
      }
      seen.set(stock.occurrence, true);
      for (joint in flat.joints) {
        if (joint.parent == stock.occurrence || joint.child == stock.occurrence)
          throw "Scene sheet stock cannot be a joint member";
      }
      if (stock.graph == null || stock.initialAngles == null || !Math.isFinite(stock.maximumErrorMm)
        || stock.maximumErrorMm <= 0) {
        throw "Scene sheet stock needs a graph, actual angles and positive patch resolution";
      }
      SheetDefinitions.validateVersion(stock.graph);
      final bends = Map<Int, Bool>();
      for (entry in stock.initialAngles) {
        if (bends.exists(entry.bend) || !Math.isFinite(entry.angle) || Math.abs(entry.angle) > Math.PI
          || [for (bend in stock.graph.bends) if (bend.id == entry.bend) bend].length != 1) {
          throw "Scene sheet stock has a duplicate, unknown or invalid actual bend angle";
        }
        bends.set(entry.bend, true);
      }
    }
  }

  static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData,
      stocks:Array<SceneArtifactSheet>, binding:Null<SceneArtifactPressBending>):Void {
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    final assembly = data.assemblyDefinition;
    final flat = assembly == null ? null : AssemblyDefinitionFlattener.flattenView(assembly);
    final press = data.machineMotion?.pressBrake;
    final handlingTools = data.robotTools == null ? [] : [
      for (tool in data.robotTools)
        if (tool.controller == mission.controllerId && (tool.kind == "gripper" || tool.kind == "suction")) tool
    ];
    for (index in 0...mission.steps.length) {
      final step = mission.steps[index];
      final bend = bend(step);
      final regrip = regrip(step);
      if (bend != null && step.kind != "bend") fail('step $index has bend data on another step kind');
      if (regrip != null && step.kind != "regrip") fail('step $index has regrip data on another step kind');
      if (step.kind == "regrip") {
        if (regrip == null || stocks.length == 0) {
          fail('step $index needs a physical stock regrip definition');
        } else {
          if (!SceneArtifactValidator.frameExists(flat, regrip.toolFrame))
            fail('step $index names no mounted regrip datum');
          final selected = [for (tool in handlingTools) if (step.tool == null || tool.channel == step.tool) tool];
          if (selected.length != 1 || regrip.toolFrame.occurrence != selected[0].contact.occurrence)
            fail('step $index regrip datum must belong to one selected tool contact carrier');
          final named = [for (stock in stocks) if (stock.occurrence == regrip.stock) stock];
          if (named.length != 1) fail('step $index names no unique regrip stock');
          else SceneBending.validateRegrip(regrip, named[0]);
          final approach = regrip.approach;
          if (approach != null) {
            if (approach.length == 0 || approach.length > 64) fail('step $index needs a bounded regrip approach');
            for (waypoint in approach) {
              if (waypoint.pose != null || waypoint.joints == null)
                fail('step $index needs checked regrip joint waypoints');
              else SceneArtifactMissionValidator.validateJointTargets(mission, data, index, waypoint.joints);
            }
          }
        }
      }
      if (step.kind == "bend") {
        if (bend == null || stocks.length == 0 || press == null || binding == null) {
          fail('step $index needs physical stock and an installed press process binding');
        } else {
          final named = [for (stock in stocks) if (stock.occurrence == bend.stock) stock];
          if (named.length != 1) fail('step $index names no unique physical bend stock');
          else SceneBending.validateBend(bend, named[0], press.steps.length);
          final clampApproach = bend.clampApproach;
          if (clampApproach != null) {
            if (bend.clampRegrip == null) fail('step $index has a clamp approach without a material grip handoff');
            SceneArtifactMissionValidator.validateJointTargets(mission, data, index, clampApproach);
          }
        }
      }
    }
  }
}
