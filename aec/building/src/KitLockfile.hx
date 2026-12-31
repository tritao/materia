package materia.building;

import materia.cad.authoring.CadPartFormatProvider;
import materia.arch.AecComponentRegistry;
import materia.arch.BuildingMepInput.CircuitInput;
import materia.arch.BuildingMepInput.ServiceBoxInput;
import materia.arch.BuildingMepInput.ServicePointInput;
import materia.arch.ElectricalCabinetBlueprint;
import materia.arch.HvacUnitBlueprint;
import materia.arch.OpeningBlueprint;
import materia.arch.Plan;
import materia.arch.SanitaryFixtureBlueprint;
import materia.arch.ServiceFrameBlueprint;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout;
import materia.bim.core.FootprintPart;
import materia.bim.core.Space;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Classification of one AEC kit component entry when verifying against a `.lock.hxon` lockfile. */
enum KitLockStatus implements Equatable {
  Clean;
  Drifted;
  Missing;
  Added;
  VersionMismatch;
  AssetMismatch;
  Unresolved;
}

/** One evaluated AEC blueprint pinned by occurrence/physical ID. */
struct KitBlueprintPin {
  public final id:String;
  public final blueprint:Blueprint;
  public final sourceKind:ComponentSourceKind = Code;
  public final alias:String = "";
}

/** Structured per-entry verification status with exact old vs new versions and hashes. */
struct KitLockEntryStatus {
  public final status:KitLockStatus;
  public final id:String;
  public final componentId:String;
  public final lockedVersion:Null<String>;
  public final actualVersion:Null<String>;
  public final lockedHash:Null<String>;
  public final actualHash:Null<String>;
  public final message:String;
}

/** Result of verifying an AEC kit or assembly against a `.lock.hxon` lockfile. */
class KitLockReport {
  public final clean:Bool;
  public final entries:ReadonlyArray<KitLockEntryStatus>;

  public function new(public final lockfile:LockfileData, entries:Array<KitLockEntryStatus>) {
    this.entries = entries;
    var ok = true;
    for (entry in entries) {
      if (entry.status != Clean) {
        ok = false;
        break;
      }
    }
    clean = ok;
  }

  public function byStatus(status:KitLockStatus):Array<KitLockEntryStatus>
    return [for (e in entries) if (e.status == status) e];

  public function cleanEntries():Array<KitLockEntryStatus> return byStatus(Clean);
  public function drifted():Array<KitLockEntryStatus> return byStatus(Drifted);
  public function missing():Array<KitLockEntryStatus> return byStatus(Missing);
  public function added():Array<KitLockEntryStatus> return byStatus(Added);

  /** Renders a deterministic human-readable report with exact old vs new blueprint hashes. */
  public function report():String {
    final out = StringBuilder();
    if (clean) {
      out.append('Lockfile clean: ${entries.length} pinned component(s) verified.\n');
    } else {
      final issues = entries.filter(e -> e.status != Clean);
      out.append('Lockfile verification failed: ${issues.length} issue(s) across ${entries.length} component(s).\n');
    }
    for (entry in entries) {
      final tag = switch entry.status {
        case Clean: "CLEAN";
        case Drifted: "DRIFTED";
        case Missing: "MISSING";
        case Added: "ADDED";
        case VersionMismatch: "VERSION";
        case AssetMismatch: "ASSET";
        case Unresolved: "UNRESOLVED";
      };
      out.append('  [$tag] ${entry.id} (${entry.componentId}): ${entry.message}\n');
      if (entry.status != Clean && (entry.lockedHash != null || entry.actualHash != null)) {
        out.append('    locked=${entry.lockedHash ?? "-"} actual=${entry.actualHash ?? "-"}\n');
      }
    }
    return out.toString();
  }
}

/** Result of upgrading an AEC kit lockfile to match live evaluated blueprints. */
struct KitUpgradeResult {
  public final lockSource:String;
  public final updatedIds:ReadonlyArray<String>;
  public final addedIds:ReadonlyArray<String>;
  public final removedIds:ReadonlyArray<String>;
  public final unchangedIds:ReadonlyArray<String>;
}

/**
 * AEC kit pinning, blueprint-hash drift detection, and upgrade workflow built directly on
 * `materia.project.authoring.ComponentLockfile` and `materia.component.BlueprintHash`.
 */
