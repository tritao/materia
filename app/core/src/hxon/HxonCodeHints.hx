package app.core.hxon;

import std.bytes.Bytes;
import std.document.Block;
import std.document.Document;
import std.document.DocumentVariant;
import std.document.Field;
import std.document.ImportResolver;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.json.Json;
import std.schema.Binding;
import std.schema.FieldProvenance;
import std.schema.HxonAssist;
import std.schema.HxonAssist.HxonCodeBlock as AssistBlock;
import std.schema.HxonAssist.HxonCompletionItem;
import std.schema.HxonAssist.HxonHover;
import std.schema.HxonAssist.HxonScan;
import std.schema.HxonAssist.HxonToken;
import std.schema.Schema;

/** Type-erased read-only view over a `std.schema.Binding<T>` for hover formula evaluation in `HxonCodeHints`. */
interface HxonBoundDocument {
  public var document:Document {
    get;
  }
  public var context:Context {
    get;
  }
  function fieldProvenance(block:Block, name:String):Null<FieldProvenance>;
  function key(block:Block):Null<String>;
  function resolveValue(path:String):Result<Value, String>;
}

private class BoundDocumentAdapter<T> implements HxonBoundDocument {
  public var document:Document {
    get return binding.document;
  }
  public var context:Context {
    get return binding.context;
  }

  public function new(final binding:Binding<T>) {}

  public function fieldProvenance(block:Block, name:String):Null<FieldProvenance>
    return binding.fieldProvenance(block, name);

  public function key(block:Block):Null<String> return binding.key(block);

  public function resolveValue(path:String):Result<Value, String>
    return binding.model.resolve(path).mapErr(e -> '$e');
}

/** What the Code panel says about the text under the pointer. */
struct HxonHint implements Equatable {
  public final title:String;
  public final detail:String = "";
}

/** One text that the schema allows at the caret. */
struct HxonSuggestion {
  public final label:String;
  public final text:String;
  public final detail:Null<String> = null;
  public final doc:Null<String> = null;
}

/** What can be written at the caret. A suggestion replaces the codepoints from `start` to `end`. */
struct HxonCompletion {
  public final title:String;
  public final start:Int;
  public final end:Int;
  public final items:Array<HxonSuggestion>;
}

/**
 * UI adapter over `std.schema.HxonAssist` for Materia's Code panel.
 *
 * Delegates HXON scanning, completion, hover, `#id.field`, `min`/`max`/unit bounds, and cross-file
 * `import "..."` resolution to `std.schema.HxonAssist`, enriching applied Building documents with
 * evaluated formula values and `DocumentVariant` file provenance.
 */
class HxonCodeHints {
  static inline final MAX_VALUES = 6;

  /** Wrap any typed `std.schema.Binding<T>` for formula hover evaluation without domain coupling. */
  public static function bind<T>(binding:Binding<T>):HxonBoundDocument
    return BoundDocumentAdapter(binding);

  final binding:Null<HxonBoundDocument>;
  final variant:Null<DocumentVariant>;
  final importResolver:Null<ImportResolver>;
  final sourcePath:Null<String>;
  var cachedScan:Null<HxonScan>;

  public function new(final index:HxonCodeIndex, final schema:Schema, ?binding:HxonBoundDocument,
      ?variant:DocumentVariant,
      ?importResolver:ImportResolver, ?sourcePath:String) {
    this.binding = binding;
    this.variant = variant;
    this.importResolver = importResolver;
    this.sourcePath = sourcePath;
  }

  function scanned():HxonScan {
    final current = cachedScan;
    if (current != null) return current;
    final next = HxonAssist.scan(index.source);
    cachedScan = next;
    return next;
  }

  // ---- Hover ----

  public function hover(offset:Int):Null<HxonHint> {
    final source = index.source;
    final byteOffset = HxonCodeIndex.toByteOffset(source, offset);
    final bound = binding;
    if (bound != null && bound.document.files.length > 0 && bound.document.files[0].text == source)
      return hoverApplied(bound, offset, byteOffset);
    return hoverAssist(source, offset, byteOffset);
  }

