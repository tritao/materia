package materia.component.commands;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.component.ComponentRegistry;
import materia.component.extensions.DocumentKindContribution;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.component.extensions.ExtensionOrder;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Named MCP / RPC command domain contributed by a `MateriaExtension`. */
typedef ExtensionCommandDomain = {
  final name:String;
  final build:() -> Array<ServiceMethodInfo>;
}

/** Live document access passed to `MateriaExtension.sessionCommandDomains` when assembling an MCP session. */
typedef ExtensionSessionAccess = {
  final currentPartHxon:() -> Null<DocumentHxon>;
  final ?renderBackend:ShadedMeshRenderBackend;
}

/** An extension that contributes one document kind and nothing else. */
class DocumentKindExtension implements MateriaExtension {
  public function new(final extId:String, final docKind:DocumentKindContribution) {}

  public function id():String return extId;

  public function documentKinds():Array<DocumentKindContribution> return [docKind];
}

/**
 * Headless extension contract implemented by built-in domain kits and future external plugins
 * to register HXON part extensions, blueprint descriptors, MCP command domains, and typed
 * domain capabilities in one place.
 */
interface MateriaExtension {
  /** Stable unique identifier for this extension (e.g. `"cadkit.sheetmetal"`, `"framingkit.authoring"`). */
  function id():String;

  /** This extension's metadata and dependencies, under the same id as `id()`. */
  function manifest():ExtensionManifest return ExtensionManifest(id());

  /** Parametric `.part.hxon` block extensions contributed by this extension. */
  function partExtensions():Array<PartHxonExtension> return [];

  /** Register blueprint component descriptors contributed by this extension into `registry`. */
  function registerBlueprints(_registry:ComponentRegistry):Result<Void, String> return Ok();

  /** Optional stateless MCP / JSON-RPC command domains contributed by this extension. */
  function commandDomains():Array<ExtensionCommandDomain> return [];

  /** Optional session-bound MCP / JSON-RPC command domains contributed by this extension. */
  function sessionCommandDomains(_access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [];

  /** Optional domain-specific capabilities contributed by this extension. */
  function capabilities():Array<ExtensionCapability> return [];

  /** Optional open HXON document kinds and project attachment validators contributed by this extension. */
  function documentKinds():Array<DocumentKindContribution> return [];
}

/**
 * Immutable set of headless `MateriaExtension`s shared across the editor, MCP server, CLI, and headless tests.
 * Every extension comes after those its manifest depends on.
 */
class ExtensionCatalog {
  function new(final extensions:ReadonlyArray<MateriaExtension>) {}

  /** A catalog without extensions, to compose with `withAll`. */
  public static function empty():ExtensionCatalog return ExtensionCatalog([]);

  /** A copy with `extension` added; see `withAll`. */
  public function withExtension(extension:MateriaExtension):ExtensionCatalog return withAll([extension]);

  /**
   * A copy with `added` after the extensions already here, in dependency order. An extension whose id is present is
   * left out. Throws when a dependency is missing from both, or when dependencies form a cycle.
   */
  public function withAll(added:ReadonlyArray<MateriaExtension>):ExtensionCatalog {
    final ordered = switch ExtensionOrder.resolve(added, manifestOf, has) {
      case Ok(list): list;
      case Err(error): throw Exception(error.describe());
    };
    return ordered.length == 0 ? this : ExtensionCatalog([for (list in [extensions, ordered]) for (ext in list) ext]);
  }

  static function manifestOf(extension:MateriaExtension):ExtensionManifest {
    final manifest = extension.manifest();
    if (manifest.id != extension.id())
      throw Exception('Extension "${extension.id()}" has a manifest for "${manifest.id}"');
    return manifest;
  }

  /** Whether an extension `id` is in this catalog. */
  public function has(id:String):Bool return extensions.any(ext -> ext.id() == id);

  /** All extensions, each after those it depends on. */
  public function list():ReadonlyArray<MateriaExtension> return extensions;

