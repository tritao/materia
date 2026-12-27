"""Haxe records and strict MessagePack payload entry points."""

from __future__ import annotations

from pathlib import Path
from typing import Any

from ..model import Schema
from .common import haxe_type, lower_camel

def _default_expr(type_name: str, enum_names: set[str]) -> str:
    if type_name in {"u32", "u64", "i64"}:
        return "Int64.ofInt(0)"
    if type_name in {"f32", "f64"}:
        return "0.0"
    if type_name == "bytes":
        return "Bytes.alloc(0)"
    return "0"


def _wrap_line(line: str, indent: str = "    ", limit: int = 120) -> list[str]:
    if len(line) <= limit:
        return [line]
    # Keep formatting deterministic with haxeon fmt (120-column, 2-space indent).
    if " || " in line and ") throw " in line:
        prefix, throw_part = line.split(") throw ", 1)
        if "Int64.compare(" in prefix:
            first, second = prefix.split(" || ", 1)
            if ", " in second:
                s1, s2 = second.rsplit(", ", 1)
                return [
                    f"{first} || {s1},",
                    f"{indent}  {s2}) {{",
                    f"{indent}  throw {throw_part}",
                    f"{indent}}}",
                ]
        first, second = prefix.split(" || ", 1)
        return [first, f"{indent}  || {second}) {{", f"{indent}  throw {throw_part}", f"{indent}}}"]
    if ") throw " in line and ", " in line:
        prefix, throw_part = line.split(") throw ", 1)
        p1, p2 = prefix.rsplit(", ", 1)
        return [f"{p1},", f"{indent}  {p2}) {{", f"{indent}  throw {throw_part}", f"{indent}}}"]
    return [line]


def haxe_files(schema: Schema, normalized_schema: dict[str, Any], *, root: Path, package: str, codec_name: str, constants_name: str, schema_label: str, codec_comment: str) -> dict[Path, str]:
    output: dict[Path, str] = {}
    haxe_root = root
    enum_names = {enum.name for enum in schema.enums}
    for enum in schema.enums:
        lines = [
            f"package {package};",
            "",
            f"/** Generated from {schema_label}. Do not edit by hand. */",
            f"class {enum.name} {{",
        ]
        for item in enum.values:
            lines.append(f"  public static inline final {lower_camel(item.name)}:Int = {item.value};")
        lines.extend(["}", ""])
        output[haxe_root / f"{enum.name}.hx"] = "\n".join(lines)
    if normalized_schema["constants"]:
        lines = [
            f"package {package};",
            "",
            f"/** Generated from {schema_label}. Do not edit by hand. */",
            f"class {constants_name} {{",
        ]
        for name, constant in normalized_schema["constants"].items():
            lines.append(f"  public static inline final {lower_camel(name)}:Int = {constant['value']};")
        lines.extend(["}", ""])
        output[haxe_root / f"{constants_name}.hx"] = "\n".join(lines)
    for message in schema.messages:
        fields = normalized_schema["messages"][message.name]["fields"]
        used_types = {f["type"] for f in fields}
        imports = []
        if used_types & {"u32", "u64", "i64"}:
            imports.append("std.Int64")
        if "bytes" in used_types:
            imports.append("std.bytes.Bytes")
        lines = [f"package {package};", ""]
        lines += [f"import {item};" for item in sorted(imports)]
        lines += [f"/** Generated from {schema_label}. Do not edit by hand. */", f"@:wire class {message.name} {{"]
        for field in fields:
            name = lower_camel(field["name"])
            lines.append(f"  @:id({field['id']}) public var {name}:{haxe_type(field['type'])};")
        lines.extend(["", "  public function new() {"])
        for field in fields:
            name = lower_camel(field["name"])
            lines.append(f"    {name} = {_default_expr(field['type'], enum_names)};")
        lines.extend(["  }", "}", ""])
        output[haxe_root / f"{message.name}.hx"] = "\n".join(lines)
    output[haxe_root / f"{codec_name}.hx"] = haxe_codec_file(normalized_schema, package=package, codec_name=codec_name, codec_comment=codec_comment)
    return output


