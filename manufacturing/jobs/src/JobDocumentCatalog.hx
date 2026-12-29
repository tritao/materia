package materia.jobs;

import materia.component.extensions.DocumentKindContribution;

/** Descriptor pairing a built-in pure-data document kind with its stable extension ID. */
typedef BuiltinDocumentKindEntry = {
  final extensionId:String;
  final docKind:DocumentKindContribution;
}

/**
 * Pure-data registry of declarative HXON `DocumentKindContribution`s (zero OCCT, zero MCP,
 * 100% Wasm-GC safe) shared across desktop, headless CLI, MCP, and browser configurator builds.
 */
class JobDocumentCatalog {
  final kinds:Array<DocumentKindContribution> = [];
  final byKind = Map<String, DocumentKindContribution>();

  public function new() {}

  /** All built-in declarative job document kinds in canonical registration order. */
  public static function builtinEntries():Array<BuiltinDocumentKindEntry> {
    return [
      {extensionId: MachiningJobExtension.EXTENSION_ID, docKind: MachiningJobExtension.documentKind()},
      {extensionId: PrintJobExtension.EXTENSION_ID, docKind: PrintJobExtension.documentKind()},
      {extensionId: WireCutJobExtension.EXTENSION_ID, docKind: WireCutJobExtension.documentKind()},
      {extensionId: MissionJobExtension.EXTENSION_ID, docKind: MissionJobExtension.documentKind()},
      {extensionId: PressBrakeJobExtension.EXTENSION_ID, docKind: PressBrakeJobExtension.documentKind()}
    ];
  }

  /** Create a pure-data catalog pre-populated with all 5 built-in declarative `.job.hxon` document kinds. */
  public static function createBuiltin():JobDocumentCatalog {
    final catalog = JobDocumentCatalog();
    for (entry in builtinEntries()) {
      catalog.register(entry.docKind);
    }
    return catalog;
  }

  /** Register `docKind` if its canonical `kind()` is not already present; returns true when added. */
  public function register(docKind:DocumentKindContribution):Bool {
    final key = docKind.kind().trim().toLowerCase();
    if (key == "" || byKind.exists(key)) return false;
    byKind.set(key, docKind);
    kinds.push(docKind);
    return true;
  }

  /** All registered document kinds in registration order. */
  public function documentKinds():Array<DocumentKindContribution> return kinds.copy();

  /** Find the first registered document kind matching `kindOrPath` (by kind ID or filename suffix). */
  public function findDocumentKind(kindOrPath:String):Null<DocumentKindContribution> {
    final norm = kindOrPath.trim().toLowerCase();
    if (norm == "") return null;
    final exact = byKind.get(norm);
    if (exact != null) return exact;
    for (docKind in kinds) {
      if (docKind.matchesPath(kindOrPath)) return docKind;
    }
    return null;
  }

  /** Find the first registered document kind matching an HXON root block kind (e.g. `"machiningJob"`). */
  public function findDocumentKindForRoot(rootKind:String):Null<DocumentKindContribution> {
    if (rootKind.trim() == "") return null;
    for (docKind in kinds) {
      if (docKind.matchesRoot(rootKind)) return docKind;
    }
    return null;
  }

  /**
   * Resolve the first registered `DocumentKindContribution` matching `kind`, `rootKind`, or `path`
   * in priority order so CLI, project manifests, desktop openers, and browser overlays share one lookup path.
   */
  public function resolveDocumentKind(?kind:String, ?path:String,
      ?rootKind:String):Null<DocumentKindContribution> {
    if (kind != null) {
      final byK = findDocumentKind(kind);
      if (byK != null) return byK;
    }
    if (rootKind != null) {
      final byRoot = findDocumentKindForRoot(rootKind);
      if (byRoot != null) return byRoot;
    }
    return path == null ? null : findDocumentKind(path);
  }
}
