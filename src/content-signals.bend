# Deterministic observations of decoded content and attachment metadata.

import Base
import ./codec.bend as C
import ./mime.bend as M
import ./json.bend as J

type Controls is Data:
  Controls{c1: U32, iso_2022_escapes: U32}

type BodySignals is Data:
  BodySignals{body: Controls, html: Controls, hidden_html_bytes: U32, alternatives_differ: Bool}

def iso_2022_start(tail: String) -> U32:
  match tail:
    case SCon{'$', _}:
      1
    case SCon{'(', _}:
      1
    case _:
      0

def controls.go(text: String, c1: U32, escapes: U32) -> Controls:
  match text:
    case SNil{}:
      Controls{c1, escapes}
    case SCon{'\u{1B}', +tail}:
      controls.go(tail, c1, (escapes + iso_2022_start(tail) : U32))
    case SCon{char, tail}:
      controls.go(tail, (c1 + Bool.pick(U32, C.between(C.u(char), 128, 159), 1, 0) : U32),
        escapes)

def controls(text: String) -> Controls:
  controls.go(text, 0, 0)

def controls.field(name: String, counts: Controls, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  match counts:
    case Controls{0, 0}:
      rest
    case Controls{c1, escapes}:
      J.kv(name, J.obj([J.kv("c1", J.num(c1)), J.kv("iso_2022_escapes", J.num(escapes))])) <> rest

def fields(signals: List<&2, J.Json>, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  match signals:
    case Nil{}:
      rest
    case _:
      J.kv("content_signals", J.obj(signals)) <> rest

def has(values: List<&2, String>, word: String) -> Bool:
  List.contains(~String, ~String.eq, values, word)

def word_char(+c: Char) -> Bool:
  (Char.is_alpha(c) || Char.is_digit(c) || C.between(C.u(c), 160, 1114111)) &&
    Bool.not(Char.is_space(c) || M.is_hidden(c))

def words.put(word: String, rest: List<&2, String>) -> List<&2, String>:
  match word:
    case SNil{}:
      rest
    case _:
      String.reverse(word) <> rest

def words.step(keep: Bool, c: Char, word: String, words: List<&2, String>)
  -> String & List<&2, String>:
  match keep:
    case True{}:
      (SCon{Char.to_lower(c), word}, words)
    case False{}:
      ("", words.put(word, words))

def words.go(text: String, word: String, words: List<&2, String>) -> List<&2, String>:
  match text:
    case SNil{}:
      words.put(word, words)
    case SCon{+c, tail}:
      +step = words.step(word_char(c), c, word, words)
      words.go(tail, Pair.fst(String, List<&2, String>, step),
        Pair.snd(String, List<&2, String>, step))

def distinct(xs: List<&2, String>, +previous: String) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case +word <> tail:
      List.filter.put(String, word, distinct(tail, word), Bool.not(String.eq(word, previous)))

def word_set(text: String) -> List<&2, String>:
  distinct(List.sort(~String, ~String.is_le, words.go(text, "", [])), "")

def same_words(left: List<&2, String>, right: List<&2, String>) -> Bool:
  match left right:
    case Nil{} Nil{}:
      True{}
    case a <> left_tail b <> right_tail:
      String.eq(a, b) && same_words(left_tail, right_tail)
    case _ _:
      False{}

def alternatives_differ(available: Bool, plain: String, html: String) -> Bool:
  match available:
    case True{}:
      Bool.not(same_words(word_set(plain), word_set(html)))
    case False{}:
      False{}

def positive_number(name: String, +n: U32, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  List.filter.put(J.Json, J.kv(name, J.num(n)), rest, Bool.not(U32.is_zero(n)))

def body_signals(+plain: String, text: String, +html: String,
  visible: String, hidden_bytes: U32) -> BodySignals:
  BodySignals{controls(text), controls(html), hidden_bytes,
    alternatives_differ(M.both_filled(plain, html), plain, visible)}

def body_fields(signals: Maybe<&2, BodySignals>) -> List<&2, J.Json>:
  match signals:
    case None{}:
      []
    case Some{BodySignals{body, html, hidden_bytes, different}}:
      controls.field("body", body, controls.field("html", html,
        positive_number("hidden_html_bytes", hidden_bytes,
          List.filter.put(J.Json, J.kv("alternative_parts_differ", J.bool(True{})), [], different))))

def message_fields(subject: String, sender: String, signals: BodySignals) -> List<&2, J.Json>:
  controls.field("subject", controls(subject),
    controls.field("from", controls(sender), body_fields(Some{signals})))

def safe_hidden(+c: Char) -> Bool:
  M.in_ranges(M.read_tag_ranges(), C.u(c)) ||
    (M.is_hidden(c) && Bool.not(M.char_in(c, "\n\r\t")))

def safe_text.put(hidden: Bool, c: Char, tail: String) -> String:
  match hidden:
    case True{}:
      tail
    case False{}:
      SCon{c, tail}

def safe_text(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{+c, tail}:
      safe_text.put(safe_hidden(c), c, safe_text(tail))

def safe_text.if(safe: Bool, text: String) -> String:
  match safe:
    case True{}:
      safe_text(text)
    case False{}:
      text

def removed_count.put(hidden: Bool, count: Nat) -> Nat:
  match hidden:
    case True{}:
      (1n + count : Nat)
    case False{}:
      count

def removed_count(s: String) -> Nat:
  match s:
    case SNil{}:
      0n
    case SCon{c, tail}:
      removed_count.put(safe_hidden(c), removed_count(tail))

def has_hidden(s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, tail}:
      safe_hidden(c) || has_hidden(tail)

def count_is_zero(count: Nat) -> Bool:
  match count:
    case 0n:
      True{}
    case _:
      False{}

def safe_html.escape(text: String) -> String:
  match text:
    case SNil{}:
      ""
    case SCon{'<', tail}:
      "&lt;" ++ safe_html.escape(tail)
    case SCon{'>', tail}:
      "&gt;" ++ safe_html.escape(tail)
    case SCon{'&', tail}:
      "&amp;" ++ safe_html.escape(tail)
    case SCon{c, tail}:
      SCon{c, safe_html.escape(tail)}

def safe_html(html: String, visible: String) -> String:
  match html:
    case SNil{}:
      ""
    case _:
      "<pre>" ++ safe_html.escape(safe_text(visible)) ++ "</pre>"

def safe_field.count(name: String, count: Nat, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  match count:
    case 0n:
      rest
    case _:
      J.kv(name, J.JNum{Nat.show(count)}) <> rest

def safe_field.put(clean: Bool, +key: String, +value: String, counts: List<&2, J.Json>)
  -> J.Json & List<&2, J.Json>:
  match clean:
    case True{}:
      (J.kv(key, J.str(safe_text(value))), safe_field.count(key, removed_count(value), counts))
    case False{}:
      (J.kv(key, J.str(value)), counts)

def safe_view.prepend(kv: J.Json, result: List<&2, J.Json> & List<&2, J.Json>)
  -> List<&2, J.Json> & List<&2, J.Json>:
  (fields, counts) = result
  (kv <> fields, counts)

def safe_view.fields(fields: List<&2, J.Json>, +visible: String,
  removed: List<&2, J.Json>) -> List<&2, J.Json> & List<&2, J.Json>:
  match fields:
    case Nil{}:
      ([], removed)
    case J.JKv{"html", J.JStr{+html}} <> t:
      safe_view.prepend(J.kv("html", J.str(safe_html(html, visible))),
        safe_view.fields(t, visible, safe_field.count("html_text", removed_count(visible), removed)))
    case J.JKv{+key, J.JStr{value}} <> t:
      +field =
        safe_field.put(has(["from", "to", "cc", "reply_to", "subject", "date", "text"], key),
          key, value, removed)
      safe_view.prepend(Pair.fst(J.Json, List<&2, J.Json>, field),
        safe_view.fields(t, visible, Pair.snd(J.Json, List<&2, J.Json>, field)))
    case kv <> t:
      safe_view.prepend(kv, safe_view.fields(t, visible, removed))

def attachment_characters_removed(atts: List<&2, M.Att>, count: Nat) -> Nat:
  match atts:
    case Nil{}:
      count
    case M.Att{name, _, _} <> tail:
      attachment_characters_removed(tail, (count + removed_count(name) : Nat))

def safe_view(use_safe: Bool, fields: List<&2, J.Json>, visible: String, html: String,
  hidden_bytes: U32, atts: List<&2, M.Att>) -> List<&2, J.Json>:
  match use_safe:
    case False{}:
      fields
    case True{}:
      +view = safe_view.fields(fields, visible,
        safe_field.count("attachment_filenames", attachment_characters_removed(atts, 0n), []))
      +html_bytes = C.utf8_len(html)
      J.kv("safe_view", J.obj([
        J.kv("characters_removed", J.obj(Pair.snd(List<&2, J.Json>, List<&2, J.Json>, view))),
        J.kv("hidden_html_bytes", J.num(hidden_bytes)),
        J.kv("html_replaced", J.bool(Bool.not(U32.is_zero(html_bytes)))),
        J.kv("original_html_bytes", J.num(html_bytes))
      ])) <> Pair.fst(List<&2, J.Json>, List<&2, J.Json>, view)

def flag(set: Bool, name: String, rest: List<&2, String>) -> List<&2, String>:
  match set:
    case True{}:
      name <> rest
    case False{}:
      rest

def executable(ext: String) -> Bool:
  has(["exe", "com", "dll", "scr", "msi", "app", "dmg", "pkg", "jar", "apk", "lnk"], ext)

def script(ext: String) -> Bool:
  has(["bat", "cmd", "ps1", "vbs", "vbe", "wsf", "hta", "js", "jse", "mjs", "sh",
    "bash", "zsh", "command", "py", "rb", "pl", "php"], ext)

def active_markup(ext: String) -> Bool:
  has(["html", "htm", "xhtml", "svg", "svgz"], ext)

def macro_enabled(ext: String) -> Bool:
  has(["docm", "dotm", "xlsm", "xltm", "xlam", "pptm", "potm", "ppam", "ppsm", "sldm"], ext)

def archive(ext: String) -> Bool:
  has(["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "zst", "cab"], ext)

def double_extension(ext: Bool, more: List<&2, String>) -> Bool:
  match more:
    case previous <> stem <> _:
      ext && Bool.not(String.is_empty(previous))
    case _:
      False{}

def attachment.classes(+ext: String, more: List<&2, String>, +name: String, +media: String)
  -> List<&2, String>:
  +is_executable = executable(ext) || has(["application/x-msdownload",
    "application/vnd.microsoft.portable-executable", "application/x-executable",
    "application/x-apple-diskimage", "application/java-archive"], media)
  +is_script = script(ext) || has(["text/javascript", "application/javascript", "application/x-sh",
    "text/x-shellscript", "text/x-python"], media)
  +is_markup = active_markup(ext) || has(["text/html", "application/xhtml+xml", "image/svg+xml"], media)
  +is_macro = macro_enabled(ext) || String.ends_with(media, "macroenabled.12")
  +is_archive = archive(ext) || has(["application/zip", "application/x-zip-compressed",
    "application/vnd.rar", "application/x-rar-compressed", "application/x-7z-compressed",
    "application/x-tar", "application/gzip", "application/x-bzip2", "application/x-xz",
    "application/zstd"], media)
  flag(double_extension(executable(ext) || script(ext) || active_markup(ext) || macro_enabled(ext),
    more), "double_extension",
    flag(String.contains(name, "\u{202E}"), "rtlo",
      flag(is_executable, "executable",
        flag(is_script, "script",
          flag(is_markup, "html_or_svg",
            flag(is_macro, "macro_enabled_ooxml",
              flag(is_archive, "archive", [])))))))

def attachment.extensions(xs: List<&2, String>, name: String, media: String) -> List<&2, String>:
  match xs:
    case ext <> previous <> tail:
      attachment.classes(ext, previous <> tail, name, media)
    case _:
      attachment.classes("", [], name, media)

def attachment(+name: String, media: String) -> List<&2, String>:
  attachment.extensions(List.reverse(&2, String,
    String.split(String.to_lower(String.trim(M.drop_hidden(M.last_component(name, "")))), '.')),
    name, M.main_value(media))

def risk_fields(risks: List<&2, String>, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  match risks:
    case Nil{}:
      rest
    case _:
      J.kv("risk_flags", J.strs(risks)) <> rest
