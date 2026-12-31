import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintExportRequest;
import std.bytes.Bytes;
import std.compression.Deflate;
import std.encoding.Base64;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.process.Environment;
import std.test.Expect;

private typedef DecodedPng = {
  final width:Int;
  final height:Int;
  final raw:Bytes;
}

private typedef VisualSceneSpec = {
  final id:String;
  final source:String;
  final extraFlags:Array<{key:String, value:String}>;
}

private class VisualRefHelpers {
  public static inline final RENDER_WIDTH:Int = 240;
  public static inline final RENDER_HEIGHT:Int = 180;
  public static inline final GRID_WIDTH:Int = 16;
  public static inline final GRID_HEIGHT:Int = 12;
  public static inline final GRID_BYTES:Int = GRID_WIDTH * GRID_HEIGHT * 3;
  public static inline final MAX_MEAN_DELTA:Float = 4.0;
  public static inline final MAX_CHANNEL_DELTA:Int = 28;
  public static inline final MIN_NON_BG_RATIO:Float = 0.05;

  public static final scenes:Array<VisualSceneSpec> = [
    {id: "part", source: "cad/examples/mounting-plate.part.hxon", extraFlags: []},
    {
      id: "assembly_exploded",
      source: "machines/xyz-stage/xyz-stage.assembly.hxon",
      extraFlags: [{key: "explode", value: "0.6"}, {key: "explode-mode", value: "mate_axis"}]
    },
    {id: "machining_job", source: "machines/cnc-router/jobs/mount-plate.job.hxon", extraFlags: []},
    {id: "building", source: "aec/arch/examples/house.hxon", extraFlags: [{key: "grid", value: "true"}]},
    {
      id: "site",
      source: "aec/building/examples/plot-two-houses-warehouse.hxon",
      extraFlags: [{key: "azimuth", value: "35"}, {key: "elevation", value: "30"}]
    }
  ];

  public static function findRepoRoot():String {
    for (prefix in ["", "../", "../../", "../../../"]) {
      final probe = prefix + "cad/examples/mounting-plate.part.hxon";
      if (Files.metadata(probe).isOk()) {
        return prefix == "" ? "." : prefix;
      }
    }
    throw Exception('Cannot locate repository root from ${Files.workingDirectory()}');
  }

  public static function repoPath(relative:String):String {
    final root = findRepoRoot();
    return root == "." ? relative : Path.of(root).join(relative).toString();
  }

  public static function readBigEndianU32(bytes:Bytes, offset:Int):Int {
    return (bytes.get(offset) << 24)
      | (bytes.get(offset + 1) << 16)
      | (bytes.get(offset + 2) << 8)
      | bytes.get(offset + 3);
  }

  public static function decodePngHeader(bytes:Bytes):{width:Int, height:Int, bitDepth:Int, colorType:Int} {
    final sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (bytes.length < 33) throw Exception('PNG too short (${bytes.length} bytes)');
    for (i in 0...sig.length) {
      if (bytes.get(i) != sig[i]) throw Exception("Invalid PNG signature");
    }
    final ihdrLen = readBigEndianU32(bytes, 8);
    final ihdrType = bytes.getString(12, 4);
    if (ihdrType != "IHDR" || ihdrLen < 13) throw Exception('Missing or invalid IHDR chunk ($ihdrType, len=$ihdrLen)');
    return {
      width: readBigEndianU32(bytes, 16),
      height: readBigEndianU32(bytes, 20),
      bitDepth: bytes.get(24),
      colorType: bytes.get(25)
    };
  }

  public static function decodeRgbaPng(bytes:Bytes):DecodedPng {
    final header = decodePngHeader(bytes);
    if (header.bitDepth != 8 || header.colorType != 6) {
      throw Exception('Unsupported PNG format (bitDepth=${header.bitDepth}, colorType=${header.colorType})');
    }
    final idatSlices:Array<{offset:Int, length:Int}> = [];
    var totalIdat = 0;
    var pos = 8;
    while (pos + 12 <= bytes.length) {
      final chunkLen = readBigEndianU32(bytes, pos);
      final chunkType = bytes.getString(pos + 4, 4);
      final dataOff = pos + 8;
      if (dataOff + chunkLen + 4 > bytes.length) throw Exception('Truncated PNG chunk $chunkType');
      if (chunkType == "IDAT") {
        idatSlices.push({offset: dataOff, length: chunkLen});
        totalIdat += chunkLen;
      } else if (chunkType == "IEND") {
        break;
      }
      pos = dataOff + chunkLen + 4;
    }
    if (totalIdat == 0) throw Exception("PNG contains no IDAT chunks");
    final idat = Bytes.alloc(totalIdat);
    var dst = 0;
    for (slice in idatSlices) {
      idat.blit(dst, bytes, slice.offset, slice.length);
      dst += slice.length;
    }
    final raw = Deflate.decompressZlib(idat).unwrap();
    final rowStride = 1 + header.width * 4;
    if (raw.length < header.height * rowStride) {
      throw Exception('Decompressed PNG too short (${raw.length} < ${header.height * rowStride})');
    }
    for (y in 0...header.height) {
      final filter = raw.get(y * rowStride);
      if (filter != 0) throw Exception('Unsupported PNG scanline filter $filter at row $y');
    }
    return {width: header.width, height: header.height, raw: raw};
  }

