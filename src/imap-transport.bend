# Output budgets for typed IMAP plans and one retry for a pre-session fault.

import Base
import ./imap.bend as I
import ./policy.bend as Policy
import ./helper-contract.bend as Helper

type Budget is Data:
  Budget{bytes: U32, millis: U32}

def max_output() -> U32:
  134217728

def add_room(a: U32, b: U32) -> U32:
  U32.min(max_output(), (a + b : U32))

def literal_room(max: U32) -> U32:
  (2 * U32.min(max, 67108864) : U32)

def literal_rooms(items: List<&2, I.Item>) -> U32:
  match items:
    case Nil{}:
      0
    case I.IFull{max} <> t:
      add_room(literal_room(max), literal_rooms(t))
    case I.IPart{section, max} <> t:
      add_room(literal_room(max), literal_rooms(t))
    case _ <> t:
      literal_rooms(t)

def fetch_room(uids: List<&2, U32>, +per_uid: U32, acc: U32) -> U32:
  match uids:
    case Nil{}:
      acc
    case _ <> t:
      fetch_room(t, per_uid, add_room(acc, per_uid))

def budget.fetch(uids: List<&2, U32>, +literals: U32, bytes: U32, millis: U32) -> Budget:
  # A literal's transcript can use two bytes per octet. The extra room is
  # for summary fields, headers, and BODYSTRUCTURE.
  Budget{fetch_room(uids, add_room(65536, literals), bytes),
    Bool.pick(U32, U32.is_zero(literals), millis, 45000)}

def budget.go(plan: List<&2, I.Cmd>, acc: Budget) -> Budget:
  match plan acc:
    case Nil{} _:
      acc
    case I.CSearch{_} <> t Budget{bytes, millis}:
      budget.go(t, Budget{add_room(bytes, 32768), millis})
    case I.CFetch{uids, items} <> t Budget{bytes, millis}:
      budget.go(t, budget.fetch(uids, literal_rooms(items), bytes, millis))
    case _ <> t _:
      budget.go(t, acc)

def budget_for(plan: List<&2, I.Cmd>, override: Maybe<&2, Budget>) -> Budget:
  match override:
    case Some{budget}:
      budget
    case None{}:
      budget.go(plan, Budget{1048576, 30000})

def transient_marker() -> String:
  "mailbend-connect: transient\n"

def transient(p: Policy.Proc) -> Bool:
  match p:
    case Policy.ProcOk{3, SNil{}, err}:
      String.starts_with(err, transient_marker())
    case _:
      False{}

def unmark(p: Policy.Proc) -> Policy.Proc:
  match p:
    case Policy.ProcOk{3, SNil{}, err}:
      Policy.ProcOk{3, "", Policy.strip_prefix(err, transient_marker())}
    case _:
      p

def attempt(path: String, input: String, budget: Budget) -> IO(Policy.Proc):
  Budget{bytes, millis} = budget
  Helper.run(path, "mailbend-tls", ["imap"], input, bytes, millis)

def run.retry(again: Bool, first: Policy.Proc, path: String, input: String, budget: Budget)
  -> IO(Policy.Proc):
  match again:
    case False{}:
      IO.pure(Policy.Proc, unmark(first))
    case True{}:
      Budget{bytes, millis} = budget
      do IO<Policy.Proc>:
        last : Policy.Proc <- attempt(path, input, Budget{bytes, U32.min(millis, 10000)})
        return unmark(last)

def run.choose(writes: Bool, +path: String, +plan: List<&2, I.Cmd>,
  override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  match writes:
    case True{}:
      do IO<Policy.Proc>:
        p : Policy.Proc <- attempt(path, I.script(plan), Budget{max_output(), 300000})
        return unmark(p)
    case False{}:
      +budget = budget_for(plan, override)
      +input = I.script(plan)
      do IO<Policy.Proc>:
        +first : Policy.Proc <- attempt(path, input, budget)
        run.retry(transient(first), first, path, input, budget)

def run(path: String, +plan: List<&2, I.Cmd>, override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  run.choose(I.any_writes(plan), path, plan, override)
