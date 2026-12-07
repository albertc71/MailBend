# Safe view laws for HTML nested past the visibility tracker's depth limit:
# a 257th open element freezes the stack, nothing unfreezes it, and from
# then on every character is hidden and no image counts as visible.
# tests/formal/tool-laws.bend imports this file, so CI kernel-checks it with
# the tool laws.

import Base
import ../../src/codec.bend as C
import ../../src/html-visibility.bend as Html
import ../../src/mime.bend as M

# LAW: opening a 257th element marks the stack's top at depth 257 instead of
# growing the stack
law safe_depth_limit_freezes:
  for +tag: String
  for +subtree: Bool
  for +font: M.HtmlFont
  for +root: M.HtmlFont
  for +invisible: Bool
  for +offscreen: Bool
  for +in_simple: Bool
  for +tail: List<&2, M.HtmlFrame>
  for +name: String
  for +source: String
  for +simple: Bool
  for +clean: Bool
  {Html.html_text.frames.push(
      M.HtmlFrame{tag, 256, subtree, font, root, invisible, offscreen, in_simple} <> tail,
      name, source, simple, clean) ==
    M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple} <> tail
    : List<&2, M.HtmlFrame>}

def safe_depth_limit_freezes(tag, subtree, font, root, invisible, offscreen, in_simple, tail, name,
  source, simple, clean):
  {==}

# LAW: no start or end tag changes a stack frozen at the depth limit
law safe_depth_limit_stays_frozen:
  for +tag: String
  for +subtree: Bool
  for +font: M.HtmlFont
  for +root: M.HtmlFont
  for +invisible: Bool
  for +offscreen: Bool
  for +in_simple: Bool
  for +tail: List<&2, M.HtmlFrame>
  for +close: Bool
  for +name: String
  for +source: String
  for +clean: Bool
  {Html.html_text.frames.change(
      M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple} <> tail,
      close, name, source, clean) ==
    M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple} <> tail
    : List<&2, M.HtmlFrame>}

def safe_depth_limit_stays_frozen(tag, subtree, font, root, invisible, offscreen, in_simple, tail,
  close, name, source, clean):
  match close:
    case True{}:
      {==}
    case False{}:
      {==}

def hides_font(font: M.HtmlFont, -tag: String, -subtree: Bool, -root: M.HtmlFont, -invisible: Bool,
  -offscreen: Bool, -in_simple: Bool, -tail: List<&2, M.HtmlFrame>, -run: M.HtmlHiddenRun,
  -simple: Bool, -raw: Bool, -c: Char, -text: String, -gap: U32, -pre: Bool)
  -> {M.html_text.emit.mode(
        M.VisibleHtml{M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple}
          <> tail, run},
        simple, raw, c, text, gap, pre) ==
      M.HtmlOut{text, gap, pre,
        M.VisibleHtml{M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple}
          <> tail, M.html_text.hidden_run.add(run, Char.is_space(c), C.utf8_width(C.u(c)))}}
      : M.HtmlOut}:
  match font:
    case M.HtmlFont{_, _}:
      {==}

# LAW: past the depth limit, every character the safe reader emits leaves
# the visible text as it was and adds its UTF-8 width to the hidden bytes
law safe_depth_limit_hides_text:
  for +tag: String
  for +subtree: Bool
  for +font: M.HtmlFont
  for +root: M.HtmlFont
  for +invisible: Bool
  for +offscreen: Bool
  for +in_simple: Bool
  for +tail: List<&2, M.HtmlFrame>
  for +run: M.HtmlHiddenRun
  for +simple: Bool
  for +raw: Bool
  for +c: Char
  for +text: String
  for +gap: U32
  for +pre: Bool
  {M.html_text.emit.mode(
      M.VisibleHtml{M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple}
        <> tail, run},
      simple, raw, c, text, gap, pre) ==
    M.HtmlOut{text, gap, pre,
      M.VisibleHtml{M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple}
        <> tail, M.html_text.hidden_run.add(run, Char.is_space(c), C.utf8_width(C.u(c)))}}
    : M.HtmlOut}

def safe_depth_limit_hides_text(tag, subtree, font, root, invisible, offscreen, in_simple, tail,
  run, simple, raw, c, text, gap, pre):
  hides_font(font, tag, subtree, root, invisible, offscreen, in_simple, tail, run, simple, raw, c,
    text, gap, pre)

# LAW: past the depth limit, no image counts as visible, so its alt text
# never stands for a plain-text image label
law safe_depth_limit_hides_images:
  for +tag: String
  for +subtree: Bool
  for +font: M.HtmlFont
  for +root: M.HtmlFont
  for +invisible: Bool
  for +offscreen: Bool
  for +in_simple: Bool
  for +tail: List<&2, M.HtmlFrame>
  for +source: String
  {Html.html_text.image_visible(
      M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple} <> tail,
      source) == False{} : Bool}

def safe_depth_limit_hides_images(tag, subtree, font, root, invisible, offscreen, in_simple, tail,
  source):
  {==}
