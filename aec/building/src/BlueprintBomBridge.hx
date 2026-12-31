package materia.building;

import materia.arch.Plan;
import materia.component.Blueprint;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.AssemblyBomItem;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Configuration fields for `BlueprintBomOptions`. */
typedef BlueprintBomConfig = {
  ?registry:ComponentRegistry,
  /** The framing and cabinetry that a plan's blueprints are pinned with. */
  ?domains:BuildingDomains,
  ?host:Map<String, Value>,
  ?catalog:SupplyCatalog,
  ?supplyPlan:SupplyPlan,
  ?supplyLines:Map<String, String>,
  ?includedOwners:Map<String, String>,
  ?excluded:Array<String>,
  ?revision:String,
  ?option:String,
  ?maxDepth:Int
}

/** Explicit options for bridging ADR-006 Blueprints and Assembly BOM items into a `QuantityAccount`. */
class BlueprintBomOptions {
  public final registry:Null<ComponentRegistry>;
  public final domains:Null<BuildingDomains>;
  public final host:Null<Map<String, Value>>;
  public final catalog:Null<SupplyCatalog>;
  public final supplyPlan:Null<SupplyPlan>;
  public final supplyLines:Null<Map<String, String>>;
  public final includedOwners:Null<Map<String, String>>;
  public final excluded:Null<Array<String>>;
  public final revision:String;
  public final option:String;
  public final maxDepth:Int;

  public function new(?config:BlueprintBomConfig) {
    registry = config?.registry;
    domains = config?.domains;
    host = config?.host;
    catalog = config?.catalog;
    supplyPlan = config?.supplyPlan;
    supplyLines = config?.supplyLines;
    includedOwners = config?.includedOwners;
    excluded = config?.excluded;
    revision = config?.revision ?? "";
    option = config?.option ?? "default";
    maxDepth = config?.maxDepth ?? 16;
  }
}

/** One named blueprint entry with its physical path root. */
struct BlueprintEntry {
  public final path:String;
  public final blueprint:Blueprint;
}

/**
 * Bridges evaluated ADR-006 `Blueprint`s (supply/purchasing/BOM facets, opening-schedule facets, and
 * recursive `BlueprintBody.SubAssembly` children) and `ComponentAssembly` `AssemblyBomItem` entries
 * into `materia.supply.SupplyAccounting.QuantityAccount` with explicit units, bases, and supply status.
 */
class BlueprintBomBridge {
  /** Reconciles a single evaluated `Blueprint` (recursing into `SubAssembly` children) into a `QuantityAccount`. */
  public static function fromBlueprint(bp:Blueprint, ?options:BlueprintBomOptions,
      rootPath:String = ""):Result<QuantityAccount, String> {
    final opts = options ?? BlueprintBomOptions();
    final account = QuantityAccount(opts.revision, opts.option);
    final root = rootPath.trim() == "" ? bp.componentId : rootPath.trim();
    try ingestBlueprint(account, bp, root, opts);
    try account.verify();
    return Ok(account);
  }

  /** Reconciles a batch of named `Blueprint` entries into one `QuantityAccount`, rejecting duplicate paths. */
  public static function fromBlueprints(entries:Array<BlueprintEntry>,
      ?options:BlueprintBomOptions):Result<QuantityAccount, String> {
    final opts = options ?? BlueprintBomOptions();
    final account = QuantityAccount(opts.revision, opts.option);
    for (entry in entries) {
      try ingestBlueprint(account, entry.blueprint, entry.path, opts);
    }
    try account.verify();
    return Ok(account);
  }

