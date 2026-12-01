# Deterministic observations of decoded content and attachment metadata.

import Base
import ./codec.bend as C
import ./mime.bend as M
import ./json.bend as J
import ./unicode-words.bend as Words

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

def word_char.ascii(ascii: Bool, +c: Char) -> Bool:
  match ascii:
    case True{}:
      Char.is_alpha(c) || Char.is_digit(c)
    case False{}:
      Words.word(C.u(c))

def word_char(+c: Char) -> Bool:
  word_char.ascii(U32.is_lt(C.u(c), 128), c)

def words.put(word: String, rest: List<&2, String>) -> List<&2, String>:
  match word:
    case SNil{}:
      rest
    case _:
      String.reverse(word) <> rest

def word_fold(ascii: Bool, c: Char, word: String) -> String:
  match ascii:
    case True{}:
      SCon{Char.to_lower(c), word}
    case False{}:
      String.reverse(Words.fold(c)) ++ word

def words.step(keep: Bool, +c: Char, word: String, words: List<&2, String>)
  -> String & List<&2, String>:
  match keep:
    case True{}:
      (word_fold(U32.is_lt(C.u(c), 128), c, word), words)
    case False{}:
      ("", words.put(word, words))

def words.go(~keep: Char -> Bool, text: String, state: String & List<&2, String>) -> List<&2, String>:
  match text:
    case SNil{}:
      (word, words) = state
      words.put(word, words)
    case SCon{+c, tail}:
      (word, words) = state
      words.go(~keep, tail, words.step(keep(c), c, word, words))

def distinct(xs: List<&2, String>, +previous: String) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case +word <> tail:
      List.filter.put(String, word, distinct(tail, word), Bool.not(String.eq(word, previous)))

def word_set(text: String) -> List<&2, String>:
  distinct(List.sort(~String, ~String.is_le, words.go(~(c => word_char(c)), text, ("", []))), "")

def same_words(left: List<&2, String>, right: List<&2, String>) -> Bool:
  match left right:
    case Nil{} Nil{}:
      True{}
    case a <> left_tail b <> right_tail:
      String.eq(a, b) && same_words(left_tail, right_tail)
    case _ _:
      False{}

def nonspace(c: Char) -> Bool:
  Bool.not(Char.is_space(c))

def web_url(+token: String) -> Bool:
  (String.starts_with(token, "http://") && Bool.not(String.is_empty(String.drop(token, 7n)))) ||
    (String.starts_with(token, "https://") && Bool.not(String.is_empty(String.drop(token, 8n))))

def trim_link_punctuation(reversed: String) -> String:
  match reversed:
    case SCon{'.', t}:
      trim_link_punctuation(t)
    case SCon{',', t}:
      trim_link_punctuation(t)
    case SCon{';', t}:
      trim_link_punctuation(t)
    case SCon{':', t}:
      trim_link_punctuation(t)
    case SCon{'!', t}:
      trim_link_punctuation(t)
    case SCon{'?', t}:
      trim_link_punctuation(t)
    case SCon{'…', t}:
      trim_link_punctuation(t)
    case _:
      String.reverse(reversed)

def plain_url.trimmed(+token: String, +after_label: Bool) -> Bool:
  +wrapped = (String.starts_with(token, "<") && String.ends_with(token, ">")) ||
    (String.starts_with(token, "(") && String.ends_with(token, ")") && after_label)
  (wrapped && web_url(String.drop(token, 1n))) || (after_label && web_url(token))

def plain_url(token: String, after_label: Bool) -> Bool:
  plain_url.trimmed(trim_link_punctuation(String.reverse(token)), after_label)

def without_link_urls(tokens: List<&2, String>, +after_label: Bool)
  -> List<&2, String>:
  match tokens:
    case Nil{}:
      []
    case +token <> tail:
      +link = plain_url(token, after_label)
      List.filter.put(String, token, without_link_urls(tail, after_label || Bool.not(link)),
        Bool.not(link))

type ImageMarker is Data:
  ImageMarker{label: String, rest: String}

def image_marker.scan(s: String, fuel: Nat, label: String) -> Maybe<&2, ImageMarker>:
  match s fuel:
    case SCon{']', t} _:
      Some{ImageMarker{String.reverse(label), t}}
    case SCon{'\n', _} _:
      None{}
    case SCon{c, t} 1n+left:
      image_marker.scan(t, left, SCon{c, label})
    case _ _:
      None{}

def escape_label_markup(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'<', tail}:
      "&lt;" ++ escape_label_markup(tail)
    case SCon{c, tail}:
      SCon{c, escape_label_markup(tail)}

# A 1024-character marker can contribute at most 3072 distinct word
# characters (Unicode case folding expands one character into at most three).
# Larger sets cannot match. Capping keys keeps radix lookup work independent
# of the number of markers and the number and size of unrelated labels.
def image_key.store(+word: String, used: Nat, state: Map<&2, Bool> & Bool)
  -> Map<&2, Bool> & Nat & Bool:
  match state:
    case Tuple{map, True{}}:
      (map, used, True{})
    case Tuple{map, False{}}:
      +total = Nat.add(used, String.length(word))
      (Map.set(&2, Bool, map, word, True{}), total, Nat.is_le(total, 3072n))

