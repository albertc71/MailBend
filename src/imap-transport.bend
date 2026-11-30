# IMAP helper budgets and one retry for a pre-session fault.

import Base
import ./imap.bend as I
import ./policy.bend as Policy
import ./helper-contract.bend as Helper

type Budget is Data:
  Budget{bytes: U32, millis: U32}

def max_bytes() -> U32:
  134217728

def add_bytes(a: U32, b: U32) -> U32:
  U32.min((a + b : U32), max_bytes())

def body_bytes(max: U32) -> U32:
  (2 * U32.min(max, (max_bytes() / 2 : U32)) : U32)

# Match MAX_LINE in the native helper.
def line_bytes() -> U32:
  33554432

# EXAMINE has seven required untagged replies in IMAP4rev1:
# FLAGS, EXISTS, RECENT, UNSEEN, PERMANENTFLAGS, UIDNEXT and UIDVALIDITY.
def examine_bytes() -> U32:
  U32.min((7 * line_bytes() : U32), max_bytes())

# The helper allows 60 MiB of raw transcript per session and encodes each
# byte in at most two stdout bytes. HEADER.FIELDS and BODYSTRUCTURE can
# include literals with no smaller product limit.
def literal_bytes() -> U32:
  125829120

# Leave room for UID, flags, date and size on each FETCH response.
def fetch_bytes(items: List<&2, I.Item>) -> U32:
  match items:
    case Nil{}:
      (line_bytes() + 262144 : U32)
    case I.IHeaders{} <> rest:
      add_bytes(literal_bytes(), fetch_bytes(rest))
    case I.IContactHeaders{} <> rest:
      add_bytes(body_bytes(4097), fetch_bytes(rest))
    case I.IStructure{} <> rest:
      add_bytes(literal_bytes(), fetch_bytes(rest))
    case I.IFull{max} <> rest:
      add_bytes(body_bytes(max), fetch_bytes(rest))
    case I.IPart{section, max} <> rest:
      add_bytes(body_bytes(max), fetch_bytes(rest))
    case _ <> rest:
      fetch_bytes(rest)

def add_fetches(uids: List<&2, U32>, +each: U32, bytes: U32) -> U32:
  match uids:
    case Nil{}:
      bytes
    case uid <> rest:
      add_fetches(rest, each, add_bytes(bytes, each))

def read_bytes(plan: List<&2, I.Cmd>, bytes: U32) -> U32:
  match plan:
    case Nil{}:
      # LOGOUT can emit both an untagged BYE and a tagged completion.
      add_bytes(bytes, (2 * line_bytes() : U32))
    # There is no product bound on a folder inventory. Keep the previous
    # ceiling for any plan that lists one, including SPECIAL-USE and LSUB.
    case I.CList{} <> rest:
      max_bytes()
    case I.CListRoles{} <> rest:
      max_bytes()
    case I.CListStatus{_} <> rest:
      max_bytes()
    case I.CLsub{} <> rest:
      max_bytes()
    # QUOTAROOT can name any number of roots, each with its own QUOTA reply.
    case I.CGetQuotaRoot{_} <> rest:
      max_bytes()
    case I.CExamine{_} <> rest:
      read_bytes(rest, add_bytes(bytes, examine_bytes()))
    case I.CCapability{} <> rest:
      read_bytes(rest, add_bytes(bytes, line_bytes()))
    case I.CStatus{_, _} <> rest:
      read_bytes(rest, add_bytes(bytes, line_bytes()))
    # Both search forms can return all matches, even for a one-message page.
    case I.CSearch{keys} <> rest:
      read_bytes(rest, add_bytes(bytes, line_bytes()))
    case I.CSearchUidSet{keys} <> rest:
      read_bytes(rest, add_bytes(bytes, line_bytes()))
    case I.CFetch{uids, items} <> rest:
      read_bytes(rest, add_fetches(uids, fetch_bytes(items), bytes))
    case _ <> rest:
      read_bytes(rest, bytes)

def max_millis() -> U32:
  300000

def keeps_main_deadline(plan: List<&2, I.Cmd>) -> Bool:
  match plan:
    case Nil{}:
      False{}
    case I.CExamine{_} <> rest:
      True{}
    case I.CSearch{_} <> rest:
      True{}
    case I.CSearchUidSet{_} <> rest:
      True{}
    case _ <> rest:
      keeps_main_deadline(rest)

def transfer_deadline(bytes: U32, commands: U32) -> U32:
  # Round up a second per 500,000 bytes. The allowance already includes
  # ranges and any stdout expansion. Expectations take no wire round trip.
  transfer = ((bytes + 499999) / 500000 : U32)
  round_trip = (150 * U32.min(commands, (max_millis() / 150 : U32)) : U32)
  U32.min(max_millis(), (30000 + 1000 * transfer + round_trip : U32))

def read_deadline(keep_main: Bool, bytes: U32, commands: U32) -> U32:
  match keep_main:
    case True{}:
      max_millis()
    case False{}:
      transfer_deadline(bytes, commands)

def budget_for(override: Maybe<&2, Budget>, +plan: List<&2, I.Cmd>) -> Budget:
  match override:
    case Some{budget}:
      budget
    case None{}:
      +commands = I.tag_count(plan)
      greeting = add_bytes(1048576, line_bytes())
      # One completion per wire command. Clamp the count before multiplying.
      completions = (U32.min(commands, (max_bytes() / line_bytes() : U32)) *
        line_bytes() : U32)
      +bytes = read_bytes(plan, add_bytes(greeting, completions))
      Budget{bytes, read_deadline(keeps_main_deadline(plan), bytes, commands)}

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
  +override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  match writes:
    case True{}:
      do IO<Policy.Proc>:
        p : Policy.Proc <- attempt(path, I.script(plan), Budget{max_bytes(), 300000})
        return unmark(p)
    case False{}:
      +budget = budget_for(override, plan)
      +input = I.script(plan)
      do IO<Policy.Proc>:
        +first : Policy.Proc <- attempt(path, input, budget)
        run.retry(Maybe.is_none(&2, Budget, override) && transient(first), first, path, input,
          budget)

def run(path: String, +plan: List<&2, I.Cmd>, override: Maybe<&2, Budget>) -> IO(Policy.Proc):
  run.choose(I.any_writes(plan), path, plan, override)
