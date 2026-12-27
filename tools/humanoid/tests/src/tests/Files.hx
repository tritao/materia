package tests;

/** Finds checked-in files whether tests run from the repository root or a project directory. */
class Files {
  /** Path of a file relative to robotics/robotkit/, e.g. "policy/tests/fixtures/affine_state.onnx". */
  public static function robotkit(relative:String):String {
    final cwd = std.fs.Files.workingDirectory().toString();
    for (prefix in ["/", "/../", "/../../", "/../../../"]) {
      final candidate = cwd + prefix + "robotics/robotkit/" + relative;
      if (std.fs.Files.metadata(candidate).isOk()) return candidate;
    }
    throw 'cannot find robotics/robotkit/$relative from $cwd';
  }
}
