# Threads: which fetched messages belong to one conversation, and in what
# order, from their Message-ID, In-Reply-To and References alone. Nothing is
# grouped by subject, so no message joins a thread by a guess.

import Base
import ./codec.bend as C
import ./imap.bend as I
import ./mime.bend as M
import ./thread-order.bend as Order

# Message IDs
# -----------

# The ID whose text is `rev` (reversed), "<" and ">" put back, before `acc`;
# an empty "<>" is dropped.
def msg_ids.put(rev: String, acc: List<&2, String>) -> List<&2, String>:
  match rev:
    case SNil{}:
      acc
    case SCon{c, t}:
      ("<" ++ String.reverse(SCon{c, t}) ++ ">") <> acc

# Walks a header value: `open` says an ID has started, `rev` holds its text
# so far (reversed) and `acc` the IDs found (reversed). A "<" starts a new ID
# and drops an unterminated one.
def msg_ids.go(
  s: String, open: Bool, rev: String, acc: List<&2, String>
) -> List<&2, String>:
  match s open:
    case SNil{} _:
      List.reverse(&2, String, acc)
    case SCon{'<', t} _:
      msg_ids.go(t, True{}, "", acc)
    case SCon{'>', t} True{}:
      msg_ids.go(t, False{}, "", msg_ids.put(rev, acc))
    case SCon{c, t} True{}:
      msg_ids.go(t, True{}, SCon{c, rev}, acc)
    case SCon{c, t} False{}:
      msg_ids.go(t, False{}, rev, acc)

# The "<...>" message IDs of a header value, in order. Text outside the
# angle brackets, such as comments, is skipped.
def msg_ids(v: String) -> List<&2, String>:
  msg_ids.go(v, False{}, "", [])

# Messages
# --------

# A fetched message as threads see it: its folder and that folder's
# UIDVALIDITY, the message, its INTERNALDATE in seconds, its Message-ID (""
# when it has none), and the IDs its In-Reply-To and References name.
type Node is Data:
  Node{
    folder: String,
    uidv: Maybe<&2, U32>,
    msg: I.Msg,
    time: U32,
    id: String,
    replies_to: List<&2, String>,
    refs: List<&2, String>
  }

def first_id(ids: List<&2, String>) -> String:
  match ids:
    case Nil{}:
      ""
    case id <> t:
      id

def node(folder: String, uidv: Maybe<&2, U32>, +m: I.Msg) -> Node:
  I.Msg{uid, flags, date, size, headers, body, _} = m
  +hs = M.headers(headers)
  Node{
    folder,
    uidv,
    m,
    I.internal_seconds(date),
    first_id(msg_ids(M.header(hs, "message-id"))),
    msg_ids(M.header(hs, "in-reply-to")),
    msg_ids(M.header(hs, "references"))
  }

def node_id(n: Node) -> String:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  id

def node_folder(n: Node) -> String:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  folder

def node_uid(n: Node) -> U32:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  I.Msg{uid, flags, date, size, headers, body, _} = msg
  uid

def node_time(n: Node) -> U32:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  time

def max_ids() -> Nat:
  Order.max_ids()

def parent_ids(n: Node) -> List<&2, String>:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  Order.parent_ids(replies_to, refs)

# Every ID a message names, nearest first: its own, those its In-Reply-To
# names, then its References from the last.
def named_ids(n: Node) -> List<&2, String>:
  Node{folder, uidv, msg, time, id, replies_to, refs} = n
  List.concat(&2, String, [Order.own_id(id), replies_to, Order.last_refs(refs)])

# Searching
# ---------

# A thread is searched for by ID: messages with the ID as their Message-ID,
# and messages whose References or In-Reply-To name it. The server matches
# substrings, so is_linked confirms each message found.

def search_keys(ids: List<&2, String>) -> List<&2, I.Key>:
  match ids:
    case Nil{}:
      []
    case +id <> t:
      I.KHeader{"Message-ID", id} <> I.KHeader{"References", id}
        <> I.KHeader{"In-Reply-To", id} <> search_keys(t)

def any_in(xs: List<&2, String>, +ids: List<&2, String>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case x <> t:
      C.is_in(x, ids) || any_in(t, ids)

# Whether a message's own ID, In-Reply-To or References names one of `ids`
# exactly.
def is_linked(n: Node, ids: List<&2, String>) -> Bool:
  any_in(named_ids(n), ids)

# The messages that name one of `ids` exactly.
def linked(ns: List<&2, Node>, +ids: List<&2, String>) -> List<&2, Node>:
  match ns:
    case Nil{}:
      []
    case +n <> t:
      List.filter.put(Node, n, linked(t, ids), is_linked(n, ids))

def named_by(ns: List<&2, Node>) -> List<&2, String>:
  match ns:
    case Nil{}:
      []
    case n <> t:
      List.append(&2, String, named_ids(n), named_by(t))

# Whether an ID can be searched for: plain ASCII, so the search needs no
# charset, and no longer than a header line may be (998 bytes, RFC 5322).
# A server could refuse any other, and with it the whole read.
def is_searchable(+id: String) -> Bool:
  C.is_plain(id) && Nat.is_le(String.length(id), 998n)

# The first `room` IDs of `ids` that can be searched for and are not in
# `seen`, each once. It stops once `room` is spent, and `seen` grows only by
# the IDs taken, so a long References costs no more than it needs.
def next_ids.go(
  ids: List<&2, String>, +seen: List<&2, String>, +room: Nat
) -> List<&2, String>:
  match ids room:
    case Nil{} _:
      []
    case _ 0n:
      []
    case +id <> t 1n+r:
      +new = is_searchable(id) && Bool.not(C.is_in(id, seen))
      List.filter.put(String, id,
        next_ids.go(t, Bool.pick(List<&2, String>, new, id <> seen, seen),
          Bool.pick(Nat, new, r, 1n+r)),
        new)

# The IDs to search for next: those the messages name and no round has
# searched for, each once, nearest first, at most max_ids().
def next_ids(ns: List<&2, Node>, searched: List<&2, String>) -> List<&2, String>:
  next_ids.go(named_by(ns), searched, max_ids())

# Order
# -----

# A message placed in its thread, with the Message-ID of its parent there
# ("" for none).
type Placed is Data:
  Placed{node: Node, parent: String}

# Whether `a` comes no later than `b`: by date, then by UID.
def no_later(+a: Node, +b: Node) -> Bool:
  Order.no_later(~Node, ~node_time, ~node_uid, a, b)

def place(n: Node, parent: String) -> Placed:
  Placed{n, parent}

def thread_order(ns: List<&2, Node>) -> List<&2, Placed>:
  Order.thread_order(~Node, ~Placed, ~node_id, ~parent_ids, ~(a => b => no_later(a, b)), ~place, ns)
