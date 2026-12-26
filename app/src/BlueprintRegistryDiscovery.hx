package app;

import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentProjectDiscovery;

/**
 * App-level built-in blueprint registration and forwarding facade over `ComponentProjectDiscovery`.
 */
class BlueprintRegistryDiscovery {
  public static inline final MAX_SUBASSEMBLY_DEPTH = ComponentProjectDiscovery.MAX_SUBASSEMBLY_DEPTH;

  /** Register all built-in mechanical (`MachineKitBlueprints`), AEC (`AecComponentRegistry`), and cabinetry (`KitchenCabinetBlueprint`) descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    final cabinet = KitchenCabinetBlueprint.descriptor();
    if (!registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    return Ok([for (descriptor in registry.list()) descriptor.id]);
  }

  public static function createRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
      ?partSources:Map<String, String>, ?idPrefix:String):Result<ComponentRegistry, String>
    return ComponentProjectDiscovery.createRegistry(descriptors, partsDirectory, partSources, idPrefix);

  public static function registerProjectParts(registry:ComponentRegistry, partsDirectory:String,
      ?idPrefix:String):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectParts(registry, partsDirectory, idPrefix);

  public static function registerProjectAssemblies(registry:ComponentRegistry, assembliesDirectory:String,
      ?idPrefix:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectAssemblies(registry, assembliesDirectory, idPrefix, version);

  public static function registerProjectTree(registry:ComponentRegistry, directory:String,
      ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerProjectTree(registry, directory, excludeAssemblyPath, version);

  public static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String, version:String = "1.0.0"):Result<Array<String>, String>
    return ComponentProjectDiscovery.registerReferencedSiblings(registry, rootDir, assemblySource, version);

  public static function referencedSiblingDirs(rootDir:String, assemblySource:String):Array<String>
    return ComponentProjectDiscovery.referencedSiblingDirs(rootDir, assemblySource);
}
