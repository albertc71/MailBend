import Base

type Bucket is Data:
  TextBytes{}
  MarkupBytes{}
  CssBytes{}
  ScriptBytes{}
  CommentBytes{}
  HiddenBytes{}

type Ledger is Data:
  Ledger{text: U32, markup: U32, css: U32, script: U32, comment: U32, hidden: U32}

def charge(kind: Bucket, n: U32, ledger: Ledger) -> Ledger:
  match kind ledger:
    case TextBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{(text + n : U32), markup, css, script, comment, hidden}
    case MarkupBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, (markup + n : U32), css, script, comment, hidden}
    case CssBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, (css + n : U32), script, comment, hidden}
    case ScriptBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, (script + n : U32), comment, hidden}
    case CommentBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, script, (comment + n : U32), hidden}
    case HiddenBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, script, comment, (hidden + n : U32)}

def initial() -> Ledger:
  Ledger{0, 0, 0, 0, 0, 0}

def total(ledger: Ledger) -> U32:
  Ledger{text, markup, css, script, comment, hidden} = ledger
  (text + markup + css + script + comment + hidden : U32)

def count(kind: Bucket, ledger: Ledger) -> U32:
  match kind ledger:
    case TextBytes{} Ledger{n, _, _, _, _, _}:
      n
    case MarkupBytes{} Ledger{_, n, _, _, _, _}:
      n
    case CssBytes{} Ledger{_, _, n, _, _, _}:
      n
    case ScriptBytes{} Ledger{_, _, _, n, _, _}:
      n
    case CommentBytes{} Ledger{_, _, _, _, n, _}:
      n
    case HiddenBytes{} Ledger{_, _, _, _, _, n}:
      n