  function hoverApplied(bound:HxonBoundDocument, offset:Int, byteOffset:Int):Null<HxonHint> {
    final doc = bound.document;
    final mainFile = doc.files[0];

    // 1. `#id.field` reference path via HxonAssist.
    if (HxonAssist.referencePathAt(doc, mainFile, byteOffset) != null) {
      final assist = HxonAssist.hoverInDocument(doc, mainFile, byteOffset, schema, null, fileNameOf, sourcePath ?? "");
      if (assist != null) return fromAssistHover(assist, false);
    }

    // 2. `#id` reference or block header ID via HxonAssist.
    final identity = HxonAssist.identityAt(doc, mainFile, byteOffset);
    if (identity != null) {
      final isRef = doc.references.exists(r -> r.file == mainFile && HxonAssist.touches(byteOffset, r.start, r.end));
      final target = doc.byId(identity.id);
      if (target == null) return HxonHint(title: 'Unresolved reference #${identity.id}');
      if (isRef) return referenceHint(doc, target);
      return blockHint(bound, target);
    }

    // 3. Field inside `defaults KIND` block.
    for (rule in HxonAssist.defaultBlocks(doc)) {
      if (rule.file != mainFile) continue;
      final field = fieldAtByte(rule, byteOffset);
      if (field != null) {
        final path = blockPathIn(doc, mainFile, rule);
        final file = origin(path, field);
        return HxonHint(title: '${field.name} = ${oneLine(field.text())}',
          detail: joined([
            "default for every " + rule.kind + (file == "" ? "" : " in " + file),
            ruleSummary(rule.kind, field.name)
          ]));
      }
    }

    // 4. Field or block header inside a regular block.
    for (block in HxonAssist.documentBlocks(doc)) {
      if (block.file != mainFile) continue;
      final field = fieldAtByte(block, byteOffset);
      if (field != null) {
        // Legacy quoted ID in a reference field (e.g. `partition = "e0"`).
        final token = index.tokenAt(offset);
        if (token != null && token.kind == Reference && token.target != null) {
          final target = doc.byId(token.target);
          return target == null ? HxonHint(title: 'Unresolved reference #${token.target}')
            : referenceHint(doc, target);
        }
        final path = blockPathIn(doc, mainFile, block);
        final file = origin(path, field);
        final hidden = block.inherited(field.name);
        return HxonHint(title: '${field.name} = ${oneLine(field.text())}${evaluated(bound, block, field)}',
          detail: joined([
            file == "" ? "set here" : "set in " + file,
            hidden == null ? "" : 'instead of ${oneLine(hidden.text())} from defaults ${block.kind}',
            ruleSummary(block.kind, field.name)
          ]));
      }
      final headerEnd = blockHeaderEnd(block);
      if (HxonAssist.touches(byteOffset, block.start, headerEnd)) return blockHint(bound, block);
    }

    // 5. Fallback for legacy quoted reference token outside standard field match.
    final token = index.tokenAt(offset);
    if (token != null && token.kind == Reference && token.target != null) {
      final target = doc.byId(token.target);
      return target == null ? HxonHint(title: 'Unresolved reference #${token.target}')
        : referenceHint(doc, target);
    }
    return null;
  }