  /**
   * Evaluates all modelled AEC component blueprints in `plan` (windows, doors, electrical/ITED
   * cabinets, HVAC indoor/outdoor units, sanitary fixtures, kitchen cabinets, prefabricated water
   * service frames, and explicit ADR-006 `plan.components`, including recursive `SubAssembly`
   * children) and reconciles them into a `QuantityAccount`.
   */
  public static function fromPlan(plan:Plan, ?options:BlueprintBomOptions):Result<QuantityAccount, String> {
    final base = options ?? BlueprintBomOptions();
    final reg = base.registry ?? KitLockfile.defaultRegistry(base.domains);
    final opts = base.registry != null ? base : BlueprintBomOptions({
      registry: reg,
      domains: base.domains,
      host: base.host,
      catalog: base.catalog,
      supplyPlan: base.supplyPlan,
      supplyLines: base.supplyLines,
      includedOwners: base.includedOwners,
      excluded: base.excluded,
      revision: base.revision,
      option: base.option,
      maxDepth: base.maxDepth
    });
    final pins = try KitLockfile.pinsFromPlan(plan, base.registry, base.domains);
    final entries = [for (pin in pins) BlueprintEntry(pin.id, pin.blueprint)];
    return fromBlueprints(entries, opts);
  }

  /**
   * Reconciles an evaluated ADR-006 `ComponentAssembly` (all resolved occurrences, unresolved
   * occurrences, and assembly-level `bomItem` entries) into one `QuantityAccount`.
   */
  public static function fromAssembly(assembly:EvaluatedAssembly,
      ?options:BlueprintBomOptions):Result<QuantityAccount, String> {
    final opts = options ?? BlueprintBomOptions();
    final account = QuantityAccount(opts.revision, opts.option);
    final root = sanitizeSegment(assembly.name);

    final sortedResolved = [for (occ in assembly.resolved) occ];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      final occPath = root + "/" + occ.id;
      final bp = occ.blueprint;
      if (bp == null) {
        try account.add(AccountedItem(occPath, '${occ.componentId}@${occ.version}',
          MeasuredQuantity(1, "unit", QuantityBasis.Net), SupplyStatus.Unresolved));
        continue;
      }
      final childOpts = occ.resolvedHost.keys().hasNext() ? BlueprintBomOptions({
        registry: opts.registry,
        domains: opts.domains,
        host: occ.resolvedHost,
        catalog: opts.catalog,
        supplyPlan: opts.supplyPlan,
        supplyLines: opts.supplyLines,
        includedOwners: opts.includedOwners,
        excluded: opts.excluded,
        revision: opts.revision,
        option: opts.option,
        maxDepth: opts.maxDepth
      }) : opts;
      try ingestBlueprint(account, bp, occPath, childOpts);
    }

    final sortedUnresolved = [for (u in assembly.unresolved) u];
    sortedUnresolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (u in sortedUnresolved) {
      final occPath = root + "/" + u.id;
      final label = u.componentId ?? u.label;
      try account.add(AccountedItem(occPath, label, MeasuredQuantity(1, "unit", QuantityBasis.Net),
        SupplyStatus.Unresolved));
    }