  public static function downsampleRgbGrid(png:DecodedPng):{grid:Bytes, nonBgCells:Int} {
    final rowStride = 1 + png.width * 4;
    final bgR = png.raw.get(1);
    final bgG = png.raw.get(2);
    final bgB = png.raw.get(3);
    final out = Bytes.alloc(GRID_BYTES);
    var nonBgCells = 0;
    var outPos = 0;
    for (row in 0...GRID_HEIGHT) {
      final y0 = Math.floor(row * png.height / GRID_HEIGHT);
      final y1 = Math.floor((row + 1) * png.height / GRID_HEIGHT);
      for (col in 0...GRID_WIDTH) {
        final x0 = Math.floor(col * png.width / GRID_WIDTH);
        final x1 = Math.floor((col + 1) * png.width / GRID_WIDTH);
        var sumR = 0;
        var sumG = 0;
        var sumB = 0;
        for (y in y0...y1) {
          final rowBase = y * rowStride + 1;
          for (x in x0...x1) {
            final px = rowBase + x * 4;
            sumR += png.raw.get(px);
            sumG += png.raw.get(px + 1);
            sumB += png.raw.get(px + 2);
          }
        }
        final count = (x1 - x0) * (y1 - y0);
        final avgR = Math.floor((sumR + count / 2) / count);
        final avgG = Math.floor((sumG + count / 2) / count);
        final avgB = Math.floor((sumB + count / 2) / count);
        out.set(outPos, avgR);
        out.set(outPos + 1, avgG);
        out.set(outPos + 2, avgB);
        outPos += 3;
        final diff = Math.abs(avgR - bgR) + Math.abs(avgG - bgG) + Math.abs(avgB - bgB);
        if (diff > 12) nonBgCells++;
      }
    }
    return {grid: out, nonBgCells: nonBgCells};
  }

  /** Count pixels inside the top-left corner label box (`x=10..27, y=8..14`) that differ from the row background. */
  public static function countLabelInkPixels(png:DecodedPng):Int {
    final rowStride = 1 + png.width * 4;
    var ink = 0;
    for (y in 8...15) {
      final rowBase = y * rowStride + 1;
      final bgPx = rowBase + 5 * 4;
      final bgR = png.raw.get(bgPx);
      final bgG = png.raw.get(bgPx + 1);
      final bgB = png.raw.get(bgPx + 2);
      for (x in 10...28) {
        final px = rowBase + x * 4;
        final diff = Math.abs(png.raw.get(px) - bgR)
          + Math.abs(png.raw.get(px + 1) - bgG)
          + Math.abs(png.raw.get(px + 2) - bgB);
        if (diff > 24) ink++;
      }
    }
    return ink;
  }
}

