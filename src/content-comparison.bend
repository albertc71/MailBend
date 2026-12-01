import Base
import ./codec.bend as C
import ./content-signals.bend as Content
import ./mime.bend as M
import ./unicode-words.bend as Words

# Comparing the decoded alternatives and Gmail image markers.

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

def image_index.add(key: Maybe<&2, String>, labels: Map<&2, Bool>) -> Map<&2, Bool>:
  match key:
    case Some{value}:
      Map.set(&2, Bool, labels, value, True{})
    case None{}:
      labels

def image_index(~decode: String -> String, labels: List<&2, String>, index: Map<&2, Bool>) -> Map<&2, Bool>:
  match labels:
    case Nil{}:
      index
    case label <> tail:
      key = image_key(decode(label))
      image_index(~decode, tail, image_index.add(key, index))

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

def images_omitted(~decode: String -> String, +s: String, labels: List<&2, String>) -> String:
  match labels:
    case Nil{}:
      s
    case _:
      index = image_index(~decode, labels, Map.new(&2, Bool))
      images_omitted.go(String.length(s), s, image_marker.at(String.starts_with(s, "[image:"), s, index), "")

def alternatives_differ.compare(~decode: String -> String, match_original: Bool, plain: String,
  visible_words: List<&2, String>, labels: List<&2, String>)
  -> Bool:
  match match_original:
    case True{}:
      False{}
    case False{}:
      normalized = images_omitted(~decode, plain, labels)
      tokens = List.reverse(&2, String, words.go(~nonspace, normalized, ("", [])))
      Bool.not(same_words(word_set(String.join(without_link_urls(tokens, False{}), " ")),
        visible_words))

def alternatives_differ.images(~decode: String -> String, available: Bool, +plain: String, html: String,
  labels: List<&2, String>) -> Bool:
  match available:
    case True{}:
      +visible = word_set(html)
      alternatives_differ.compare(~decode, same_words(word_set(plain), visible), plain, visible, labels)
    case False{}:
      False{}

def alternatives_differ(available: Bool, plain: String, html: String) -> Bool:
  alternatives_differ.images(~(s => s), available, plain, html, [])

def body_signals(~decode: String -> String, +plain: String, text: String, +html: String,
  visible: String, hidden_bytes: U32, image_labels: List<&2, String>) -> Content.BodySignals:
  Content.BodySignals{Content.controls(text), Content.controls(html), hidden_bytes,
    alternatives_differ.images(~decode, M.both_filled(plain, html), plain, visible, image_labels)}
