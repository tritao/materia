typedef StraightArmPaths = {
  var layoutPath:String;
  var vendorDirectory:String;
  var preparationPath:String;
}

/** Resolve the immutable prepared variant and reject stale design/generator inputs. */
class StraightArmPreparation {
  public static final DIRECTORY = "manufacturing/machinekit/examples/zeroerr-arm";
  public static function paths():StraightArmPaths {
    final path = DIRECTORY + "/build/straight/current.json";
    if (!std.fs.Files.metadata(path).isOk())
      throw "Prepare the straight variant first: run zeroerr-arm/prepare-straight.py";
    final raw = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(path).unwrap());
    final result:StraightArmPaths = {
      layoutPath: text(raw, "layoutPath"),
      vendorDirectory: text(raw, "vendorDirectory"),
      preparationPath: text(raw, "preparationPath")
    };
    final record =
      materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(result.preparationPath).unwrap());
    final files = record.object("files");
    final inputs = record.object("inputs");
    if (files == null || inputs == null || inputs.string("configSha256")
      != std.crypto.Sha256.digest(std.bytes.Bytes
      .ofString(std.fs.Files.readText(DIRECTORY + "/straight-link-config.json").unwrap())).toHex()
      || inputs.string("generatorSha256")
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY
      + "/straight-link.cpp").unwrap())).toHex() || inputs.string("preparerSha256")
      != std.crypto.Sha256
      .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY + "/prepare-straight.py").unwrap())).toHex()
      || inputs.string("baselineLayoutSha256")
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY
      + "/revised-layout.json").unwrap())).toHex() || files.string("layout.json")
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(result.layoutPath).unwrap())).toHex())
      {
      throw "Straight variant is stale or changed; rerun prepare-straight.py";
    }
    return result;
  }

  static function text(record:std.json.JsonObject, field:String):String {
    final value = record.string(field);
    if (value == null) throw 'The current straight variant has no "$field"; rerun prepare-straight.py';
    return value;
  }
}