@:test function headlessVisualRegressionAllVerticals():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final session = McpSession();
  defer session.dispose();

  final capturedFields:Array<JsonField> = [];
  final capturedGrids = Map<String, Bytes>();
  final totalCells = VisualRefHelpers.GRID_WIDTH * VisualRefHelpers.GRID_HEIGHT;
  final minNonBg = Math.ceil(totalCells * VisualRefHelpers.MIN_NON_BG_RATIO);

  for (spec in VisualRefHelpers.scenes) {
    final sourcePath = VisualRefHelpers.repoPath(spec.source);
    final outPath = Path.of(dir.path).join(spec.id + ".png").toString();
    final handler = MateriaCli.resolveHandler(sourcePath, null, session.catalog);
    if (handler == null) {
      Expect.that(false, 'No handler for scene "${spec.id}" ($sourcePath)');
      return;
    }
    final flags:Map<String, String> = [
      "out" => outPath,
      "width" => '${VisualRefHelpers.RENDER_WIDTH}',
      "height" => '${VisualRefHelpers.RENDER_HEIGHT}',
      "views" => "iso",
      "perspective" => "true",
      "backend" => "gpu"
    ];
    for (extra in spec.extraFlags) flags.set(extra.key, extra.value);
    final renderRes = handler.render(CliDocumentArgs(sourcePath, flags, []), session);
    Expect.that(renderRes.isOk(), 'Render failed for "${spec.id}": $renderRes');

    final pngBytes = Files.read(outPath).unwrap();
    final decoded = VisualRefHelpers.decodeRgbaPng(pngBytes);
    Expect.equal(decoded.width, VisualRefHelpers.RENDER_WIDTH);
    Expect.equal(decoded.height, VisualRefHelpers.RENDER_HEIGHT);

    final sample = VisualRefHelpers.downsampleRgbGrid(decoded);
    Expect.that(sample.nonBgCells >= minNonBg,
      'Scene "${spec.id}" appears blank (${sample.nonBgCells}/$totalCells non-background cells)');

    capturedGrids.set(spec.id, sample.grid);
    capturedFields.push(JsonField(spec.id, Text(Base64.encode(sample.grid))));
  }

  final refPath = VisualRefHelpers.repoPath("tools/mcp/tests/fixtures/visual_reference.json");
  if (Environment.variable("MATERIA_UPDATE_VISUAL_REFS") == "1") {
    final doc = JsonValue.Object(JsonObject.of([
      JsonField("grid", List([Integer(VisualRefHelpers.GRID_WIDTH), Integer(VisualRefHelpers.GRID_HEIGHT)])),
      JsonField("width", Integer(VisualRefHelpers.RENDER_WIDTH)),
      JsonField("height", Integer(VisualRefHelpers.RENDER_HEIGHT)),
      JsonField("scenes", JsonValue.Object(JsonObject.of(capturedFields)))
    ]));
    Files.writeText(refPath, Json.print(doc, "  ") + "\n").unwrap();
    return;
  }

  final refJson = Json.parse(Files.readText(refPath).unwrap()).unwrap();
  Expect.equal(refJson.field("grid")?.at(0)?.asInteger()?.toInt() ?? -1, VisualRefHelpers.GRID_WIDTH);
  Expect.equal(refJson.field("grid")?.at(1)?.asInteger()?.toInt() ?? -1, VisualRefHelpers.GRID_HEIGHT);
  final refScenes = refJson.field("scenes");
  Expect.that(refScenes != null, "visual_reference.json missing scenes object");

  for (spec in VisualRefHelpers.scenes) {
    final encoded = refScenes?.field(spec.id)?.asText();
    Expect.that(encoded != null, 'visual_reference.json missing scene "${spec.id}"');
    final expected = Base64.decode(encoded ?? "").unwrap();
    final actual = capturedGrids.get(spec.id);
    if (actual == null) {
      Expect.that(false, 'Missing captured grid for "${spec.id}"');
      return;
    }
    Expect.equal(expected.length, VisualRefHelpers.GRID_BYTES);
    Expect.equal(actual.length, VisualRefHelpers.GRID_BYTES);

    var sumDelta = 0.0;
    var maxDelta = 0;
    for (i in 0...VisualRefHelpers.GRID_BYTES) {
      final d = Math.abs(actual.get(i) - expected.get(i)).toInt();
      sumDelta += d;
      if (d > maxDelta) maxDelta = d;
    }
    final meanDelta = sumDelta / VisualRefHelpers.GRID_BYTES;
    Expect.that(meanDelta <= VisualRefHelpers.MAX_MEAN_DELTA && maxDelta <= VisualRefHelpers.MAX_CHANNEL_DELTA,
      'Visual regression in "${spec.id}": meanDelta=$meanDelta (max ${VisualRefHelpers.MAX_MEAN_DELTA}), '
      + 'maxDelta=$maxDelta (max ${VisualRefHelpers.MAX_CHANNEL_DELTA})');
  }
}