class KitLockfile {
  /** Register all standard AEC and cabinetry component descriptors into `registry` (idempotent). */
  public static function registerDefaultBlueprints(registry:ComponentRegistry,
      ?domains:BuildingDomains):Result<Void, String> {
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    final cabinet = domains?.millwork?.kitchenCabinetBlueprint();
    if (cabinet != null && !registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    return Ok();
  }

  /** Fresh scoped registry populated with all standard AEC and cabinetry component descriptors. */
  public static function defaultRegistry(?domains:BuildingDomains):ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    if (registerDefaultBlueprints(registry, domains) is Err(error)) {
      throw Exception('Failed to register default AEC blueprints: $error');
    }
    return registry;
  }

  /**
   * Evaluates every modelled AEC component in `plan` through `registry` as deterministic
   * `KitBlueprintPin`s: windows, doors, electrical/ITED cabinets, HVAC indoor/outdoor units,
   * sanitary fixtures, kitchen cabinets, prefabricated water service frames, and explicit
   * ADR-006 `plan.components` entries authored via `use`/`component` blocks.
   */
  public static function pinsFromPlan(plan:Plan, ?registry:ComponentRegistry,
      ?domains:BuildingDomains):Result<Array<KitBlueprintPin>, String> {
    final reg = registry ?? defaultRegistry(domains);
    final pins:Array<KitBlueprintPin> = [];
    final seenPinIds = Map<String, Bool>();

    final wallDepthById = Map<String, Float>();
    final storeyElevationById = Map<String, Int>();
    for (storey in plan.building.storeys) {
      storeyElevationById.set(storey.id, storey.elevation);
      for (wall in storey.walls) wallDepthById.set(wall.id, wall.assembly.thickness);
    }

    function addPin(pin:KitBlueprintPin):Void {
      if (seenPinIds.exists(pin.id)) return;
      seenPinIds.set(pin.id, true);
      pins.push(pin);
    }

    function buildPin(pinId:String, componentId:String, inputs:Map<String, Value>,
        host:Map<String, Value>):Result<KitBlueprintPin, String> {
      final desc = try reg.resolve(componentId);
      final bp = try desc.build(inputs, host);
      if (bp.hasErrors()) {
        final msg = [for (f in bp.findings) if (f.severity == Error) f.message].join("; ");
        return Err('Component $pinId ($componentId) failed blueprint validation: $msg');
      }
      return Ok(KitBlueprintPin(pinId, bp, desc.sourceKind, componentId));
    }

    // 1. Windows & doors hosted on walls and polygon room edges.
    for (storey in plan.building.storeys) {
      for (wall in storey.walls) {
        final wallFace = wall.face.trim() != "" ? wall.face : null;
        for (opening in wall.openings) {
          if (opening.kind != "window" && opening.kind != "door") continue;
          final compId = try OpeningBlueprint.componentId(opening);
          final inputs = try OpeningBlueprint.inputsFor(opening);
          final host = OpeningBlueprint.hostFor(wall.assembly.thickness, wall.length, storey.clearHeight, wallFace);
          addPin(try buildPin('${storey.id}/${wall.id}/${opening.id}', compId, inputs, host));
        }
      }
      for (polygon in storey.polygons) {
        for (part in polygon.parts) {
          if (part.floor) continue;
          for (opening in part.openings) {
            if (opening.kind != "window" && opening.kind != "door") continue;
            final compId = try OpeningBlueprint.componentId(opening);
            final inputs = try OpeningBlueprint.inputsFor(opening);
            final host = OpeningBlueprint.hostFor(part.depth, part.length(), storey.clearHeight);
            addPin(try buildPin('${storey.id}/${part.id}/${opening.id}', compId, inputs, host));
          }
        }
      }
    }

    // Collect top-level, wall-owned, and room-owned service inputs once.
    final input = plan.binding.value;
    final allServiceBoxes:Array<ServiceBoxInput> = [for (sb in input.serviceBox) sb];
    final allServicePoints:Array<ServicePointInput> = [for (sp in input.servicePoint) sp];
    for (w in input.wall) {
      for (sb in w.serviceBox) allServiceBoxes.push(sb);
      for (sp in w.servicePoint) allServicePoints.push(sp);
    }
    for (l in input.level) {
      for (s in l.space) {
        for (sb in s.serviceBox) allServiceBoxes.push(sb);
        for (sp in s.servicePoint) allServicePoints.push(sp);
      }
    }

    // 2. Electrical distribution boards & ITED ATI telecom cabinets from serviceBox blocks.
    if (plan.building.serviceBoxes.length > 0) {
      final boxInputsById = Map<String, ServiceBoxInput>();
      for (sb in allServiceBoxes) boxInputsById.set(try Plan.identity(sb.header), sb);
      var telecomOutlets = 0;
      for (sp in allServicePoints) {
        if (sp.device == "outlet" || sp.device == "main-outlet") telecomOutlets++;
      }
      final circuitCount = input.circuit.length;

      for (box in plan.building.serviceBoxes) {
        final raw = boxInputsById.get(box.id);
        final rawWidth = raw != null ? (try Plan.mm(raw.width, box.id, true)) * 1.0
          : Math.max(box.width, box.depth) * 1.0;
        final rawDepth = raw != null ? (try Plan.mm(raw.depth, box.id, true)) * 1.0
          : Math.min(box.width, box.depth) * 1.0;
        final rawHeight = raw != null ? (try Plan.mm(raw.height, box.id, true)) * 1.0 : box.height * 1.0;
        final isDistribution = box.spaces > 0;
        final circuits = if (isDistribution)(if (circuitCount > 0) clampInt(circuitCount, 1,
          72) else clampInt(Math.floor(box.spaces / 2), 1, 72)) else 0;
        final outlets = isDistribution ? 0 : clampInt(telecomOutlets, 0, 48);
        final inputs:Map<String, Value> = [
          "kind" => Text(isDistribution ? "distribution" : "ited_ati"),
          "width" => Number(clampFloat(rawWidth, 200.0, 900.0), "length"),
          "height" => Number(clampFloat(rawHeight, 250.0, 1200.0), "length"),
          "depth" => Number(clampFloat(rawDepth, 80.0, 300.0), "length"),
          "recessed" => Boolean(true),
          "circuits" => Number(circuits, ""),
          "outlets" => Number(outlets, "")
        ];
        final rawWall = raw?.wall;
        final wallDepth = rawWall != null ? wallDepthById.get(rawWall) : null;
        final host = wallDepth != null ? ElectricalCabinetBlueprint.host(wallDepth) : Map<String, Value>();
        addPin(try buildPin('${box.level}/service_box/${box.id}', ElectricalCabinetBlueprint.ID, inputs, host));
      }
    }

    // 3. HVAC indoor split units & outdoor condensers from coordinated service points.
    if (allServicePoints.length > 0) {
      final routes = try ServiceLayout.routes(plan, plan.framing ?? domains?.framing);
      final circuitsByCode = Map<String, CircuitInput>();
      for (c in input.circuit) circuitsByCode.set(c.code, c);
      final spInputById = Map<String, ServicePointInput>();
      for (sp in allServicePoints) spInputById.set(try Plan.identity(sp.header), sp);

      for (pt in routes.points) {
        final outdoor = pt.device == "outdoor-unit";
        final indoor = pt.device == "indoor-unit" || (pt.device == "appliance" && isHvacAppliance(pt, circuitsByCode));
        if (!outdoor && !indoor) continue;
        final elev = storeyElevationById.get(pt.level) ?? 0;
        final mountingHeight = clampFloat(pt.z - elev, 0.0, 3200.0);
        final capacityBtu = isLivingAreaLabel(pt.label) ? 12000 : 9000;
        final inputs:Map<String, Value> = [
          "kind" => Text(outdoor ? "outdoor" : "indoor"),
          "capacityBtu" => Number(capacityBtu, ""),
          "width" => Number(if (outdoor) 820.0 else if (capacityBtu >= 12000) 850.0 else 800.0, "length"),
          "height" => Number(outdoor ? 600.0 : 295.0, "length"),
          "depth" => Number(outdoor ? 330.0 : 215.0, "length"),
          "mountingHeight" => Number(mountingHeight, "length"),
          "finish" => Text(outdoor ? "galvanized" : "white")
        ];
        final rawSp = spInputById.get(pt.id);
        final wallId = rawSp?.wall;
        final wallDepth = wallId != null ? wallDepthById.get(wallId) : null;
        final host = wallDepth != null ? HvacUnitBlueprint.host(wallDepth) : Map<String, Value>();
        addPin(try buildPin('${pt.level}/hvac/${pt.id}', HvacUnitBlueprint.ID, inputs, host));
      }
    }

    // 4. Sanitary fixtures & modular kitchen cabinets from space furniture roles.
    final cabinet = domains?.millwork?.kitchenCabinetBlueprint();
    for (storey in plan.building.storeys) {
      for (space in storey.spaces) {
        for (item in space.furniture) {
          final role = item.role.trim().toLowerCase().replace("-", "_");
          if (role == "") continue;
          final sanitary = sanitaryFixtureSpec(role);
          if (sanitary != null) {
            final inputs:Map<String, Value> = [
              "kind" => Text(sanitary.kind),
              "width" => Number(clampFloat(item.bounds.width * 1.0, 250.0, 1800.0), "length"),
              "depth" => Number(clampFloat(item.bounds.depth * 1.0, 80.0, 1200.0), "length"),
              "height" => Number(sanitary.height, "length"),
              "mountingHeight" => Number(sanitary.mountingHeight, "length"),
              "finish" => Text(sanitary.finish)
            ];
            addPin(try buildPin('${storey.id}/${space.id}/${item.bounds.id}', SanitaryFixtureBlueprint.ID, inputs,
              Map()));
            continue;
          }
          final cabKind = kitchenCabinetKind(role);
          if (cabKind != null && cabinet != null) {
            final isWall = cabKind == "wall_unit";
            final isTall = cabKind == "tall";
            final minWidth = if (cabKind == "hob_base") 600.0 else if (cabKind == "sink_base") 450.0 else 300.0;
            final inputs:Map<String, Value> = [
              "kind" => Text(cabKind),
              "width" => Number(clampFloat(item.bounds.width * 1.0, minWidth, 1200.0), "length"),
              "depth" => Number(clampFloat(item.bounds.depth * 1.0, isWall ? 280.0 : 500.0, isWall ? 420.0 : 700.0),
                "length"),
              "height" => Number(isTall ? 2100.0 : 720.0, "length"),
              "plinthHeight" => Number(isWall ? 0.0 : 150.0, "length"),
              "doorStyle" => Text("slab"),
              "facing" => Text(cabinetFacing(space, item.bounds))
            ];
            addPin(try buildPin('${storey.id}/${space.id}/${item.bounds.id}', cabinet.id, inputs,
              Map()));
          }
        }
      }
    }

    // 5. Prefabricated wet-wall service frames from serviceFrame blocks.
    for (frame in plan.building.serviceFrames) {
      final layout = serviceFrameLayout(frame.label);
      final rawWidth = frame.run() * 1.0;
      final includeShower = layout == "bathroom" && rawWidth >= 2340.0;
      final minWidth = switch layout {
        case "kitchen_laundry": 2380.0;
        case "utility": 2180.0;
        default: includeShower ? 2340.0 : 1440.0;
      };
      final inputs:Map<String, Value> = [
        "layout" => Text(layout),
        "width" => Number(clampFloat(Math.max(rawWidth, minWidth), 1200.0, 4800.0), "length"),
        "depth" => Number(clampFloat(frame.reach() * 1.0, 120.0, 350.0), "length"),
        "height" => Number(clampFloat(frame.height * 1.0, 1200.0, 3000.0), "length"),
        "steelProfile" => Text(mapServiceFrameProfile(frame.profile)),
        "pipeSystem" => Text("PEX20"),
        "includeShower" => Boolean(includeShower)
      ];
      addPin(try buildPin('${frame.level}/service_frame/${frame.id}', ServiceFrameBlueprint.ID, inputs, Map()));
    }

    // 6. Explicit ADR-006 components authored via `use`/`component` blocks.
    if (plan.components.length > 0) {
      final useVersionById = Map<String, Null<String>>();
      for (u in input.use) useVersionById.set(try Plan.identity(u.header), u.version);

      for (placed in plan.components) {
        final scope = (placed.levelId != null && placed.levelId.trim() != "") ? placed.levelId.trim() : "building";
        final pinId = '$scope/component/${placed.id}';
        if (seenPinIds.exists(pinId)) continue;

        final pin = if (registry != null) {
          final pinnedVersion = useVersionById.get(placed.useId);
          final desc = try reg.resolve(placed.componentId, pinnedVersion);
          final bp = try desc.build(placed.inputs, placed.hostInputs);
          if (bp.hasErrors()) {
            final msg = [for (f in bp.findings) if (f.severity == Error) f.message].join("; ");
            return Err('Component $pinId (${placed.componentId}) failed blueprint validation: $msg');
          }
          KitBlueprintPin(pinId, bp, desc.sourceKind, placed.componentId);
        } else {
          if (placed.blueprint.hasErrors()) {
            final msg = [for (f in placed.blueprint.findings) if (f.severity == Error) f.message].join("; ");
            return Err('Component $pinId (${placed.componentId}) failed blueprint validation: $msg');
          }
          final sourceKind = switch reg.resolve(placed.componentId, placed.version) {
            case Ok(desc): desc.sourceKind;
            case Err(_): switch placed.blueprint.body {
                case SubAssembly(_): ComponentSourceKind.Assembly;
                default: placed.blueprint.assets.length > 0
                  ? ComponentSourceKind.PinnedAsset : ComponentSourceKind.Code;
              };
          };
          KitBlueprintPin(pinId, placed.blueprint, sourceKind, placed.componentId);
        };
        addPin(pin);
      }
    }

    pins.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return Ok(pins);
  }

