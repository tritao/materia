package materia.toolpath.foam;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.CabinetKind;
import materia.project.JsonWireNumbers;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.toolpath.machining.SceneMachining.SceneArtifactController;
import std.json.Json;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Executable program envelope for a wire-cutting process. */
@:wire typedef SceneWireProgram = {
  @:id(1) var source:String;
  @:id(2) var stocks:Array<String>;
  @:id(3) @:optional var target:Null<String>;
  @:id(4) @:optional var loop:Null<Bool>;
  @:id(5) @:optional var controller:Null<SceneArtifactController>;
  @:id(6) @:optional var controllerId:Null<String>;
}

/** Portable Mach3 four-axis job. Geometry, lengths and kerf are SI; temperature is Celsius.
 * Source coordinates are the two installed guides, ordered left X/Z then right X/Z.
 * The first wire defines those coordinates; all other wires share the tower motion.
 * Nominal rest length certifies springs at nominalCelsius. This is not a dynamic bow model.
 */
@:wire typedef SceneWireCutting = {
  @:id(1) var program:SceneWireProgram;
  @:id(2) var axes:Array<String>;
  @:id(3) var channelScope:String;
  @:id(4) var wires:Array<SceneCuttingWire>;
  @:id(5) var material:SceneWireMaterial;
  /** Independent foam heat-transfer calibration, distinct from the kerf law. */
  @:id(6) var heatTransfer:SceneWireHeatTransfer;
  @:id(7) var supply:SceneWireSupply;
  @:id(8) var mach3:SceneWireMach3;
  /** Whole-run full kerf bound, including cold retraction. */
  @:id(9) var maxKerf:Float;
  @:id(10) var tolerance:Float;
}

@:wire typedef SceneWireTower = {
  @:id(1) var plane:Float;
  @:id(2) var x0:Float;
  @:id(3) var z0:Float;
  /** Physical CAD guide seat used to observe actual simulated wire motion. */
  @:id(4) var mount:SceneArtifactPlace;
}

@:wire typedef SceneCuttingWire = {
  @:id(1) var id:String;
  /** Assembly occurrence holding this wire's tension spring. */
  @:id(2) var spring:String;
  @:id(3) var left:SceneWireTower;
  @:id(4) var right:SceneWireTower;
  @:id(5) var restLength:Float;
  @:id(6) var springStroke:Float;
  @:id(7) var diameter:Float;
  /** Lumped R(T), heat capacity J/K and free-air loss W/K. */
  @:id(8) var thermal:SceneWireThermal;
}

@:wire typedef SceneWireThermal = {
  @:id(1) var assumed:Bool;
  @:id(2) var resistance:Float;
  @:id(3) var coefficient:Float;
  @:id(4) var referenceCelsius:Float;
  @:id(5) var capacity:Float;
  @:id(6) var loss:Float;
}

/** Quasi-steady kerf law; assumed remains explicit until measured calibration. */
@:wire typedef SceneWireMaterial = {
  @:id(1) var name:String;
  @:id(2) var k0:Float;
  @:id(3) var k1:Float;
  @:id(4) var minKerf:Float;
  @:id(5) var maxKerf:Float;
  @:id(6) var assumed:Bool;
}

@:wire typedef SceneWireHeatTransfer = {
  /** W/(m K) of immersed wire, measured separately from supply watts. */
  @:id(1) var conductancePerLength:Float;
  @:id(2) var cuttingOnsetCelsius:Float;
  @:id(3) var assumed:Bool;
}

