package app.workbench;

/** The composition the running program installed, shared with the editor's worker threads. */
class EditorCompositions {
  @:processWide("installed once by the program's entry point, before any editor or worker reads it")
  static var installed:Null<EditorComposition>;

  public static function install(composition:EditorComposition):Void installed = composition;

  public static function current():EditorComposition {
    final composition = installed;
    if (composition == null) throw Exception("No editor composition is installed; call BuiltinWorkbenches.install()");
    return composition;
  }
}