  static function clampFloat(v:Float, lo:Float, hi:Float):Float return if (v < lo) lo else if (v > hi) hi else v;

  static function clampInt(v:Int, lo:Int, hi:Int):Int return if (v < lo) lo else if (v > hi) hi else v;

  static function isHvacLabel(text:String):Bool {
    final s = text.trim().toLowerCase();
    return s.contains("air conditioning") || s.contains("air-conditioning") || s.contains("air conditioner")
      || s.contains("hvac") || s.contains("split") || s.contains("heat pump");
  }

  static function isHvacAppliance(pt:ServicePoint, circuits:Map<String, CircuitInput>):Bool {
    if (isHvacLabel(pt.label)) return true;
    final circuit = circuits.get(pt.circuit);
    if (circuit == null) return false;
    return circuit.type == "air-conditioning" || isHvacLabel(circuit.header.labels[0]);
  }

  static function isLivingAreaLabel(text:String):Bool {
    final s = text.trim().toLowerCase();
    return s.contains("living") || s.contains("lounge") || s.contains("sala");
  }

  static function sanitaryFixtureSpec(role:String):Null<{kind:String, height:Float, mountingHeight:Float,
    finish:String}>
    return switch role {
      case "wc": {kind: "wc", height: 420.0, mountingHeight: 0.0, finish: "white_ceramic"};
      case "basin": {kind: "basin", height: 850.0, mountingHeight: 0.0, finish: "white_ceramic"};
      case "shower": {kind: "shower", height: 2100.0, mountingHeight: 0.0, finish: "matte_white"};
      case "towel_heater": {kind: "towel_heater", height: 1200.0, mountingHeight: 600.0, finish: "brushed_steel"};
      case "washer": {kind: "washer", height: 850.0, mountingHeight: 0.0, finish: "matte_white"};
      case "water_heater": {kind: "water_heater", height: 1200.0, mountingHeight: 400.0, finish: "matte_white"};
      default: null;
    };