def image_key.words(words: List<&2, String>, state: Map<&2, Bool> & Nat & Bool) -> Maybe<&2, String>:
  match words state:
    case _ Tuple{_, Tuple{_, False{}}}:
      None{}
    case Nil{} Tuple{seen, Tuple{_, True{}}}:
      Some{String.join(Map.keys(&2, Bool, seen), " ")}
    case +word <> tail Tuple{seen, Tuple{used, True{}}}:
      image_key.words(tail, image_key.store(word, used, Map.has(&2, Bool, seen, word)))

def image_key(s: String) -> Maybe<&2, String>:
  image_key.words(words.go(~(c => word_char(c)), s, ("", [])), (Map.new(&2, Bool), 0n, True{}))

def normalized_image_label(read: M.HtmlRead) -> Maybe<&2, String>:
  M.HtmlRead{text, _, _, _} = read
  image_key(text)

def image_index.add(key: Maybe<&2, String>, labels: Map<&2, Bool>) -> Map<&2, Bool>:
  match key:
    case Some{value}:
      Map.set(&2, Bool, labels, value, True{})
    case None{}:
      labels

def image_index(labels: List<&2, String>, index: Map<&2, Bool>) -> Map<&2, Bool>:
  match labels:
    case Nil{}:
      index
    case label <> tail:
      key = normalized_image_label(M.html_read(escape_label_markup(label)))
      image_index(tail, image_index.add(key, index))

def image_marker.matched(state: Map<&2, Bool> & Bool, rest: String)
  -> Map<&2, Bool> & Maybe<&2, String>:
  (index, hits) = state
  (index, Bool.pick(Maybe<&2, String>, hits, Some{rest}, None{}))

def image_marker.lookup(key: Maybe<&2, String>, labels: Map<&2, Bool>, rest: String)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match key:
    case None{}:
      (labels, None{})
    case Some{value}:
      image_marker.matched(Map.has(&2, Bool, labels, value), rest)

def image_marker.after(marker: Maybe<&2, ImageMarker>, labels: Map<&2, Bool>)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match marker:
    case None{}:
      (labels, None{})
    case Some{ImageMarker{label, rest}}:
      image_marker.lookup(image_key(label), labels, rest)

def image_marker.at(prefix: Bool, s: String, labels: Map<&2, Bool>)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match prefix:
    case True{}:
      image_marker.after(image_marker.scan(String.drop(s, 7n), 1024n, ""), labels)
    case False{}:
      (labels, None{})

def images_omitted.go(fuel: Nat, +s: String, state: Map<&2, Bool> & Maybe<&2, String>,
  out: String) -> String:
  match fuel s state:
    case 0n _ _:
      String.reverse(out) ++ s
    case 1n+left _ Tuple{labels, Some{+rest}}:
      images_omitted.go(left, rest, image_marker.at(String.starts_with(rest, "[image:"), rest, labels),
        SCon{' ', out})
    case 1n+left SNil{} Tuple{_, None{}}:
      String.reverse(out)
    case 1n+left SCon{c, +t} Tuple{labels, None{}}:
      images_omitted.go(left, t, image_marker.at(String.starts_with(t, "[image:"), t, labels),
        SCon{c, out})

def images_omitted(+s: String, labels: List<&2, String>) -> String:
  match labels:
    case Nil{}:
      s
    case _:
      index = image_index(labels, Map.new(&2, Bool))
      images_omitted.go(String.length(s), s, image_marker.at(String.starts_with(s, "[image:"), s, index), "")

def alternatives_differ.compare(match_original: Bool, plain: String, visible_words: List<&2, String>,
  labels: List<&2, String>)
  -> Bool:
  match match_original:
    case True{}:
      False{}
    case False{}:
      normalized = images_omitted(plain, labels)
      tokens = List.reverse(&2, String, words.go(~nonspace, normalized, ("", [])))
      Bool.not(same_words(word_set(String.join(without_link_urls(tokens, False{}), " ")),
        visible_words))

def alternatives_differ.images(available: Bool, +plain: String, html: String,
  labels: List<&2, String>) -> Bool:
  match available:
    case True{}:
      +visible = word_set(html)
      alternatives_differ.compare(same_words(word_set(plain), visible), plain, visible, labels)
    case False{}:
      False{}

def alternatives_differ(available: Bool, plain: String, html: String) -> Bool:
  alternatives_differ.images(available, plain, html, [])