  function hoverAssist(source:String, offset:Int, byteOffset:Int):Null<HxonHint> {
    final token = index.tokenAt(offset);
    if (token != null && token.kind == Comment) return null;

    // Legacy quoted reference or `#id` reference check.
    final isRefToken = token != null && token.kind == Reference && token.target != null;
    final assist = HxonAssist.hover(source, byteOffset, schema, importResolver, sourcePath);
    if (assist != null) {
      if (isRefToken) return fromAssistReferenceHover(assist);
      return fromAssistHover(assist, false);
    }

    // Unresolved `#id` or legacy quoted reference (also covers broken/unparseable drafts).
    if (isRefToken && token != null && token.target != null) {
      final targetId = token.target;
      final found = findScannedBlock(source, targetId);
      if (found == null) return HxonHint(title: 'Unresolved reference #$targetId');
      final mainPath = sourcePath ?? "";
      final loc = found.file != "" && found.file != mainPath
        ? '${fileNameOf(found.file)}:${found.line}:${found.column}' : "";
      return HxonHint(title: prettyAssistBlock(found) + "  ·  Ctrl-click to jump", detail: loc);
    }

    // Broken/unparseable draft fallback using HxonAssist.scan + schema field rules.
    var cursor = scanned().at(byteOffset);
    if (cursor.token == null) {
      final bytes = Bytes.ofString(source);
      if (byteOffset < bytes.length && HxonScan.wordCharacter(bytes.get(byteOffset)))
        cursor = scanned().at(byteOffset + 1);
    }
    return switch cursor.place {
      case Value(kind, name) if (kind != null && name != null):
        final detail = ruleSummary(kind, name);
        detail == "" ? null : HxonHint(title: '$kind.$name', detail:);
      case Item(frame) if (frame.kind != null && cursor.token != null && cursor.token.type == Word):
        final kind = frame.kind;
        final name = cursor.token.text;
        kind != null && schema.fieldRule(kind, name) != null
          ? HxonHint(title: '$kind.$name', detail: ruleSummary(kind, name)) : null;
      default: null;
    };
  }

  function fromAssistReferenceHover(assist:HxonHover):HxonHint {
    final fields = extractCodeFields(assist.doc);
    final loc = assist.detail == null ? "" : formatLocationDetail(assist.detail);
    return HxonHint(title: prettyRawHeader(assist.title) + "  ·  Ctrl-click to jump",
      detail: joined(fields.concat(loc == "" ? [] : [loc])));
  }

  function fromAssistHover(assist:HxonHover, isReference:Bool):HxonHint {
    final title = if (isReference) prettyRawHeader(assist.title) + "  ·  Ctrl-click to jump" else if (assist.title
      .contains(" = ") || assist.title.startsWith("#")) assist.title else prettyRawHeader(assist.title);
    final parts:Array<String> = [];
    if (assist.detail != null && assist.detail != "") parts.push(assist.detail);
    final docSummary = flattenAssistDoc(assist.doc);
    if (docSummary != "") parts.push(docSummary);
    return HxonHint(title:, detail: joined(parts));
  }

  function referenceHint(doc:Document, target:Block):HxonHint {
    final fields = [
      for (field in target.fields.slice(0, MAX_VALUES)) '${field.name} = ${oneLine(field.text())}'
    ];
    final imported = doc.files.length > 0 && target.file != doc.files[0];
    if (imported) {
      final at = target.range().from();
      final name = fileNameOf(target.file.path);
      fields.push('${name == "" ? target.file.path : name}:${at.line}:${at.column}');
    }
    return HxonHint(title: prettyBlockHeader(target) + "  ·  Ctrl-click to jump", detail: joined(fields));
  }

  function blockHint(bound:HxonBoundDocument, block:Block):HxonHint {
    final doc = bound.document;
    final mainFile = doc.files[0];
    final path = blockPathIn(doc, mainFile, block);
    return HxonHint(title: prettyBlockHeader(block), detail: effectiveValues(bound, block, path));
  }

  /** The values that the block does not set itself, with where each comes from. The defaults of the schema go last. */
  function effectiveValues(bound:HxonBoundDocument, block:Block, path:Array<Block>):String {
    final rule = schema.rule(block.kind);
    if (rule == null) return "";
    final given:Array<String> = [];
    final plain:Array<String> = [];
    function add(to:Array<String>, name:String, value:String, source:String):Void
      if (value != '""') to.push('$name = $value ($source)');
    final type = switch block.field("type")?.expression {
      case Text(id), Reference(id): bound.document.byId(id);
      default: null;
    };
    for (name in rule.fields.keys()) {
      switch bound.fieldProvenance(block, name) {
        case Inherited(field, scope):
          final holder = path.findIndex(outer -> outer.defaults.contains(scope));
          final file = origin(path.slice(0, holder + 1).concat([scope]), field);
          given.push('$name = ${oneLine(field.text())} (defaults ${scope.kind}, line ${field.range().from().line}'
            + (file == "" ? ")" : ' of $file)'));
        case Contextual(_):
          if (type?.field(name) == null) add(plain, name, effective(bound, block, name), "schema default");
          else add(given, name, effective(bound, block, name), 'from ${type?.kind} #${type?.id}');
        case SchemaDefault(_):
          add(plain, name, effective(bound, block, name), "schema default");
        case Explicit(_), null:
      }
    }
    final all = given.concat(plain);
    final rest = all.length - MAX_VALUES;
    return joined(all.slice(0, MAX_VALUES)) + (rest > 0 ? '  ·  $rest more' : "");
  }