  static function kitchenCabinetKind(role:String):Null<String> return switch role {
    case "sink", "sink_base": "sink_base";
    case "hob", "hob_base": "hob_base";
    case "pantry", "tall": "tall";
    case "wall_unit": "wall_unit";
    case "storage", "corner", "base": "base";
    default: null;
  };

  static function cabinetFacing(space:Space, bounds:FootprintPart):String {
    final distNorth = Math.abs(space.north() - bounds.north());
    final distSouth = Math.abs(bounds.y - space.y);
    final distWest = Math.abs(bounds.x - space.x);
    final distEast = Math.abs(space.east() - bounds.east());
    var best = distNorth;
    var facing = "south";
    if (distSouth < best) {
      best = distSouth;
      facing = "north";
    }
    if (distWest < best) {
      best = distWest;
      facing = "east";
    }
    if (distEast < best) {
      facing = "west";
    }
    return facing;
  }

  static function serviceFrameLayout(label:String):String {
    final s = label.trim().toLowerCase();
    if (s.contains("kitchen")) return "kitchen_laundry";
    if (s.contains("laundry") || s.contains("utility")) return "utility";
    return "bathroom";
  }

  static function mapServiceFrameProfile(profile:String):String {
    final trimmed = profile.trim();
    if (trimmed == "RHS40x40x2" || trimmed == "RHS50x50x2" || trimmed == "C100x45x1.5") return trimmed;
    final upper = trimmed.toUpperCase();
    if (upper.startsWith("C")) return "C100x45x1.5";
    if (upper.contains("50")) return "RHS50x50x2";
    return "RHS40x40x2";
  }