  /** All contributed `.part.hxon` extensions across these extensions. */
  public function partExtensions():Array<PartHxonExtension> {
    final out:Array<PartHxonExtension> = [];
    for (ext in extensions) {
      for (partExt in ext.partExtensions()) out.push(partExt);
    }
    return out;
  }

  /** All stateless MCP / JSON-RPC command domains across these extensions. */
  public function commandDomains():Array<ExtensionCommandDomain> {
    final out:Array<ExtensionCommandDomain> = [];
    for (ext in extensions) {
      for (domain in ext.commandDomains()) out.push(domain);
    }
    return out;
  }

  /** All session-bound MCP / JSON-RPC command domains across these extensions. */
  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> {
    final out:Array<ExtensionCommandDomain> = [];
    for (ext in extensions) {
      for (domain in ext.sessionCommandDomains(access)) out.push(domain);
    }
    return out;
  }

  /** All domain-specific capabilities contributed across these extensions. */
  public function capabilities():Array<ExtensionCapability> {
    final out:Array<ExtensionCapability> = [];
    for (ext in extensions) {
      for (cap in ext.capabilities()) out.push(cap);
    }
    return out;
  }

  /** What `match` makes of each capability, without the ones it returns null for: `cap -> cap as? MyCapability`. */
  public function capabilitiesMatching<T>(match:(ExtensionCapability) -> Null<T>):Array<T> {
    final out:Array<T> = [];
    for (cap in capabilities()) {
      final found = match(cap);
      if (found != null) out.push(found);
    }
    return out;
  }

  /** All open HXON document kinds contributed across these extensions. */
  public function documentKinds():Array<DocumentKindContribution> {
    final out:Array<DocumentKindContribution> = [];
    for (ext in extensions) {
      for (docKind in ext.documentKinds()) out.push(docKind);
    }
    return out;
  }

  /** Find the first document kind matching `kindOrPath` (by kind ID or filename suffix). */
  public function findDocumentKind(kindOrPath:String):Null<DocumentKindContribution> {
    final norm = kindOrPath.trim().toLowerCase();
    if (norm == "") return null;
    final all = documentKinds();
    for (docKind in all) {
      if (docKind.kind().toLowerCase() == norm) return docKind;
    }
    for (docKind in all) {
      if (docKind.matchesPath(kindOrPath)) return docKind;
    }
    return null;
  }

  /** Find the first document kind matching an HXON root block kind (e.g. `"machiningJob"`). */
  public function findDocumentKindForRoot(rootKind:String):Null<DocumentKindContribution> {
    if (rootKind.trim() == "") return null;
    for (docKind in documentKinds()) {
      if (docKind.matchesRoot(rootKind)) return docKind;
    }
    return null;
  }

  /**
   * Resolve the first `DocumentKindContribution` matching `kind`, `rootKind`, or `path`
   * in priority order so CLI, project manifests, and editor openers share one lookup path.
   */
  public function resolveDocumentKind(?kind:String, ?path:String,
      ?rootKind:String):Null<DocumentKindContribution> {
    if (kind != null) {
      final byKind = findDocumentKind(kind);
      if (byKind != null) return byKind;
    }
    if (rootKind != null) {
      final byRoot = findDocumentKindForRoot(rootKind);
      if (byRoot != null) return byRoot;
    }
    return path == null ? null : findDocumentKind(path);
  }

  /** Register all blueprints from every extension into `registry`. */
  public function registerBlueprints(registry:ComponentRegistry):Result<Array<String>, String> {
    for (ext in extensions) {
      _ = try ext.registerBlueprints(registry);
    }
    // The fasteners `BlueprintFastenerPopulator` writes into an assembly have to resolve wherever it is opened.
    _ = try BlueprintFastenerPopulator.register(registry);
    return Ok([for (descriptor in registry.list()) descriptor.id]);
  }

  /** Parse a `.part.hxon` source with every `PartHxonExtension` active. */
  public function parsePart(source:String):Result<DocumentHxon, String>
    return DocumentHxon.parse(source, extensions: partExtensions());
}