  /** The value of a formula. A literal says it already. */
  function evaluated(bound:HxonBoundDocument, block:Block, field:Field):String return switch field.expression {
    case Text(_), Boolean(_), Decimal(_, _), Negative(Decimal(_, _)), Nil, Reference(_), Items(_): "";
    default: " → " + effective(bound, block, field.name);
  };

  /** The value the document works with, wherever it comes from. */
  function effective(bound:HxonBoundDocument, block:Block, name:String):String {
    final key = bound.key(block);
    return key == null ? "?" : switch bound.resolveValue(key + "." + name) {
      case Ok(value): valueText(bound, value);
      case Err(_): "?";
    };
  }

  function valueText(bound:HxonBoundDocument, value:Value):String return switch value {
    case Number(amount, dimension):
      final unit = Units.canonicalSuffix(bound.context, dimension);
      '${(amount * 1000).round() / 1000}' + (dimension == "" ? "" : unit ?? " " + dimension);
    case Text(text): oneLine(Json.print(Text(text)));
    case Boolean(on): on ? "true" : "false";
    case Nil: "null";
    case List(items): oneLine("[" + [for (item in items) valueText(bound, item)].join(", ") + "]");
    case Record(_): "{…}";
  }

  function origin(path:Array<Block>, field:Field):String return variant?.fieldSource(path, field)?.fileName() ?? "";

  /** Single-line schema field summary built on `HxonAssist.fieldDetail` and `HxonAssist.defaultText`. */
  function ruleSummary(kind:String, name:String):String {
    final rule = schema.fieldRule(kind, name);
    if (rule == null) return schema.rule(kind) == null ? "" : '$kind has no field $name';
    final target = Schema.referenceKind(rule.type);
    final values = rule.values;
    final detail = HxonAssist.fieldDetail(rule);
    final type = if (values != null) "one of " + [for (v in values) v == "" ? '""' : v].join(", ");
    else if (target != null) {
      (rule.type.contains("List<") ? "references to " : "reference to ")
        + (target == "" ? "any block" : target);
    }
    else {
      detail.replace("quantity:", "");
    }
    final fallback = HxonAssist.defaultText(schema, kind, name);
    return joined([type, fallback == null ? "" : 'default ${oneLine(fallback)}', rule.description ?? ""]);
  }

  function findScannedBlock(source:String, id:String):Null<AssistBlock> {
    for (block in HxonAssist.blocks(source, importResolver, sourcePath, importResolver != null)) {
      if (block.id == id) return block;
    }
    return null;
  }

  // ---- Completion ----

