package materia.component.extensions;

import std.collections.ReadonlyArray;

/** What an extension is and what it needs, readable without running any of it. */
struct ExtensionManifest {
  /** Unique among the extensions composed together (e.g. `"materia.cad.sheetmetal"`). */
  public final id:String;
  public final version:String = "0.1.0";
  /** The name shown to people, or empty to show the id. */
  public final displayName:String = "";
  /** Ids of the extensions that must be composed before this one. */
  public final dependsOn:ReadonlyArray<String> = [];
}
