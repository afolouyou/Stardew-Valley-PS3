## Pure XML DOM helpers shared by every save serializer.
## Extracted verbatim from save_xml.nim (Wave 0.5 Lane S6). These procs operate
## only on XmlNode inputs and never touch SaveDocument or mutable state, so they
## are safe leaf utilities with no circular-import risk. Domain modules import
## this file directly; save_xml.nim imports it too and re-exports its public
## surface so existing callers see the same names through stardew_ps3/save_xml.

import std/[options, strutils, strtabs, tables, xmlparser, xmltree]
import ./sim/[crops, items]

const XsiTypeAttr* = "xsi:type"

proc nodeText*(node: XmlNode): string =
  if node.isNil:
    return ""
  if node.kind != xnElement:
    return ""
  for child in node:
    if child.kind == xnText:
      result.add child.text

proc childNamed*(node: XmlNode, tag: string): XmlNode =
  if node.isNil or node.kind != xnElement:
    return nil
  for child in node:
    if child.kind == xnElement and child.tag == tag:
      return child

proc firstDescendant*(node: XmlNode, tag: string): XmlNode =
  if node.isNil or node.kind != xnElement:
    return nil
  if node.tag == tag:
    return node
  for child in node:
    result = firstDescendant(child, tag)
    if not result.isNil:
      return result

proc parseBool*(value: string): bool =
  value.strip.toLowerAscii == "true"

proc parseIntOr*(node: XmlNode, default: int): int =
  let value = nodeText(node).strip
  if value.len == 0:
    return default
  try:
    parseInt(value)
  except ValueError:
    default

proc parseIntOrZero*(value: string): int64 =
  try:
    parseBiggestInt(value.strip).int64
  except ValueError:
    0

proc parseInt64Or*(node: XmlNode, default: int64): int64 =
  ## Parse a Stats counter (stepsTaken is an unsignedInt in modern saves)
  ## without narrowing through the platform int.
  let value = nodeText(node).strip
  if value.len == 0:
    return default
  try:
    parseBiggestInt(value).int64
  except ValueError:
    default

proc parseFloatOr*(node: XmlNode, default: float32): float32 =
  let value = nodeText(node).strip
  if value.len == 0:
    return default
  try:
    float32(parseFloat(value))
  except ValueError:
    default

proc parseFloat64Or*(node: XmlNode, default: float64): float64 =
  ## dailyLuck is a double in SaveGame; keep its full precision instead of
  ## narrowing to the float32 used by pixel coordinates.
  let value = nodeText(node).strip
  if value.len == 0:
    return default
  try:
    parseFloat(value)
  except ValueError:
    default

proc parseColor*(node: XmlNode, default: uint32): uint32 =
  if node.isNil:
    return default
  let r = parseIntOr(childNamed(node, "R"), -1)
  let g = parseIntOr(childNamed(node, "G"), -1)
  let b = parseIntOr(childNamed(node, "B"), -1)
  if r < 0 or g < 0 or b < 0:
    return default
  (uint32(min(r, 255)) shl 16) or (uint32(min(g, 255)) shl 8) or
    uint32(min(b, 255))

proc formatNumber*(value: float32): string =
  if value == float32(int(value)):
    $int(value)
  else:
    $value

proc xmlType*(node: XmlNode): string =
  if node.isNil or node.kind != xnElement or node.attrs.isNil:
    return ""
  if node.attrs.hasKey(XsiTypeAttr):
    node.attrs[XsiTypeAttr]
  else:
    ""

proc setChildText*(parent: XmlNode, tag, value: string): bool =
  let node = childNamed(parent, tag)
  if node.isNil:
    return false
  for child in node:
    if child.kind == xnText:
      child.text = value
      return true
  node.add newText(value)
  true

proc setGrandchildText*(parent: XmlNode, childTag, tag, value: string): bool =
  let child = childNamed(parent, childTag)
  if child.isNil:
    return false
  setChildText(child, tag, value)

proc clearChildren*(node: XmlNode) =
  if node.isNil:
    return
  while node.len > 0:
    node.delete(0)

proc newNilItemNode*(): XmlNode =
  newXmlTree("Item", [], {"xsi:nil": "true"}.toXmlAttributes)

proc newItemText*(tag, value: string): XmlNode =
  let node = newElement(tag)
  node.add newText(value)
  node

proc newIntText*(tag: string, value: int): XmlNode =
  newItemText(tag, $value)