  /** The fields, blocks, values, references, or `#id.field` properties offered at `offset` (codepoints). */
  public function complete(offset:Int):Null<HxonCompletion> {
    final source = index.source;
    final byteOffset = HxonCodeIndex.toByteOffset(source, offset);
    final scan = scanned();
    var queryOffset = byteOffset;
    var cursor = scan.at(byteOffset);
    // Allow re-picking another choice when the caret sits right after a closed quoted string value.
    if (cursor.place == Nowhere && byteOffset > 0) {
      final bytes = Bytes.ofString(source);
      if (bytes.get(byteOffset - 1) == "\"".code) {
        final inside = scan.at(byteOffset - 1);
        if (inside.token != null && inside.token.type == Text && inside.token.end == byteOffset
          && inside.place.match(Value(_, _))) {
          queryOffset = byteOffset - 1;
          cursor = inside;
        }
      }
    }

    final raw = HxonAssist.complete(source, queryOffset, schema, importResolver, sourcePath);
    if (raw.length == 0) return null;

    final token = cursor.token;
    final openText = token != null && token.type == Text && (token.text == "\"" || !token.text.endsWith("\""));
    final start = HxonCodeIndex.toCodepointOffset(source, raw[0].replaceStart);
    final end = HxonCodeIndex.toCodepointOffset(source, openText ? byteOffset : raw[0].replaceEnd);

    final inBlockBody = switch cursor.place {
      case Item(frame) if (frame.kind != null): true;
      default: false;
    };
    final title = switch cursor.place {
      case Value(kind, name) if (kind != null && name != null): '$kind.$name';
      case Value(_, _): "Value";
      case ReferenceField(id): '#$id.';
      case Defaults: "defaults";
      case Item(frame): frame.kind == null ? schema.root : "Add to " + frame.kind;
      case Nowhere: "";
    };

    final required:Array<HxonSuggestion> = [];
    final rest:Array<HxonSuggestion> = [];
    for (item in raw) {
      final suggestion = toSuggestion(item, inBlockBody);
      if (item.kind == Field && item.detail != null && item.detail.contains("required")) required.push(suggestion);
      else rest.push(suggestion);
    }
    final fitting = matching(required.concat(rest), token, byteOffset);
    return fitting.length == 0 ? null : HxonCompletion(title:, start:, end:, items: fitting);
  }

  static function toSuggestion(item:HxonCompletionItem, inBlockBody:Bool):HxonSuggestion return switch item.kind {
    case Field:
      HxonSuggestion(label: item.label, text: item.insertText, detail: item.detail, doc: item.doc);
    case Block:
      inBlockBody
        ? HxonSuggestion(label: '${item.label} { }', text: '${item.insertText} ', detail: item.detail,
        doc: item.doc)
        : HxonSuggestion(label: item.label, text: item.insertText, detail: item.detail, doc: item.doc);
    case Value:
      HxonSuggestion(label: item.label == "" ? '""' : item.label, text: item.insertText, detail: item.detail,
        doc: item.doc);
    case Reference:
      final labelSuffix = extractReferenceLabel(item.detail);
      final display = labelSuffix == "" ? item.label : '${item.label} $labelSuffix';
      final detail = if (item.doc == null) item.detail else if (item.detail == null) item.doc
        else '${item.detail} (${item.doc})';
      HxonSuggestion(label: display, text: item.insertText, detail:, doc: item.doc);
  };

  /** What is typed narrows the list. A complete choice shows the others instead, so that it can be changed. */
  static function matching(items:Array<HxonSuggestion>, token:Null<HxonToken>,
      byteOffset:Int):Array<HxonSuggestion> {
    if (token == null) return items;
    if (items.exists(item -> item.text.trim() == token.text))
      return items.filter(item -> item.text.trim() != token.text);
    final raw = Bytes.ofString(token.text);
    final prefixLen = (byteOffset - token.start).max(0).min(raw.length);
    final prefix = raw.getString(0, prefixLen).toLowerCase();
    return items.filter(item -> item.text.toLowerCase().startsWith(prefix));
  }

  // ---- Formatting Helpers ----

  static function fieldAtByte(block:Block, byteOffset:Int):Null<Field>
    return block.fields.find(field -> {
      final range = field.range();
      return HxonAssist.touches(byteOffset, range.start, range.end);
    });

  static function blockHeaderEnd(block:Block):Int {
    var end = block.start + block.kind.byteLength();
    final idRange = block.idRange();
    if (idRange != null && idRange.end > end) end = idRange.end;
    final bodyLimit = if (block.fields.length > 0) block.fields[0].start else if (block.children.length > 0)
      block.children[0].start else block.range().end;
    return end.min(bodyLimit);
  }