@:test function previewBatchGeneratorRendersSelectedTargets():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final repoRoot = VisualRefHelpers.findRepoRoot();
  final requested = ["house", "mounting-plate", "machine-cnc-router"];
  final result = MateriaCli.execute([
    "previews",
    "--out-dir",
    dir.path,
    "--root",
    repoRoot,
    "--only",
    requested.join(","),
    "--width",
    "240",
    "--height",
    "160",
    "--backend",
    "gpu"
  ]);
  Expect.that(result.isOk(), 'previews command failed: $result');

  final payload = Json.parse(result.unwrap()).unwrap();
  Expect.equal(payload.field("count")?.asInteger()?.toInt() ?? -1, requested.length);
  final rendered = payload.field("rendered")?.asList() ?? [];
  Expect.equal(rendered.length, requested.length);

  for (id in requested) {
    final entry = rendered.find(item -> item.field("id")?.asText() == id);
    Expect.that(entry != null, 'Missing rendered entry for "$id"');
    final outPath = entry?.field("outputPath")?.asText() ?? "";
    Expect.that(outPath != "" && Files.metadata(outPath).isOk(), 'Missing output PNG for "$id": $outPath');
    final pngBytes = Files.read(outPath).unwrap();
    final decoded = VisualRefHelpers.decodeRgbaPng(pngBytes);
    Expect.equal(decoded.width, 240);
    Expect.equal(decoded.height, 160);
    Expect.equal(VisualRefHelpers.countLabelInkPixels(decoded), 0);
    Expect.that((entry?.field("byteSize")?.asInteger()?.toInt() ?? 0) > 0);
  }
}

@:test function previewCatalogTargetsSourceExampleCatalogData():Void {
  final examples = PreviewBatchGenerator.exampleTargets();
  Expect.that(examples.length > 0, "Expected ExampleCatalogData document/design preview targets");
  Expect.that(examples.any(t -> t.id == "machine-cnc-router"), "Expected machine-cnc-router in exampleTargets()");
  Expect.that(examples.any(t -> t.id == "housing-t2"), "Expected housing-t2 in exampleTargets()");

  // Default target selection matches ExampleCatalogData.entries directly.
  final defaultTargets = PreviewBatchGenerator.selectTargets(null).unwrap();
  Expect.equal(defaultTargets.length, examples.length);
  for (i in 0...examples.length) Expect.equal(defaultTargets[i].id, examples[i].id);

  // --smoke selects the 6 cross-vertical smoke targets.
  final smoke = PreviewBatchGenerator.selectTargets(null, true).unwrap();
  Expect.equal(smoke.length, 6);
  Expect.equal(smoke.length, PreviewBatchGenerator.smokeTargets.length);
  for (i in 0...smoke.length) Expect.equal(smoke[i].id, PreviewBatchGenerator.smokeTargets[i].id);

  // --only resolves across both smokeTargets and exampleTargets(), deduplicating IDs.
  final mixed = PreviewBatchGenerator.selectTargets(["mounting-plate", "machine-cnc-router", "mounting-plate"])
    .unwrap();
  Expect.equal([for (t in mixed) t.id].join(","), "mounting-plate,machine-cnc-router");
  Expect.that(PreviewBatchGenerator.selectTargets(["does-not-exist"]).isErr());
  Expect.that(PreviewBatchGenerator.selectTargets([]).isErr());

  final help = MateriaCli.usage();
  Expect.that(help.contains("--smoke"), "Expected usage to document --smoke");
  Expect.that(help.contains("--catalog"), "Expected usage to document --catalog");
}

@:test function noLabelsFlagSuppressesCornerLabel():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final sourcePath = VisualRefHelpers.repoPath("cad/examples/mounting-plate.part.hxon");
  final withLabelsPath = Path.of(dir.path).join("with-labels.png").toString();
  final noLabelsPath = Path.of(dir.path).join("no-labels.png").toString();

  final session = McpSession();
  defer session.dispose();
  final handler = MateriaCli.resolveHandler(sourcePath, null, session.catalog);
  Expect.that(handler != null, 'No handler for $sourcePath');
  if (handler == null) return;

  final withLabelsRes = handler.render(CliDocumentArgs(sourcePath, [
    "out" => withLabelsPath,
    "width" => "240",
    "height" => "160",
    "views" => "iso",
    "perspective" => "true",
    "no-axes" => "true",
    "backend" => "cpu"
  ], []), session);
  Expect.that(withLabelsRes.isOk(), 'Render with labels failed: $withLabelsRes');

  final noLabelsRes = handler.render(CliDocumentArgs(sourcePath, [
    "out" => noLabelsPath,
    "width" => "240",
    "height" => "160",
    "views" => "iso",
    "perspective" => "true",
    "no-axes" => "true",
    "no-labels" => "true",
    "backend" => "cpu"
  ], []), session);
  Expect.that(noLabelsRes.isOk(), 'Render without labels failed: $noLabelsRes');

  final withLabelsInk =
    VisualRefHelpers.countLabelInkPixels(VisualRefHelpers.decodeRgbaPng(Files.read(withLabelsPath).unwrap()));
  final noLabelsInk =
    VisualRefHelpers.countLabelInkPixels(VisualRefHelpers.decodeRgbaPng(Files.read(noLabelsPath).unwrap()));
  Expect.that(withLabelsInk > 0, 'Expected visible ISO label ink pixels, got $withLabelsInk');
  Expect.equal(noLabelsInk, 0);
}