@:wire typedef SceneWireSupply = {
  /** Physical supply occurrence and process heater name within channelScope. */
  @:id(1) var mount:String;
  @:id(2) var heater:String;
  /** Virtual output slot; this is not a physical wire-temperature sensor. */
  @:id(3) var slot:Int;
  @:id(4) var maxVolts:Float;
  @:id(5) var ratedCurrent:Float;
  @:id(6) var nominalResistance:Float;
  @:id(7) var nominalCelsius:Float;
  @:id(8) var settlingSeconds:Float;
  @:id(9) var ambient:Float;
  @:id(10) var thermalAssumed:Bool;
  @:id(11) var transformerCapacity:Float;
  @:id(12) var transformerLoss:Float;
  @:id(13) var ratedRise:Float;
  @:id(14) var cutoutCelsius:Float;
}

/** Mach3 A/B/C letters are configured linear. S may map voltage or power;
 * G4 P uses the explicitly configured seconds or milliseconds convention.
 */
@:wire typedef SceneWireMach3 = {
  @:id(1) var axisLetters:Array<String>;
  /** G54 through G59, each four tower coordinates in metres. */
  @:id(2) var workOffsets:Array<Array<Float>>;
  @:id(3) var fullScaleS:Float;
  @:id(4) var fullScaleWatts:Float;
  @:id(5) var powerScale:String;
  @:id(6) var dwellPSeconds:Float;
  /** Configured CV distance tolerance, metres: how far G64 may leave a corner. Zero without constant velocity. */
  @:id(7) var cvTolerance:Float;
}

/** Typed wire codec and semantic validator for hot-wire scene jobs. */
class SceneWireCuttingCodec {
  public static function encode(job:SceneWireCutting):String return JsonWire.encode(job);

  public static function decode(encoded:String):SceneWireCutting {
    final source = JsonWireNumbers.preserveNumbers(encoded);
    final result:SceneWireCutting = switch JsonWire.decode<SceneWireCutting>(source) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final inputRoot = switch Json.parse(source) {
      case Ok(parsed): parsed.field("value");
      case Err(_): null;
    };
    final outputRoot = switch Json.parse(JsonWire.encode(result)) {
      case Ok(parsed): parsed.field("value");
      case Err(_): null;
    };
    if (inputRoot == null || outputRoot == null) throw "Scene wire-cutting payload missing wire value";
    function childField(map:Null<JsonValue>, name:String):Null<JsonValue> {
      final list = map?.asList();
      if (list == null) return null;
      for (entry in list) {
        final pair = entry.asList();
        if (pair == null || pair.length != 2) continue;
        final label = pair[0].asText();
        if (label != null && label.contains(":" + name)) return pair[1];
      }
      return null;
    }
    final canonicalSupply = childField(outputRoot, "supply");
    final rawSupply = childField(inputRoot, "supply");
    if (rawSupply != null && canonicalSupply != null)
      JsonWireNumbers.integerFields(rawSupply, canonicalSupply, ["slot"]);
    final canonicalProgram = childField(outputRoot, "program");
    final rawProgram = childField(inputRoot, "program");
    final canonicalController = childField(canonicalProgram, "controller");
    final rawController = childField(rawProgram, "controller");
    if (rawController != null && canonicalController != null)
      JsonWireNumbers.integerFields(rawController, canonicalController, ["stepTickHz"]);
    return result;
  }