  static function blockPathIn(doc:Document, mainFile:std.document.SourceFile, target:Block):Array<Block> {
    final path:Array<Block> = [];
    function enter(blocks:Array<Block>):Bool {
      for (item in blocks) {
        if (item == target) {
          path.push(item);
          return true;
        }
        if (item.file != mainFile) continue;
        path.push(item);
        if (enter(item.children) || enter(item.defaults)) return true;
        path.pop();
      }
      return false;
    }
    if (!enter(doc.roots)) _ = enter(mainFile.defaultBlocks());
    return path;
  }

  static function prettyBlockHeader(block:Block):String {
    final label = block.labels.length > 0 ? block.labels[0] : "";
    return block.kind + (label == "" ? "" : " " + label) + (block.id == null ? "" : "  #" + block.id);
  }

  static function prettyAssistBlock(block:AssistBlock):String {
    final label = block.labels.length > 0 ? block.labels[0] : "";
    return block.kind + (label == "" ? "" : " " + label) + (block.id == null ? "" : "  #" + block.id);
  }

  /** Convert HxonAssist's `kind "Label" #id` header into the compact UI label `kind Label  #id`. */
  static function prettyRawHeader(raw:String):String {
    final firstSpace = raw.splitOnce(" ");
    if (firstSpace == null) return raw;
    final kind = firstSpace.before;
    var rest = firstSpace.after.trim();
    var idPart = "";
    final hashSplit = rest.splitOnceLast(" #");
    if (hashSplit != null && !hashSplit.after.contains("\"")) {
      idPart = "#" + hashSplit.after;
      rest = hashSplit.before.trim();
    } else if (rest.startsWith("#")) {
      idPart = rest;
      rest = "";
    }
    final label = rest == "" ? "" : switch Json.parse(rest) {
      case Ok(Text(s)): s;
      default: rest;
    };
    return kind + (label == "" ? "" : " " + label) + (idPart == "" ? "" : "  " + idPart);
  }

  static function extractReferenceLabel(detail:Null<String>):String {
    if (detail == null) return "";
    final split = detail.splitOnce(" ");
    if (split == null) return "";
    return switch Json.parse(split.after) {
      case Ok(Text(s)): s;
      default: split.after;
    };
  }

  static function extractCodeFields(doc:String):Array<String> {
    final out:Array<String> = [];
    var inFence = false;
    for (line in doc.split("\n")) {
      final trimmed = line.trim();
      if (trimmed.startsWith("```")) {
        inFence = !inFence;
        continue;
      }
      if (!inFence || trimmed == "" || trimmed.endsWith("{") || trimmed == "}" || trimmed == "…") continue;
      if (trimmed.contains(" = ")) out.push(trimmed);
      if (out.length >= MAX_VALUES) break;
    }
    return out;
  }

  static function flattenAssistDoc(doc:String):String {
    final out:Array<String> = [];
    var inFence = false;
    for (line in doc.split("\n")) {
      final trimmed = line.trim();
      if (trimmed.startsWith("```")) {
        inFence = !inFence;
        continue;
      }
      if (inFence || trimmed == "") continue;
      var clean = trimmed.removePrefix("- ").replace("`", "");
      if (clean.contains("one of \"")) clean = clean.replace("\"", "");
      out.push(clean);
      if (out.length >= MAX_VALUES) break;
    }
    return joined(out);
  }

  static function formatLocationDetail(loc:String):String {
    final normalized = loc.replace("\\", "/");
    return normalized.splitOnceLast("/")?.after ?? normalized;
  }

  static function fileNameOf(path:String):String {
    if (path == "") return "";
    final normalized = path.replace("\\", "/");
    return normalized.splitOnceLast("/")?.after ?? normalized;
  }

  static function joined(parts:Array<String>):String return parts.filter(part -> part != "").join("  ·  ");

  static function oneLine(text:String):String {
    final line = text.split("\n").map(part -> part.trim()).join(" ");
    return line.codePointCount() <= 60 ? line : HxonCodeIndex.slice(line, 0, 59) + "…";
  }
}