@:test function sweepFramesNoLabelsFlagSuppressesCornerLabel():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final sourcePath = VisualRefHelpers.repoPath("machines/xyz-stage/xyz-stage.assembly.hxon");
  final withLabelsPath = Path.of(dir.path).join("sweep-with-labels.png").toString();
  final noLabelsPath = Path.of(dir.path).join("sweep-no-labels.png").toString();

  final session = McpSession();
  defer session.dispose();
  final handler = MateriaCli.resolveHandler(sourcePath, null, session.catalog);
  Expect.that(handler != null, 'No handler for $sourcePath');
  if (handler == null) return;

  final withLabelsRes = handler.render(CliDocumentArgs(sourcePath, [
    "out" => withLabelsPath,
    "sweep-frames" => "2",
    "width" => "480",
    "height" => "200",
    "views" => "iso",
    "perspective" => "true",
    "no-axes" => "true",
    "backend" => "cpu"
  ], []), session);
  Expect.that(withLabelsRes.isOk(), 'Sweep render with labels failed: $withLabelsRes');

  final noLabelsRes = handler.render(CliDocumentArgs(sourcePath, [
    "out" => noLabelsPath,
    "sweep-frames" => "2",
    "width" => "480",
    "height" => "200",
    "views" => "iso",
    "perspective" => "true",
    "no-axes" => "true",
    "no-labels" => "true",
    "backend" => "cpu"
  ], []), session);
  Expect.that(noLabelsRes.isOk(), 'Sweep render without labels failed: $noLabelsRes');

  final withLabelsInk =
    VisualRefHelpers.countLabelInkPixels(VisualRefHelpers.decodeRgbaPng(Files.read(withLabelsPath).unwrap()));
  final noLabelsInk =
    VisualRefHelpers.countLabelInkPixels(VisualRefHelpers.decodeRgbaPng(Files.read(noLabelsPath).unwrap()));
  Expect.that(withLabelsInk > 0, 'Expected visible sweep label ink pixels, got $withLabelsInk');
  Expect.equal(noLabelsInk, 0);
}

@:test function blueprintExportResultReportsClampedDimensionsAndViews():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final asmPath = VisualRefHelpers.repoPath("machines/xyz-stage/xyz-stage.assembly.hxon");
  final clampedPng = Path.of(dir.path).join("clamped.png").toString();
  final cliPng = Path.of(dir.path).join("cli-orbit.png").toString();

  final session = McpSession();
  defer session.dispose();

  final exportRes = session.blueprint.export(BlueprintExportRequest("render_png", clampedPng, asmPath,
    width: 100, height: 100, backend: "cpu")).unwrap();
  Expect.equal(exportRes.width ?? -1, 160);
  Expect.equal(exportRes.height ?? -1, 120);
  Expect.equal((exportRes.views ?? []).join(","), "FRONT,TOP,RIGHT,ISO");
  final decodedClamped = VisualRefHelpers.decodeRgbaPng(Files.read(clampedPng).unwrap());
  Expect.equal(decodedClamped.width, 160);
  Expect.equal(decodedClamped.height, 120);

  final cliRes = Json.parse(MateriaCli.execute([
    "render",
    asmPath,
    "--out",
    cliPng,
    "--width",
    "240",
    "--height",
    "180",
    "--azimuth",
    "30",
    "--elevation",
    "25",
    "--backend",
    "cpu"
  ]).unwrap()).unwrap();
  Expect.equal(cliRes.field("width")?.asInteger()?.toInt() ?? 0, 240);
  Expect.equal(cliRes.field("height")?.asInteger()?.toInt() ?? 0, 180);
  final cliViews = [for (v in (cliRes.field("views")?.asList() ?? [])) v.asText() ?? ""];
  Expect.equal(cliViews.join(","), "AZ 30 EL 25");
  final decodedCli = VisualRefHelpers.decodeRgbaPng(Files.read(cliPng).unwrap());
  Expect.equal(decodedCli.width, 240);
  Expect.equal(decodedCli.height, 180);
}