  /** Captures a canonical `.lock.hxon` directly from an evaluated ADR-006 `ComponentAssembly`. */
  public static function captureAssembly(assembly:EvaluatedAssembly):Result<String, String>
    return ComponentLockfile.capture(assembly);

  /** Captures a canonical `.lock.hxon` for all pinned AEC blueprint occurrences in `plan`. */
  public static function capturePlan(plan:Plan, ?registry:ComponentRegistry,
      ?domains:BuildingDomains):Result<String, String> {
    final reg = registry ?? defaultRegistry(domains);
    final pins = try pinsFromPlan(plan, registry, domains);
    return captureBlueprints(pins, reg);
  }

  /**
   * Deterministically serializes a canonical `.lock.hxon` pinning component packages (ID, version,
   * sourceKind, optional PinnedAsset SHA-256) and every evaluated blueprint's `BlueprintHash` digest.
   * Round-trip validated against `ComponentLockfile.parse`.
   */
  public static function captureBlueprints(pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<String, String> {
    final seenIds = Map<String, Bool>();
    final packages = Map<String, {
      alias:String,
      componentId:String,
      version:String,
      sourceKind:ComponentSourceKind,
      assetSha256:Null<String>
    }>();

    final sorted = pins.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.id, b.id));

    for (pin in sorted) {
      if (pin.id.trim() == "") return Err("Cannot capture lockfile: empty component occurrence id");
      if (seenIds.exists(pin.id)) return Err('Cannot capture lockfile: duplicate occurrence id "${pin.id}"');
      seenIds.set(pin.id, true);
      final bp = pin.blueprint;
      if (bp.hasErrors())
        return Err('Cannot capture lockfile: blueprint "${pin.id}" (${bp.componentId}) has errors');

      var sourceKind = pin.sourceKind;
      if (registry != null) {
        final resolved = try registry.resolve(bp.componentId, bp.version);
        sourceKind = resolved.sourceKind;
      }

      final assetSha = ComponentLockfile.blueprintAssetSha256(bp);
      if (assetSha != null && assetSha.trim() == "") {
        return Err('Cannot capture lockfile: PinnedAsset "${pin.id}" has empty sha256');
      }

      final pkgAlias = pin.alias.trim() != "" ? pin.alias.trim() : bp.componentId;
      final existing = packages.get(pkgAlias);
      if (existing != null) {
        if (existing.componentId != bp.componentId || existing.version != bp.version)
          return Err('Cannot capture lockfile: conflicting package versions for "$pkgAlias"');
        if (existing.assetSha256 != null && assetSha != null && existing.assetSha256 != assetSha)
          return Err('Cannot capture lockfile: conflicting PinnedAsset SHA-256 for "$pkgAlias"');
        if (existing.assetSha256 == null && assetSha != null) {
          packages.set(pkgAlias, {
            alias: pkgAlias,
            componentId: existing.componentId,
            version: existing.version,
            sourceKind: existing.sourceKind,
            assetSha256: assetSha
          });
        }
      } else {
        packages.set(pkgAlias, {
          alias: pkgAlias,
          componentId: bp.componentId,
          version: bp.version,
          sourceKind: sourceKind,
          assetSha256: assetSha
        });
      }
    }