def haxe_codec_file(norm: dict[str, Any], *, package: str, codec_name: str, codec_comment: str) -> str:
    messages = norm["messages"]
    enum_storage = {name: item["underlying"] for name, item in norm["enums"].items()}
    imports = sorted([
        "std.Int64",
        "std.bytes.Bytes",
        "std.wire.MessagePack",
        "std.wire.MessagePackReader",
        "std.wire.WireFailure",
    ])
    lines = [
        f"package {package};",
        "",
        *(f"import {item};" for item in imports),
        "",
        codec_comment,
        f"class {codec_name} {{",
    ]

    for message_name, message in messages.items():
        fields = message["fields"]
        value_name = "decoded"
        validate_name = f"validate{message_name}"
        lines.extend([
            f"  public static function encode{message_name}(value:{message_name}):Bytes {{",
            f"    {validate_name}(value);",
            "    return MessagePack.encode(value);",
            "  }",
            "",
            f"  public static function decode{message_name}(bytes:Bytes):{message_name} {{",
            f"    validateKeys(bytes, \"{message_name}\", {[field['id'] for field in fields]});",
            f"    final {value_name}:{message_name} = switch MessagePack.decode<{message_name}>(bytes) {{",
            "      case Ok(value): value;",
            "      case Err(error): throw WireFailure(error);",
            "    };",
            f"    {validate_name}({value_name});",
            f"    return {value_name};",
            "  }",
            "",
            f"  static function {validate_name}(value:{message_name}):Void {{",
        ])
        for field in fields:
            name = lower_camel(field["name"])
            if field["constant"]:
                expected = field["value"]
                if field["type"] in {"i64", "u32"}:
                    compare = f"Int64.compare(value.{name}, Int64.parseString(\"{expected}\")) != 0"
                else:
                    compare = f"value.{name} != {expected}"
                lines.extend(_wrap_line(f"    if ({compare}) throw \"invalid constant field {message_name}.{field['name']}\";"))

            typ = enum_storage.get(field["type"], field["type"])
            condition = None
            if typ in {"u8", "u16"}:
                high = 2 ** (8 if typ == "u8" else 16) - 1
                condition = f"value.{name} < 0 || value.{name} > {high}"
            elif typ == "u32":
                condition = (f"Int64.compare(value.{name}, Int64.ofInt(0)) < 0 || "
                             f"Int64.compare(value.{name}, Int64.make(0, -1)) > 0")
            elif typ in {"i8", "i16", "i32"}:
                bits = int(typ[1:])
                condition = f"value.{name} < {-2 ** (bits - 1)} || value.{name} > {2 ** (bits - 1) - 1}"
            elif typ == "i64" and field["nonnegative"]:
                condition = f"Int64.compare(value.{name}, Int64.ofInt(0)) < 0"
            if field["nonnegative"] and typ != "i64":
                condition = f"({condition}) || value.{name} < 0" if condition else f"value.{name} < 0"
            if condition:
                lines.extend(_wrap_line(f"    if ({condition}) throw \"{message_name}.{field['name']} is out of range\";"))
        lines.extend(["  }", ""])

    lines.extend([
        "  static function validateKeys(bytes:Bytes, message:String, required:Array<Int>):Void {",
        "    final reader = MessagePackReader(bytes);",
        "    reader.readMapHeader();",
        "    final seen:Array<Int> = [];",
        "    while (reader.hasItem()) {",
        "      final key = reader.readInt();",
        "      if (key < 0) throw 'negative field ID $key in $message';",
        "      if (seen.contains(key)) throw 'duplicate field ID $key in $message';",
        "      seen.push(key);",
        "      reader.skip();",
        "    }",
        "    for (id in required) {",
        "      if (!seen.contains(id)) throw 'missing required field ID $id in $message';",
        "    }",
        "    if (!reader.atEnd()) throw 'trailing bytes after $message';",
        "  }",
        "}",
        "",
    ])
    return "\n".join(lines)