  public static function validate(job:SceneWireCutting, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact wire-cutting job $detail';
    function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
    final assembly = data.assemblyDefinition;
    if (assembly == null) throw "Scene artifact wire-cutting job needs the cutter's assembly";
    final definition = AssemblyDefinitionFlattener.flattenView(assembly);
    final occurrences = Map<String, Bool>();
    final parts = Map<String, Bool>();
    final joints = Map<String, AssemblyJointType>();
    for (item in definition.occurrences) occurrences.set(item.id, true);
    final seats = Map<String, Array<String>>();
    for (item in definition.occurrences) {
      for (component in definition.definitions) {
        if (component.id == item.definition)
          seats.set(item.id, [for (connector in component.connectors) connector.name]);
      }
    }
    for (part in data.parts) parts.set(part.id, true);
    for (joint in definition.joints) joints.set(joint.id, joint.type);

    final program = job.program;
    if (program.source == "" || program.stocks.length == 0) fail("needs source and stock");
    final seenStocks = Map<String, Bool>();
    for (stock in program.stocks) {
      if (!occurrences.exists(stock)) fail('stock "$stock" is not an occurrence');
      if (seenStocks.exists(stock)) fail('stock "$stock" is listed more than once');
      seenStocks.set(stock, true);
    }
    final target = program.target;
    if (target != null && !parts.exists(target)) fail('target "$target" is not one of its parts');
    final controller = program.controller;
    if (controller == null || controller.stepTickHz < 1) fail("needs the controller's step rate");

    if (job.axes.length != 4) fail("needs four tower axes");
    for (i in 0...4) {
      if (joints.get(job.axes[i]) != AssemblyJointType.Prismatic || job.axes.indexOf(job.axes[i]) != i)
        fail("needs four distinct prismatic tower axes");
    }
    final couplings = definition.couplings;
    if (couplings != null) {
      for (coupling in couplings) {
        if (job.axes.contains(coupling.target)) fail("cannot command a coupled follower as a tower axis");
      }
    }
    if (job.channelScope != "") {
      for (part in job.channelScope.split("/")) {
        if (part == "" || part.trim() != part || part == "." || part == "..")
          fail("has an invalid process-channel scope");
      }
    }
    if (!positive(job.maxKerf) || !positive(job.tolerance)) fail("needs a positive kerf bound and tolerance");

    final material = job.material;
    if (material.name == "" || !Math.isFinite(material.k0) || material.k0 < 0 || !positive(material.k1)
      || !positive(material.minKerf) || !positive(material.maxKerf) || material.maxKerf <= material.minKerf
      || material.maxKerf > job.maxKerf) {
      fail("has invalid material coefficients or kerf bounds");
    }

    final supply = job.supply;
    if (!occurrences.exists(supply.mount) || supply.heater == "" || supply.slot < 0 || supply.slot > 7)
      fail("has an invalid supply occurrence, heater or output slot");
    for (value in [
      supply.maxVolts,
      supply.ratedCurrent,
      supply.nominalResistance,
      supply.transformerCapacity,
      supply.transformerLoss,
      supply.ratedRise
    ]) {
      if (!positive(value)) fail("has a nonpositive supply rating or thermal property");
    }
    for (value in [supply.nominalCelsius, supply.ambient, supply.cutoutCelsius, supply.settlingSeconds]) {
      if (!Math.isFinite(value)) fail("has a nonfinite supply temperature or settling time");
    }
    if (supply.cutoutCelsius <= supply.ambient || supply.settlingSeconds < 0)
      fail("has an invalid cutout or settling time");

    final transfer = job.heatTransfer;
    if (!positive(transfer.conductancePerLength) || !Math.isFinite(transfer.cuttingOnsetCelsius)
      || transfer.cuttingOnsetCelsius <= supply.ambient) {
      fail("needs an explicit foam heat-transfer model with onset above ambient");
    }

    if (job.wires.length == 0 || job.wires.length > 64) fail("needs a bounded installed wire set");
    final ids = Map<String, Bool>();
    final springs = Map<String, Bool>();
    final first = job.wires[0];
    for (wire in job.wires) {
      if (wire.id == "" || ids.exists(wire.id) || !occurrences.exists(wire.spring) || springs.exists(wire.spring))
        fail("has a missing or repeated wire or spring");
      ids.set(wire.id, true);
      springs.set(wire.spring, true);
      for (tower in [wire.left, wire.right]) {
        final mount = tower.mount;
        final connectors = seats.get(mount.occurrence);
        if (connectors == null || !connectors.contains(mount.connector))
          fail("needs an existing CAD seat for each physical wire guide");
      }
      for (value in [wire.left.plane, wire.left.x0, wire.left.z0, wire.right.plane, wire.right.x0, wire.right.z0]) {
        if (!Math.isFinite(value)) fail("has a nonfinite guide origin");
      }
      if (wire.left.plane >= wire.right.plane || wire.left.plane != first.left.plane
        || wire.right.plane != first.right.plane) {
        fail("needs common ordered guide planes");
      }
      if (Math.abs((wire.left.x0 - first.left.x0) - (wire.right.x0 - first.right.x0)) > 1e-9
        || Math.abs((wire.left.z0 - first.left.z0) - (wire.right.z0 - first.right.z0)) > 1e-9) {
        fail("needs parallel installed wire offsets");
      }
      if (!positive(wire.restLength) || !positive(wire.springStroke) || !positive(wire.diameter)
        || wire.diameter > job.maxKerf || wire.diameter > material.maxKerf) {
        fail("has invalid wire length, spring stroke or diameter");
      }
      final thermal = wire.thermal;
      if (!positive(thermal.resistance) || !positive(thermal.capacity) || !positive(thermal.loss)
        || !Math.isFinite(thermal.coefficient) || thermal.coefficient < 0 || !Math.isFinite(thermal.referenceCelsius)) {
        fail("has an invalid wire thermal model");
      }
      final ambientOhms = thermal.resistance * (1 + thermal.coefficient * (supply.ambient - thermal.referenceCelsius));
      final nominalOhms = thermal.resistance
        * (1 + thermal.coefficient * (supply.nominalCelsius - thermal.referenceCelsius));
      if (!positive(ambientOhms) || !positive(nominalOhms)
        || Math.abs(nominalOhms - supply.nominalResistance) > 1e-9 * supply.nominalResistance) {
        fail("wire R(T) disagrees with the nominal power binding");
      }
    }

    final mach3 = job.mach3;
    if (mach3.axisLetters.length != 4 || !positive(mach3.fullScaleS) || !positive(mach3.fullScaleWatts)
      || (mach3.powerScale != "voltage" && mach3.powerScale != "power")
      || (mach3.dwellPSeconds != 1 && mach3.dwellPSeconds != 0.001) || !Math.isFinite(mach3.cvTolerance)
      || mach3.cvTolerance < 0) {
      fail("needs explicit Mach3 axis, S, dwell and constant velocity conventions");
    }
    if (mach3.workOffsets.length != 6) fail("needs explicit G54 through G59 offsets");
    for (offset in mach3.workOffsets) {
      if (offset.length != 4) fail("needs four tower coordinates per work offset");
      for (value in offset) {
        if (!Math.isFinite(value)) fail("has a nonfinite work offset");
      }
    }
    final letters = Map<String, Bool>();
    for (letter in mach3.axisLetters) {
      if (letter.byteLength() != 1 || !"XYZABCUVW".contains(letter)) fail("has an invalid linear axis letter");
      final canonical = switch letter {
        case "U": "A";
        case "V": "B";
        case "W": "C";
        case _: letter;
      };
      if (letters.exists(canonical)) fail("has aliased Mach3 axis letters");
      letters.set(canonical, true);
    }
    final fullScaleVolts = Math.sqrt(mach3.fullScaleWatts * supply.nominalResistance);
    if (!Math.isFinite(fullScaleVolts) || fullScaleVolts > supply.maxVolts * (1 + 1e-12))
      fail("S mapping exceeds the supply voltage");

    final owner = program.controllerId;
    final controllers = data.controllers;
    if (owner != null) {
      if (controllers == null
        || [for (cabinet in controllers) if (cabinet.id == owner && cabinet.kind == CabinetKind.Cnc) cabinet].length
        != 1) {
        throw "Scene artifact wire-cutting job names an absent CNC controller";
      }
      for (cabinet in controllers) {
        if (cabinet.id == owner) {
          for (axis in job.axes) {
            if (!cabinet.joints.contains(axis)) fail("uses a tower axis owned by another controller");
          }
        }
      }
    } else if (controllers != null) fail("needs its named CNC controller in a cell");
  }
}