def positive_number(name: String, +n: U32, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  List.filter.put(J.Json, J.kv(name, J.num(n)), rest, Bool.not(U32.is_zero(n)))

def body_signals(+plain: String, text: String, +html: String,
  visible: String, hidden_bytes: U32, image_labels: List<&2, String>) -> BodySignals:
  BodySignals{controls(text), controls(html), hidden_bytes,
    alternatives_differ.images(M.both_filled(plain, html), plain, visible, image_labels)}

def body_fields(signals: Maybe<&2, BodySignals>) -> List<&2, J.Json>:
  match signals:
    case None{}:
      []
    case Some{BodySignals{body, html, hidden_bytes, different}}:
      controls.field("body", body, controls.field("html", html,
        positive_number("hidden_html_bytes", hidden_bytes,
          List.filter.put(J.Json, J.kv("alternative_parts_differ", J.bool(True{})), [], different))))

def message_fields(subject: String, sender: String, signals: BodySignals,
  preheader_bytes: U32) -> List<&2, J.Json>:
  controls.field("subject", controls(subject),
    controls.field("from", controls(sender),
      positive_number("preheader_bytes", preheader_bytes, body_fields(Some{signals}))))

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

def safe_field.report(clean: Bool, key: String, value: String, counts: List<&2, J.Json>)
  -> List<&2, J.Json>:
  match clean:
    case True{}:
      safe_field.count(key, removed_count(value), counts)
    case False{}:
      counts

def safe_view.prepend(kv: J.Json, result: List<&2, J.Json> & List<&2, J.Json>)
  -> List<&2, J.Json> & List<&2, J.Json>:
  (fields, counts) = result
  (kv <> fields, counts)

def safe_view.header(key: String) -> Bool:
  has(["from", "to", "cc", "reply_to", "date"], key)

def safe_view.fields(fields: List<&2, J.Json>, +visible: String,
  removed: List<&2, J.Json>) -> List<&2, J.Json> & List<&2, J.Json>:
  match fields:
    case Nil{}:
      ([], removed)
    case J.JKv{"html", J.JStr{+html}} <> t:
      safe_view.prepend(J.kv("html", J.str(safe_html(html, visible))),
        safe_view.fields(t, visible, safe_field.count("html_text", removed_count(visible), removed)))
    case J.JKv{+key, J.JHeader{+shown, raw}} <> t:
      +clean = safe_view.header(key)
      safe_view.prepend(J.kv(key, J.JHeader{safe_text.if(clean, shown), raw}),
        safe_view.fields(t, visible, safe_field.report(clean, key, shown, removed)))
    case J.JKv{+key, J.JStr{+value}} <> t:
      +clean = safe_view.header(key) || String.eq(key, "subject") || String.eq(key, "text")
      safe_view.prepend(J.kv(key, J.str(safe_text.if(clean, value))),
        safe_view.fields(t, visible, safe_field.report(clean, key, value, removed)))
    case kv <> t:
      safe_view.prepend(kv, safe_view.fields(t, visible, removed))

def attachment_characters_removed(atts: List<&2, M.Att>, count: Nat) -> Nat:
  match atts:
    case Nil{}:
      count
    case M.Att{name, _, _} <> tail:
      attachment_characters_removed(tail, (count + removed_count(name) : Nat))

def safe_view.finish(view: List<&2, J.Json> & List<&2, J.Json>,
  +html_bytes: U32, hidden_bytes: U32, preheader_bytes: U32) -> List<&2, J.Json>:
  (fields, counts) = view
  J.kv("safe_view", J.obj(positive_number("preheader_bytes", preheader_bytes, [
    J.kv("characters_removed", J.obj(counts)),
    J.kv("hidden_html_bytes", J.num(hidden_bytes)),
    J.kv("html_replaced", J.bool(Bool.not(U32.is_zero(html_bytes)))),
    J.kv("original_html_bytes", J.num(html_bytes))
  ]))) <> fields

def safe_view(use_safe: Bool, fields: List<&2, J.Json>, visible: String, html: String,
  hidden_bytes: U32, preheader_bytes: U32, atts: List<&2, M.Att>) -> List<&2, J.Json>:
  match use_safe:
    case False{}:
      fields
    case True{}:
      safe_view.finish(safe_view.fields(fields, visible,
        safe_field.count("attachment_filenames", attachment_characters_removed(atts, 0n), [])),
        C.utf8_len(html), hidden_bytes, preheader_bytes)

# OTP masking can rebuild structured headers from their original display phrases.
def safe_view.masked_headers(fields: List<&2, J.Json>) -> List<&2, J.Json>:
  match fields:
    case Nil{}:
      []
    case J.JKv{+key, J.JStr{value}} <> tail:
      J.kv(key, J.str(safe_text.if(safe_view.header(key), value))) <>
        safe_view.masked_headers(tail)
    case kv <> tail:
      kv <> safe_view.masked_headers(tail)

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
      ext && Bool.not(String.is_empty(previous) || String.is_empty(stem))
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
  clean = safe_text(M.drop_hidden(M.last_component(name, "")))
  attachment.extensions(List.reverse(&2, String,
    String.split(String.to_lower(String.trim(clean)), '.')),
    name, M.main_value(media))

def risk_fields(risks: List<&2, String>, rest: List<&2, J.Json>) -> List<&2, J.Json>:
  match risks:
    case Nil{}:
      rest
    case _:
      J.kv("risk_flags", J.strs(risks)) <> rest