    final pkgList = [for (p in packages) p];
    pkgList.sort((a, b) -> {
      final cmp = std.Comparison.compare(a.componentId, b.componentId);
      return cmp != 0 ? cmp : std.Comparison.compare(a.alias, b.alias);
    });

    final out = StringBuilder();
    out.append("lockfile {\n");
    out.append('  version = ${ComponentLockfile.FORMAT_VERSION}\n');

    for (pkg in pkgList) {
      out.append('\n  package ${Json.print(Text(pkg.alias))} {\n');
      out.append('    component = ${Json.print(Text(pkg.componentId))}\n');
      out.append('    version = ${Json.print(Text(pkg.version))}\n');
      out.append('    sourceKind = ${Json.print(Text(ComponentLockfile.formatSourceKind(pkg.sourceKind)))}\n');
      if (pkg.assetSha256 != null) out.append('    assetSha256 = ${Json.print(Text(pkg.assetSha256))}\n');
      out.append('  }\n');
    }

    for (pin in sorted) {
      final bp = pin.blueprint;
      final hash = bp.hash();
      out.append('\n  occurrence ${Json.print(Text(pin.id))} {\n');
      out.append('    component = ${Json.print(Text(bp.componentId))}\n');
      out.append('    version = ${Json.print(Text(bp.version))}\n');
      out.append('    blueprintSha256 = ${Json.print(Text(hash))}\n');
      out.append('  }\n');
    }

