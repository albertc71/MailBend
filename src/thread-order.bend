# Thread ordering needs only a message's sort key, ID and candidate parents.
import Base

# The most IDs a round searches for. Each costs three searches per folder.
def max_ids() -> Nat:
  50n

# A message's References from the last, at most max_ids() of them: no round
# searches for more, the nearest are the likely parents, and a long header
# costs no more than that.
def last_refs(refs: List<&2, String>) -> List<&2, String>:
  List.take(&2, String, List.reverse(&2, String, refs), max_ids())

# Try the first In-Reply-To, then References from the last.
def parent_ids(replies_to: List<&2, String>, refs: List<&2, String>) -> List<&2, String>:
  List.append(&2, String, List.take(&2, String, replies_to, 1n), last_refs(refs))

def own_id(id: String) -> List<&2, String>:
  match id:
    case SNil{}:
      []
    case SCon{h, t}:
      [SCon{h, t}]

# Whether the first message comes no later than the second, by date then UID.
def no_later(~N: Data, ~time: N -> U32, ~uid: N -> U32, +a: N, +b: N) -> Bool:
  +ta = time(a)
  +tb = time(b)
  U32.is_lt(ta, tb) || (U32.is_eq(ta, tb) && U32.is_le(uid(a), uid(b)))

# An ID is present as a key; its value says whether it occurs more than once.
def thread_order.present.put(id: String, r: Map<&2, Bool> & Bool) -> Map<&2, Bool>:
  (present2, seen) = r
  Map.set(&2, Bool, present2, id, seen)

def thread_order.present(
  ids: List<&2, String>, present: Map<&2, Bool>
) -> Map<&2, Bool>:
  match ids:
    case Nil{}:
      present
    case +id <> t:
      thread_order.present(t, thread_order.present.put(id, Map.has(&2, Bool, present, id)))

# Empty IDs stop before the hit check; hits succeed even without fuel.
def reaches.next(
  +target: String, r: Map<&2, String> & String
) -> Map<&2, String> & String & Bool:
  (parents, +next) = r
  (parents, next, String.eq(next, target))

def reaches.go(
  fuel: Nat, state: Map<&2, String> & String & Bool, +target: String
) -> Map<&2, String> & Bool:
  match fuel state:
    case _ Tuple{parents, Tuple{SNil{}, _}}:
      (parents, False{})
    case _ Tuple{parents, Tuple{SCon{h, t}, True{}}}:
      (parents, True{})
    case 0n Tuple{parents, Tuple{SCon{h, t}, False{}}}:
      (parents, False{})
    case 1n+f Tuple{parents, Tuple{SCon{h, t}, False{}}}:
      reaches.go(f, reaches.next(target, Map.get(String, "", parents, SCon{h, t})), target)

def reaches(
  fuel: Nat, at: String, hit: Bool, parents: Map<&2, String>, target: String
) -> Map<&2, String> & Bool:
  reaches.go(fuel, (parents, at, hit), target)

# Unique IDs have false values, so membership must check the key.
def parent_in.next(
  +d: String, self: String, r: Map<&2, Bool> & Bool
) -> Map<&2, Bool> & Bool & String:
  (present, found) = r
  (present, found && Bool.not(String.eq(d, self)), d)

def parent_in.go(
  cands: List<&2, String>, state: Map<&2, Bool> & Bool & String, +self: String
) -> Map<&2, Bool> & String:
  match cands state:
    case _ Tuple{present, Tuple{True{}, c}}:
      (present, c)
    case Nil{} Tuple{present, Tuple{False{}, c}}:
      (present, "")
    case +d <> t Tuple{present, Tuple{False{}, c}}:
      parent_in.go(t, parent_in.next(d, self, Map.has(&2, Bool, present, d)), self)

def parent_in(
  cands: List<&2, String>, present: Map<&2, Bool>, self: String
) -> Map<&2, Bool> & String:
  parent_in.go(cands, (present, False{}, ""), self)

