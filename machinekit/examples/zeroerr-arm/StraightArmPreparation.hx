typedef StraightArmPaths = {
  var layoutPath:String;
  var vendorDirectory:String;
  var preparationPath:String;
}

/** Resolve the immutable prepared variant and reject stale design/generator inputs. */
class StraightArmPreparation {
  public static final DIRECTORY = "machinekit/examples/zeroerr-arm";
  public static function paths():StraightArmPaths {
    var path = DIRECTORY + "/build/straight/current.json";
    if (!std.fs.Files.metadata(path).isOk())
      throw "Prepare the straight variant first: run zeroerr-arm/prepare-straight.py";
    var raw:Dynamic = cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(path).unwrap());
    var result:StraightArmPaths = {
      layoutPath: '${raw.layoutPath}',
      vendorDirectory: '${raw.vendorDirectory}',
      preparationPath: '${raw.preparationPath}'
    };
    var record:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(result.preparationPath).unwrap());
    if ('${record.inputs.configSha256}'
      != std.crypto.Sha256.digest(std.bytes.Bytes
      .ofString(std.fs.Files.readText(DIRECTORY + "/straight-link-config.json").unwrap())).toHex()
      || '${record.inputs.generatorSha256}'
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY
      + "/straight-link.cpp").unwrap())).toHex() || '${record.inputs.preparerSha256}'
      != std.crypto.Sha256
      .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY + "/prepare-straight.py").unwrap())).toHex()
      || '${record.inputs.baselineLayoutSha256}'
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY
      + "/revised-layout.json").unwrap())).toHex() || '${Reflect.field(record.files,
      "layout.json")}'
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(result.layoutPath).unwrap())).toHex())
      throw "Straight variant is stale or changed; rerun prepare-straight.py";
    return result;
  }
}
