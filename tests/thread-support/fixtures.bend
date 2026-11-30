# Characterization through the same ordering implementation as src/thread.bend.

import Base
import ../../src/thread-order.bend as Order
import ./nodes.bend as T
import ./reference.bend as R

def node(
  +uid: U32, time: U32, id: String, reply: List<&2, String>, refs: List<&2, String>
) -> T.Node:
  T.Node{uid, time, id, reply, refs, uid}

def parent_ids(n: T.Node) -> List<&2, String>:
  T.Node{uid, time, id, replies, refs, label} = n
  Order.parent_ids(replies, refs)

def no_later(a: T.Node, b: T.Node) -> Bool:
  Order.no_later(~T.Node, ~T.node_time, ~T.node_uid, a, b)

def place(n: T.Node, parent: String) -> T.Placed:
  T.Placed{n, parent}

def thread_order(ns: List<&2, T.Node>) -> List<&2, T.Placed>:
  Order.thread_order(~T.Node, ~T.Placed, ~T.node_id, ~parent_ids, ~no_later, ~place, ns)

def frame(+s: String) -> String:
  Nat.show(String.length(s)) ++ ":" ++ s

def strings(xs: List<&2, String>) -> String:
  match xs:
    case Nil{}:
      "]"
    case x <> t:
      frame(x) ++ strings(t)

# Keep the prior fixture's projection, using the opaque label to identify
# the synthetic message even when the test zeroes its UID and date sort keys.
def line(p: T.Placed) -> String:
  T.Placed{T.Node{uid, time, id, replies, refs, +label}, parent} = p
  +s = U32.show(label)
  generation = Bool.pick(String, U32.is_eq(label, 1), "none", "some" ++ s)
  String.concat([frame("folder/" ++ s), frame(generation), frame(U32.show(uid)),
    strings(["flag/:;]\n" ++ s]), frame("date/" ++ s), frame(s), frame("header/" ++ s),
    frame("body/:;]\n" ++ s), frame("[A" ++ frame(s) ++ "S" ++ frame("nil]") ++ "[N]]"),
    frame(U32.show(time)), frame(id), strings(replies), strings(refs), frame(parent)])

def lines(ps: List<&2, T.Placed>) -> String:
  match ps:
    case Nil{}:
      ""
    case p <> t:
      frame(line(p)) ++ lines(t)

def equivalent(+ns: List<&2, T.Node>) -> Bool:
  +actual = lines(thread_order(ns))
  +baseline = lines(R.thread_order(ns))
  String.eq(actual, baseline) && Bool.not(String.contains(actual, "EXHAUSTED")) &&
    Bool.not(String.contains(baseline, "EXHAUSTED"))

def parents(ps: List<&2, T.Placed>) -> String:
  match ps:
    case Nil{}:
      ""
    case T.Placed{n, parent} <> t:
      U32.show(T.node_uid(n)) ++ "<-" ++ parent ++ ";" ++ parents(t)


