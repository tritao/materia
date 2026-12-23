"""Allocation-free Rust codecs for fixed packed layouts only."""

from __future__ import annotations

from typing import Any

from ..model import Schema


def _variant(name: str) -> str:
    return "".join(part[:1].upper() + part[1:] for part in name.split("_"))


def _constrained(item: dict[str, Any]) -> list[dict[str, Any]]:
    return [f for f in item["fields"] if set(f) - {"name", "type", "length"}]


def _violation(field: dict[str, Any], enums: dict[str, list[int]], arrays: set[str]) -> str:
    """Rust condition that is true when the field breaks its constraint."""
    name, typ, array = field["name"], field["type"], field["name"] in arrays
    def test(value: str, body: str) -> str:
        return (f"self.{name}.iter().any(|&v| {body.replace('@', 'v')})" if array
                else body.replace("@", f"self.{name}"))
    if "range" in field:
        low, high = field["range"]
        return test(name, f"!({low}..={high}).contains(&@)")
    if "mask" in field:
        return test(name, f"@ & !{field['mask']}{typ} != 0")
    if "zero" in field:
        return test(name, "@ != 0")
    if "enum" in field:
        values = sorted(enums[field["enum"]])
        ranges: list[str] = []
        start = end = values[0]
        for v in values[1:]:
            if v == end + 1:
                end = v
            else:
                ranges.append(f"{start}..={end}" if end - start >= 2 else " | ".join(str(x) for x in range(start, end + 1)))
                start = end = v
        ranges.append(f"{start}..={end}" if end - start >= 2 else " | ".join(str(x) for x in range(start, end + 1)))
        members = " | ".join(ranges)
        return test(name, f"!matches!(@, {members})")
    end = f"self.{name}.iter().position(|&b| b == 0).unwrap_or(self.{name}.len())"
    return (f"{{ let end = {end}; self.{name}[..end].iter().any(|&b| !(32..=126).contains(&b)) "
            f"|| self.{name}[end..].iter().any(|&b| b != 0) }}")


def render(schema: Schema, norm: dict[str, Any]) -> str:
    constrained = any(_constrained(item) for item in norm["packed_structs"].values())
    error = "pub enum Error { ShortBuffer, WrongLength, Constraint(&'static str) }" if constrained else \
        "pub enum Error { ShortBuffer, WrongLength }"
    enums = {enum.name: [item.value for item in enum.values] for enum in schema.enums}
    lines = [
        "// Generated from a .wire.idl schema. Do not edit.",
        "", "#[derive(Clone, Copy, Debug, PartialEq, Eq)]",
        error, "",
    ]
    for constant in schema.constants:
        value = norm["constants"][constant.name]["value"]
        lines.append(f"pub const {constant.name}: {constant.type_name} = {value};")
    if schema.constants:
        lines.append("")
    for enum in schema.enums:
        lines.extend([f"#[repr({enum.underlying})]", "#[derive(Clone, Copy, Debug, PartialEq, Eq)]", f"pub enum {enum.name} {{"])
        lines.extend(f"    {_variant(item.name)} = {item.value}," for item in enum.values)
        lines.extend(["}", ""])
    for packed in schema.packed_structs:
        item = norm["packed_structs"][packed.name]
        array_fields = {field.name for field in packed.fields if field.type_ref.length is not None}
        lines.extend(["#[derive(Clone, Copy, Debug, PartialEq)]", f"pub struct {packed.name} {{"])
        for field in item["fields"]:
            typ = field["type"]
            if field["name"] in array_fields:
                typ = f"[{typ}; {field['length']}]"
            lines.append(f"    pub {field['name']}: {typ},")
        lines.extend(["}", "", f"impl {packed.name} {{", f"    pub const SIZE: usize = {item['size']};", ""])
        lines.extend(["    pub fn encode(&self, out: &mut [u8]) -> Result<usize, Error> {", "        if out.len() < Self::SIZE { return Err(Error::ShortBuffer); }"] + (["        self.check()?;"] if _constrained(item) else []) + ["        let mut offset = 0usize;"])
        for field in item["fields"]:
            typ = field["type"]
            size = int(typ[1:]) // 8
            expr = f"self.{field['name']}"
            if field["name"] in array_fields:
                lines.append(f"        for value in self.{field['name']} {{")
                expr = "value"
            indent = "            " if field["name"] in array_fields else "        "
            suffix = "le" if packed.endian == "little" else "be"
            lines.extend([f"{indent}out[offset..offset + {size}].copy_from_slice(&{expr}.to_{suffix}_bytes());", f"{indent}offset += {size};"])
            if field["name"] in array_fields:
                lines.append("        }")
        lines.extend(["        Ok(offset)", "    }", "", "    pub fn decode(input: &[u8]) -> Result<Self, Error> {", "        if input.len() != Self::SIZE { return Err(Error::WrongLength); }", "        let mut offset = 0usize;"])
        for field in item["fields"]:
            typ = field["type"]
            size = int(typ[1:]) // 8
            name = field["name"]
            if field["name"] in array_fields:
                zero = f"0.0_{typ}" if typ.startswith("f") else f"0_{typ}"
                lines.append(f"        let mut {name} = [{zero}; {field['length']}];")
                lines.append(f"        for item in &mut {name} {{")
            indent = "            " if field["name"] in array_fields else "        "
            lines.extend([f"{indent}let mut bytes = [0u8; {size}];", f"{indent}bytes.copy_from_slice(&input[offset..offset + {size}]);"])
            suffix = "le" if packed.endian == "little" else "be"
            target = "*item" if field["name"] in array_fields else f"let {name}"
            lines.extend([f"{indent}{target} = {typ}::from_{suffix}_bytes(bytes);", f"{indent}offset += {size};"])
            if field["name"] in array_fields:
                lines.append("        }")
        lines.append("        let _ = offset;")
        members = ", ".join(field["name"] for field in item["fields"])
        if _constrained(item):
            lines.extend([f"        let value = Self {{ {members} }};", "        value.check()?;", "        Ok(value)", "    }", "",
                          "    /// Constraints declared in the schema; checked on encode and decode.",
                          "    pub fn check(&self) -> Result<(), Error> {"])
            for field in _constrained(item):
                if set(field) & {"range", "mask", "zero", "enum"}:
                    lines.append(f"        if {_violation(field, enums, array_fields)} {{ return Err(Error::Constraint(\"{packed.name}.{field['name']}\")); }}")
                else:
                    name = field["name"]
                    lines.append(f"        let end = self.{name}.iter().position(|&b| b == 0).unwrap_or(self.{name}.len());")
                    lines.append(f"        if self.{name}[..end].iter().any(|&b| !(32..=126).contains(&b)) || self.{name}[end..].iter().any(|&b| b != 0) {{ return Err(Error::Constraint(\"{packed.name}.{name}\")); }}")
            lines.extend(["        Ok(())", "    }", "}", ""])
        else:
            lines.extend([f"        Ok(Self {{ {members} }})", "    }", "}", ""])
    return "\n".join(lines)