    out.append("}\n");
    final text = out.toString();
    _ = try ComponentLockfile.parse(text);
    return Ok(text);
  }

  /**
   * Verifies a `.lock.hxon` lockfile against evaluated blueprints and optional live `ComponentRegistry`,
   * reporting clean, drifted, missing, added, version-mismatched, asset-mismatched, and unresolved entries
   * with exact old vs new blueprint hashes.
   */
  public static function verify(lockSource:String, pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<KitLockReport, String> {
    final lock = try ComponentLockfile.parse(lockSource);
    final entries:Array<KitLockEntryStatus> = [];
    final seen = Map<String, Bool>();

    final sorted = pins.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.id, b.id));

    for (pin in sorted) {
      if (seen.exists(pin.id)) return Err('Duplicate occurrence id "${pin.id}" in verification input');
      seen.set(pin.id, true);

      final bp = pin.blueprint;
      final actualHash = bp.hash();
      final lockedOcc = lock.occurrence(pin.id);

      if (registry != null && !registry.has(bp.componentId, bp.version)) {
        entries.push(KitLockEntryStatus(Unresolved, pin.id, bp.componentId, lockedOcc?.version, bp.version,
          lockedOcc?.blueprintSha256, actualHash,
          'Component "${bp.componentId}@${bp.version}" is not registered in live registry'));
        continue;
      }

      if (lockedOcc == null) {
        entries.push(KitLockEntryStatus(Added, pin.id, bp.componentId, null, bp.version, null, actualHash,
          'Component occurrence "${pin.id}" (${bp.componentId}@${bp.version}) is not pinned in lockfile'));
        continue;
      }

      if (bp.componentId != lockedOcc.componentId || bp.version != lockedOcc.version) {
        entries.push(KitLockEntryStatus(VersionMismatch, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash,
          'Version mismatch: locked "${lockedOcc.componentId}@${lockedOcc.version}", live "${bp.componentId}@${bp.version}"'));
        continue;
      }

      final alias = pin.alias.trim() != "" ? pin.alias.trim() : bp.componentId;
      final lockedPkg = lock.packageForUse(alias, bp.componentId);
      final assetSha = ComponentLockfile.blueprintAssetSha256(bp);
      if (lockedPkg != null && lockedPkg.assetSha256 != null && assetSha != null
        && lockedPkg.assetSha256 != assetSha) {
        entries.push(KitLockEntryStatus(AssetMismatch, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash,
          'PinnedAsset SHA-256 mismatch: locked "${lockedPkg.assetSha256}", live "$assetSha"'));
        continue;
      }

      if (actualHash != lockedOcc.blueprintSha256) {
        entries.push(KitLockEntryStatus(Drifted, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash, 'Blueprint hash drifted at same version ${bp.version}'));
        continue;
      }

      entries.push(KitLockEntryStatus(Clean, pin.id, bp.componentId, lockedOcc.version, bp.version,
        lockedOcc.blueprintSha256, actualHash, 'Matches locked digest'));
    }

    final lockedOccs = [for (occ in lock.occurrences) occ];
    lockedOccs.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (lockedOcc in lockedOccs) {
      if (!seen.exists(lockedOcc.id)) {
        entries.push(KitLockEntryStatus(Missing, lockedOcc.id, lockedOcc.componentId, lockedOcc.version, null,
          lockedOcc.blueprintSha256, null,
          'Locked component occurrence "${lockedOcc.id}" (${lockedOcc.componentId}@${lockedOcc.version}) is missing'));
      }
    }

    return Ok(KitLockReport(lock, entries));
  }

  /** Verifies an AEC `Plan` against an existing `.lock.hxon` lockfile. */
  public static function verifyPlan(plan:Plan, lockSource:String,
      ?registry:ComponentRegistry,
      ?domains:BuildingDomains):Result<KitLockReport, String> {
    final reg = registry ?? defaultRegistry(domains);
    final pins = try pinsFromPlan(plan, registry, domains);
    return verify(lockSource, pins, reg);
  }

  /** Verifies an evaluated ADR-006 `ComponentAssembly` against `.lock.hxon` via `ComponentLockfile.verify`. */
  public static function verifyAssembly(assembly:EvaluatedAssembly, lockSource:String):Result<KitLockReport, String> {
    final raw = try ComponentLockfile.verify(assembly, lockSource);
    final entries:Array<KitLockEntryStatus> = [];
    final flaggedIds = Map<String, Bool>();

    for (f in raw.findings) {
      final status = switch f.kind {
        case BlueprintDrift: f.expected == null ? Added : Drifted;
        case MissingLockedOccurrence: Missing;
        case VersionMismatch: VersionMismatch;
        case AssetHashMismatch: AssetMismatch;
        case UnpinnedPackage: Added;
        case UnresolvedOccurrence: Unresolved;
      };
      flaggedIds.set(f.target, true);
      final lockedOcc = raw.lockfile.occurrence(f.target);
      final liveOcc = assembly.occurrence(f.target);
      entries.push(KitLockEntryStatus(status, f.target, f.componentId ?? lockedOcc?.componentId ?? "",
        lockedOcc?.version, liveOcc?.version, lockedOcc?.blueprintSha256 ?? f.expected, liveOcc?.hash ?? f.actual,
        f.message));
    }

    final sortedResolved = [for (o in assembly.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      if (flaggedIds.exists(occ.id)) continue;
      final lockedOcc = raw.lockfile.occurrence(occ.id);
      if (lockedOcc != null && occ.hash == lockedOcc.blueprintSha256) {
        entries.push(KitLockEntryStatus(Clean, occ.id, occ.componentId, lockedOcc.version, occ.version,
          lockedOcc.blueprintSha256, occ.hash, "Matches locked digest"));
      }
    }

    entries.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return Ok(KitLockReport(raw.lockfile, entries));
  }

  /** Upgrades an existing `.lock.hxon` to match the live evaluated blueprints, reporting every transition. */
  public static function upgrade(lockSource:String, pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<KitUpgradeResult, String> {
    final before = try verify(lockSource, pins, registry);
    final nextLock = try captureBlueprints(pins, registry);
    final after = try verify(nextLock, pins, registry);
    if (!after.clean) return Err('Upgraded lockfile failed self-verification: ${after.report()}');

    final updated:Array<String> = [];
    final added:Array<String> = [];
    final removed:Array<String> = [];
    final unchanged:Array<String> = [];
    for (entry in before.entries) {
      switch entry.status {
        case Clean: unchanged.push(entry.id);
        case Added: added.push(entry.id);
        case Missing: removed.push(entry.id);
        case Drifted, VersionMismatch, AssetMismatch, Unresolved: updated.push(entry.id);
      }
    }
    return Ok(KitUpgradeResult(nextLock, updated, added, removed, unchanged));
  }

  /** Upgrades a building's `.lock.hxon` to match the current live building and registry. */
  public static function upgradePlan(plan:Plan, lockSource:String,
      ?registry:ComponentRegistry, ?domains:BuildingDomains):Result<KitUpgradeResult, String> {
    final reg = registry ?? defaultRegistry(domains);
    final pins = try pinsFromPlan(plan, registry, domains);
    return upgrade(lockSource, pins, reg);
  }

  /** Delegates assembly-level component version upgrade directly to `ComponentLockfile.upgrade`. */
  public static function upgradeAssembly(assemblySource:String, lockSource:String, registry:ComponentRegistry,
      componentId:String, targetVersion:String):Result<LockTransition, String>
    return ComponentLockfile.upgrade(assemblySource, lockSource, registry, componentId, targetVersion);
}