# Cut parents are not retried; duplicate keys retain the newest placement.
def thread_order.step.finish(
  +id: String, p: String, present3: Map<&2, Bool>, shared: Bool,
  r: Map<&2, String> & Bool
) -> Map<&2, Bool> & Map<&2, String> & String:
  (parents2, cycle) = r
  +parent = Bool.pick(String, cycle || shared, "", p)
  (present3, Map.set(&2, String, parents2, id, parent), parent)

def thread_order.step.shared(
  +id: String, +p: String, fuel: Nat, parents: Map<&2, String>,
  r: Map<&2, Bool> & Bool
) -> Map<&2, Bool> & Map<&2, String> & String:
  (present3, shared) = r
  thread_order.step.finish(id, p, present3, shared,
    reaches(fuel, p, String.eq(p, id), parents, id))

def thread_order.step.parent(
  +id: String, fuel: Nat, parents: Map<&2, String>, r: Map<&2, Bool> & String
) -> Map<&2, Bool> & Map<&2, String> & String:
  (present2, p) = r
  thread_order.step.shared(id, p, fuel, parents, Map.get(Bool, False{}, present2, id))

def thread_order.step(
  +id: String, cands: List<&2, String>, present: Map<&2, Bool>, fuel: Nat, parents: Map<&2, String>
) -> Map<&2, Bool> & Map<&2, String> & String:
  thread_order.step.parent(id, fuel, parents, parent_in(cands, present, id))

# Indexes are consumed and returned by each step, not copied with output.
def thread_order.go.next(~N: Data, ~P: Data, ~place: N -> String -> P,
  n: N, ps: List<&2, P>, r: Map<&2, Bool> & Map<&2, String> & String
) -> Map<&2, Bool> & Map<&2, String> & List<&2, P>:
  (present, parents, parent) = r
  (present, parents, place(n, parent) <> ps)

def thread_order.go(
  ~N: Data, ~P: Data, ~key: N -> String, ~candidates: N -> List<&2, String>,
  ~place: N -> String -> P, ns: List<&2, N>,
  state: Map<&2, Bool> & Map<&2, String> & List<&2, P>, +fuel: Nat
) -> List<&2, P>:
  match ns state:
    case Nil{} Tuple{present, Tuple{parents, ps}}:
      List.reverse(&2, P, ps)
    case +n <> t Tuple{present, Tuple{parents, ps}}:
      thread_order.go(~N, ~P, ~key, ~candidates, ~place, t,
        thread_order.go.next(~N, ~P, ~place, n, ps,
          thread_order.step(key(n), candidates(n), present, fuel, parents)), fuel)

# The Message-IDs of the messages, leaving out those that have none.
def ids_of(~N: Data, ~key: N -> String, ns: List<&2, N>) -> List<&2, String>:
  match ns:
    case Nil{}:
      []
    case n <> t:
      List.append(&2, String, own_id(key(n)), ids_of(~N, ~key, t))

# The thread in order, oldest first (by INTERNALDATE, then UID). Each
# message's parent is the message its In-Reply-To names, else the last
# message its References names, if the thread has it. Broken headers can
# form a cycle of parents: it is cut at the first repeat, so the newest
# message of the cycle loses its parent. A message whose Message-ID another
# message also has gets no parent, so shared IDs form no cycle either.
def thread_order(
  ~N: Data, ~P: Data, ~key: N -> String, ~candidates: N -> List<&2, String>,
  ~no_later: N -> N -> Bool, ~place: N -> String -> P, ns: List<&2, N>
) -> List<&2, P>:
  +sorted = List.sort(~N, ~no_later, ns)
  fuel = (List.length(&2, N, sorted) + 1n : Nat)
  present = thread_order.present(ids_of(~N, ~key, sorted), Map.new(&2, Bool))
  thread_order.go(~N, ~P, ~key, ~candidates, ~place, sorted, (present, Map.new(&2, String), []), fuel)