    try ingestBomItems(account, assembly.bomItems, opts, root);
    try account.verify();
    return Ok(account);
  }

  /** Ingests one `Blueprint` and any nested `SubAssembly` children into an existing `QuantityAccount`. */
  public static function ingestBlueprint(account:QuantityAccount, bp:Blueprint, path:String,
      ?options:BlueprintBomOptions):Result<Void, String> {
    final cleanPath = path.trim();
    if (cleanPath == "") return Err("Blueprint physical path must not be empty");
    final opts = options ?? BlueprintBomOptions();
    if (opts.maxDepth < 1) return Err("BlueprintBomOptions.maxDepth must be positive");
    final stack = [bp.componentId + "@" + bp.version];
    return ingestBlueprintRec(account, bp, cleanPath, opts, 0, stack);
  }

  /** Ingests ADR-006 `AssemblyBomItem` entries into an existing `QuantityAccount`. */
  public static function ingestBomItems(account:QuantityAccount, items:ReadonlyArray<AssemblyBomItem>,
      ?options:BlueprintBomOptions, prefix:String = "bom"):Result<Void, String> {
    final opts = options ?? BlueprintBomOptions();
    final cleanPrefix = prefix.trim() == "" ? "bom" : prefix.trim();
    final anonCounts = Map<String, Int>();
    for (item in items) {
      final ownerSeg = (item.forOccurrence != null && item.forOccurrence.trim() != "")
        ? cleanPrefix + "/" + item.forOccurrence.trim() + "/bom"
        : cleanPrefix + "/bom";
      final key = if (item.id != null && item.id.trim() != "") {
        item.id.trim();
      } else {
        final base = sanitizeSegment(item.partNumber);
        final count = (anonCounts.get(ownerSeg + "/" + base) ?? 0) + 1;
        anonCounts.set(ownerSeg + "/" + base, count);
        count == 1 ? base : '${base}_$count';
      };
      final path = ownerSeg + "/" + key;
      final unit = item.unit.trim() != "" ? item.unit.trim() : "unit";
      final label = item.description.trim() != "" ? item.description.trim() : item.partNumber;
      final basis = item.category.trim().toLowerCase() == "lot" ? QuantityBasis.Lot : QuantityBasis.Net;
      final status = resolveStatus(path, item.partNumber, item.category, opts);
      try account.add(AccountedItem(path, label, MeasuredQuantity(item.quantity, unit, basis), status));
    }
    return Ok();
  }

  static function ingestBlueprintRec(account:QuantityAccount, bp:Blueprint, nodePath:String, opts:BlueprintBomOptions,
      depth:Int, stack:Array<String>):Result<Void, String> {
    final supplyFacets:Array<BlueprintFacet> = [];
    for (facet in bp.facets) {
      if (isSupplyFacet(facet.kind)) supplyFacets.push(facet);
    }

    final isSubAssembly = switch bp.body {
      case SubAssembly(_): true;
      default: false;
    };

    if (supplyFacets.length > 0) {
      for (i in 0...supplyFacets.length) {
        final facet = supplyFacets[i];
        final explicitId = facetText(facet, "id");
        final itemPath = if (supplyFacets.length == 1)(if (explicitId != null) nodePath + "/"
          + explicitId else nodePath) else nodePath + "/" + (explicitId ?? ('item-${i + 1}'));
        try addFacetItem(account, bp, facet, itemPath, opts);
      }
    } else if (!isSubAssembly) {
      final openingFacet = bp.facet("archkit.opening-schedule");
      if (openingFacet != null) {
        try addOpeningScheduleItem(account, bp, openingFacet, nodePath, opts);
      } else {
        final status = resolveStatus(nodePath, null, bp.componentId, opts);
        try account.add(AccountedItem(nodePath, bp.componentId,
          MeasuredQuantity(1, "unit", QuantityBasis.Net), status));
      }
    }

    if (bp.body is SubAssembly(children)) {
      if (depth >= opts.maxDepth)
        return Err('SubAssembly nesting exceeds maxDepth (${opts.maxDepth}) at "$nodePath"');
      final seenIds = Map<String, Bool>();
      final ordered = [for (child in children) child];
      ordered.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      for (child in ordered) {
        if (child.id.trim() == "") return Err('SubAssembly child at "$nodePath" has empty id');
        if (seenIds.exists(child.id))
          return Err('Duplicate physical item "${nodePath}/${child.id}"');
        seenIds.set(child.id, true);
        final childPath = nodePath + "/" + child.id;
        final childKey = child.componentId + "@" + child.version;
        if (stack.contains(childKey))
          return Err('Cyclic SubAssembly reference "$childKey" at "$childPath"');
        final reg = opts.registry;
        if (reg == null) {
          try account.add(AccountedItem(childPath, childKey,
            MeasuredQuantity(1, "unit", QuantityBasis.Net), SupplyStatus.Unresolved));
          continue;
        }
        final versionPin = child.version.trim() != "" ? child.version : null;
        switch reg.resolve(child.componentId, versionPin) {
          case Ok(desc):
            final hostMap = opts.host ?? Map<String, Value>();
            switch desc.build(child.inputs, hostMap) {
              case Ok(childBp):
                final nextStack = stack.copy();
                nextStack.push(childKey);
                try ingestBlueprintRec(account, childBp, childPath, opts, depth + 1, nextStack);
              case Err(_):
                try account.add(AccountedItem(childPath, childKey,
                  MeasuredQuantity(1, "unit", QuantityBasis.Net), SupplyStatus.Unresolved));
            }
          case Err(_):
            try account.add(AccountedItem(childPath, childKey,
              MeasuredQuantity(1, "unit", QuantityBasis.Net), SupplyStatus.Unresolved));
        }
      }
    }
    return Ok();
  }

  static function addFacetItem(account:QuantityAccount, bp:Blueprint, facet:BlueprintFacet, path:String,
      opts:BlueprintBomOptions):Result<Void, String> {
    final synthesizedKey = {final cat = facetText(facet, "category");
    final size = facetText(facet, "nominalSize");
    if (cat != null && size != null) {
      final op = facetText(facet, "operation");
      final opKey = op?.replace("-", "_") ?? "";
      opKey != "" ? '${cat}_${opKey}_${size}' : '${cat}_${size}';
    } else {
      null;
    }
    };
    final partNumber = firstText(facet, ["partNumber", "sku", "product", "productId", "code", "value"])
      ?? synthesizedKey;
    final label = firstText(facet, ["description", "item", "label", "name"]) ?? partNumber ?? bp.componentId;
    final quantity = firstFloat(facet, ["quantity", "amount"]) ?? 1.0;
    final unit = facetText(facet, "unit") ?? "unit";
    final basis = try parseBasis(facetText(facet, "basis"));
    final lossAllowance = facetBool(facet, "lossAllowance") ?? false;
    final appliesTo = facetText(facet, "appliesTo") ?? "";
    final status = try facetStatus(facet, path, partNumber, bp.componentId, opts);
    return account.add(AccountedItem(path, label, MeasuredQuantity(quantity, unit, basis), status,
      lossAllowance, appliesTo));
  }

  static function addOpeningScheduleItem(account:QuantityAccount, bp:Blueprint, facet:BlueprintFacet, path:String,
      opts:BlueprintBomOptions):Result<Void, String> {
    final kind = facetText(facet, "kind") ?? "opening";
    final opRaw = facetText(facet, "operation") ?? "fixed";
    final opKey = opRaw.replace("-", "_");
    final width = Math.round(facetFloat(facet, "width") ?? 0.0);
    final height = Math.round(facetFloat(facet, "height") ?? 0.0);
    final finish = facetText(facet, "frameFinish") ?? "";
    final openingKey = '${kind}_${opKey}_${width}x${height}';
    final label = finish != "" ? '${kind} ${width}x${height} ($opRaw, $finish)' : '${kind} ${width}x${height} ($opRaw)';
    final status = resolveStatus(path, openingKey, bp.componentId, opts);
    return account.add(AccountedItem(path, label, MeasuredQuantity(1, "unit", QuantityBasis.Net), status));
  }

  static function facetStatus(facet:BlueprintFacet, path:String, partNumber:Null<String>, componentId:String,
      opts:BlueprintBomOptions):Result<SupplyStatus, String> {
    final rawStatus = facetText(facet, "status");
    if (rawStatus != null) {
      return switch rawStatus.toLowerCase() {
        case "supplied":
          final line = firstText(facet, ["supplyLine", "line", "product"]) ?? partNumber ?? componentId;
          Ok(SupplyStatus.Supplied(line));
        case "included":
          final owner = firstText(facet, ["owner", "includedIn"]) ?? "";
          Ok(SupplyStatus.Included(owner));
        case "not_supplied":
          Ok(SupplyStatus.NotSupplied);
        case "unresolved":
          Ok(SupplyStatus.Unresolved);
        default:
          Err('Unknown supply status "$rawStatus" on "$path"');
      };
    }
    final explicitOwner = firstText(facet, ["owner", "includedIn"]);
    if (explicitOwner != null) return Ok(SupplyStatus.Included(explicitOwner));
    final explicitLine = firstText(facet, ["supplyLine", "line"]);
    if (explicitLine != null) return Ok(SupplyStatus.Supplied(explicitLine));
    return Ok(resolveStatus(path, partNumber, componentId, opts));
  }

  static function resolveStatus(path:String, partNumber:Null<String>, componentId:String,
      opts:BlueprintBomOptions):SupplyStatus {
    final candidates:Array<String> = [path];
    if (partNumber != null && partNumber.trim() != "") candidates.push(partNumber.trim());
    if (componentId.trim() != "") candidates.push(componentId.trim());

    if (opts.excluded != null) {
      for (key in candidates) {
        if (opts.excluded.contains(key)) return SupplyStatus.NotSupplied;
      }
    }
    if (opts.includedOwners != null) {
      for (key in candidates) {
        final owner = opts.includedOwners.get(key);
        if (owner != null && owner.trim() != "") return SupplyStatus.Included(owner.trim());
      }
    }
    if (opts.supplyLines != null) {
      for (key in candidates) {
        final line = opts.supplyLines.get(key);
        if (line != null && line.trim() != "") return SupplyStatus.Supplied(line.trim());
      }
    }
    if (opts.supplyPlan != null) {
      final matched = matchSupplyPlan(opts.supplyPlan, candidates);
      if (matched != null) return SupplyStatus.Supplied(matched);
    }
    if (opts.catalog != null) {
      final matched = matchCatalog(opts.catalog, candidates);
      if (matched != null) return SupplyStatus.Supplied(matched);
    }
    return SupplyStatus.Unresolved;
  }

  static function matchSupplyPlan(plan:SupplyPlan, candidates:Array<String>):Null<String> {
    for (part in plan.parts) {
      for (entry in part.items) {
        final productId = entry.supply.product.id();
        for (key in candidates) {
          if (entry.item.per == key || entry.item.product == key || productId == key) return productId;
        }
      }
    }
    return matchCatalog(plan.catalog, candidates);
  }

  static function matchCatalog(catalog:SupplyCatalog, candidates:Array<String>):Null<String> {
    for (key in candidates) {
      final prod = catalog.product(key);
      if (prod != null) return prod.id();
    }
    for (part in catalog.input.part) {
      for (item in part.item) {
        for (key in candidates) {
          if (item.per == key || item.product == key) return item.product;
        }
      }
    }
    return null;
  }

  static function isSupplyFacet(kind:String):Bool {
    final k = kind.toLowerCase();
    return k == "supplykit.item" || k == "bom" || k.endsWith(".supply") || k.endsWith(".purchasing")
      || k.endsWith(".bom") || k.endsWith(".bom-summary");
  }

  static function parseBasis(raw:Null<String>):Result<QuantityBasis, String> {
    if (raw == null || raw.trim() == "") return Ok(QuantityBasis.Net);
    return switch raw.trim().toLowerCase() {
      case "net": Ok(QuantityBasis.Net);
      case "ordered": Ok(QuantityBasis.Ordered);
      case "lot": Ok(QuantityBasis.Lot);
      default: Err('Unknown quantity basis "$raw"');
    };
  }

  static function firstText(facet:BlueprintFacet, keys:Array<String>):Null<String> {
    for (key in keys) {
      final v = facetText(facet, key);
      if (v != null) return v;
    }
    return null;
  }

  static function firstFloat(facet:BlueprintFacet, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = facetFloat(facet, key);
      if (v != null) return v;
    }
    return null;
  }

  static function facetText(facet:BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function facetFloat(facet:BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (n.isFinite()): n;
      default: null;
    };
  }

  static function facetBool(facet:BlueprintFacet, key:String):Null<Bool> {
    return switch facet.fields.get(key) {
      case Boolean(b): b;
      default: null;
    };
  }

  static function sanitizeSegment(text:String):String {
    final trimmed = text.trim();
    if (trimmed == "") return "assembly";
    final out = std.text.StringBuilder();
    for (c in trimmed.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code || c == "-".code || c == ".".code;
      out.appendChar(ok ? c : "_".code);
    }
    return out.toString();
  }
}
