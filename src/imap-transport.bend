# IMAP helper budgets and one retry for a pre-session fault.

import Base
import ./imap.bend as I
import ./policy.bend as Policy
import ./helper-contract.bend as Helper

type Budget is Data:
  Budget{bytes: U32, millis: U32}

# Search results, header literals and untagged replies can fill the
# helper's transcript regardless of the requested page or body range.
def default_budget() -> Budget:
  Budget{134217728, 300000}

def budget_for(override: Maybe<&2, Budget>) -> Budget:
  match override:
    case Some{budget}:
      budget
    case None{}:
      default_budget()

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

def run.choose(writes: Bool, +path: String, plan: List<&2, I.Cmd>,
  +override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  match writes:
    case True{}:
      do IO<Policy.Proc>:
        p : Policy.Proc <- attempt(path, I.script(plan), default_budget())
        return unmark(p)
    case False{}:
      +budget = budget_for(override)
      +input = I.script(plan)
      do IO<Policy.Proc>:
        +first : Policy.Proc <- attempt(path, input, budget)
        run.retry(Maybe.is_none(&2, Budget, override) && transient(first), first, path, input,
          budget)

def run(path: String, +plan: List<&2, I.Cmd>, override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  run.choose(I.any_writes(plan), path, plan, override)

def run_mutation(path: String, plan: List<&2, I.Cmd>) -> IO(Policy.Proc):
  do IO<Policy.Proc>:
    p : Policy.Proc <- attempt(path, I.mutation_script(plan), default_budget())
    return unmark(p)
