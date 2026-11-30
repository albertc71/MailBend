import Base
import ./codec.bend as C
import ./folder-status.bend as Status
import ./imap.bend as I
import ./json.bend as J
import ./policy.bend as Policy
import ./refresh-delta.bend as Refresh

type Checkpoint is Data:
  Checkpoint{folder: String, uidnext: U32, uidvalidity: U32}

type Arrival is Data:
  Unchanged{}
  Advanced{}
  ResetRequired{}

type Observation is Data:
  Observed{arrival: Arrival, uidnext: U32, uidvalidity: U32}
  Unknown{reason: String}

def folder_name(f: Checkpoint) -> String:
  Checkpoint{name, _, _} = f
  name

def max_folders() -> Nat:
  20n

def max_name_bytes() -> U32:
  1024

def checkpoint_number(m: Maybe<&2, J.Json>) -> Maybe<&2, U32>:
  match m:
    case Some{J.JNum{+raw}}:
      Bool.pick(Maybe<&2, U32>, Status.number(raw), U32.read(raw), None{})
    case _:
      None{}

def checkpoint.fields(folder: Maybe<&2, String>, next: Maybe<&2, U32>, validity: Maybe<&2, U32>)
  -> Maybe<&2, Checkpoint>:
  match folder next validity:
    case Some{+f} Some{+n} Some{+v}:
      valid = Bool.not(String.is_empty(f)) && Status.scalars_valid(f) &&
        U32.is_le(C.utf8_len(f), max_name_bytes()) && Bool.not(U32.is_zero(n) || U32.is_zero(v))
      +name = Bool.pick(String, Status.inbox_name(f), "INBOX", f)
      Bool.pick(Maybe<&2, Checkpoint>, valid, Some{Checkpoint{name, n, v}}, None{})
    case _ _ _:
      None{}

def checkpoint(item: J.Json) -> Maybe<&2, Checkpoint>:
  match item:
    case J.JObj{+kvs}:
      match kvs:
        case J.JCons{_, J.JCons{_, J.JCons{_, J.JEnd{}}}}:
          checkpoint.fields(J.as_str(J.find(kvs, "folder")), checkpoint_number(J.find(kvs, "uidnext")),
            checkpoint_number(J.find(kvs, "uidvalidity")))
        case _:
          None{}
    case _:
      None{}

def includes_folder(cps: List<&2, Checkpoint>, +name: String) -> Bool:
  match cps:
    case []:
      False{}
    case cp <> tail:
      String.eq(folder_name(cp), name) || includes_folder(tail, name)

def request.add(cp: Maybe<&2, Checkpoint>, +rev: List<&2, Checkpoint>)
  -> Result<&2, &2, String, List<&2, Checkpoint>>:
  match cp:
    case None{}:
      Fail{"each arrival checkpoint needs a valid folder, positive uidnext and positive uidvalidity"}
    case Some{+cp}:
      Bool.pick(Result<&2, &2, String, List<&2, Checkpoint>>, includes_folder(rev, folder_name(cp)),
        Fail{"arrival_checkpoints repeats a folder"}, Done{cp <> rev})

def request.go(items: J.Json, left: Nat, acc: Result<&2, &2, String, List<&2, Checkpoint>>)
  -> Result<&2, &2, String, List<&2, Checkpoint>>:
  match items left acc:
    case _ _ Fail{reason}:
      Fail{reason}
    case J.JEnd{} _ Done{rev}:
      Done{List.reverse(&2, Checkpoint, rev)}
    case _ 0n Done{_}:
      Fail{"arrival_checkpoints accepts at most 20 folders"}
    case J.JCons{item, tail} 1n+left Done{rev}:
      request.go(tail, left, request.add(checkpoint(item), rev))
    case _ _ _:
      Fail{"invalid arrival_checkpoints array"}

def request(value: J.Json) -> Result<&2, &2, String, List<&2, Checkpoint>>:
  match value:
    case J.JArr{J.JCons{item, tail}}:
      request.go(J.JCons{item, tail}, max_folders(), Done{[]})
    case _:
      Fail{"arrival_checkpoints needs at least one folder"}

def known(same_validity: Bool, +previous: U32, +next: U32, validity: U32) -> Observation:
  match same_validity:
    case False{}:
      Observed{ResetRequired{}, next, validity}
    case True{}:
      +advanced = U32.is_lt(previous, next)
      +arrival = Bool.pick(Arrival, advanced, Advanced{}, Unchanged{})
      Bool.pick(Observation, U32.is_le(previous, next), Observed{arrival, next, validity},
        Unknown{"uidnext_regressed"})

def observation(cp: Checkpoint, count: Status.Count) -> Observation:
  match cp count:
    case _ Status.Unknown{reason}:
      Unknown{Status.unknown_name(reason)}
    case Checkpoint{_, previous, old_validity} Status.Known{_, _, next, +validity, _}:
      known(U32.is_eq(old_validity, validity), previous, next, validity)

def arrival_name(a: Arrival) -> String:
  match a:
    case Unchanged{}:
      "unchanged"
    case Advanced{}:
      "advanced"
    case ResetRequired{}:
      "reset_required"

def entry(folder: String, observed: Observation) -> J.Json:
  match observed:
    case Observed{state, next, validity}:
      J.obj([J.kv("folder", J.str(folder)), J.kv("state", J.str(arrival_name(state))),
        J.kv("uidnext", J.num(next)), J.kv("uidvalidity", J.num(validity))])
    case Unknown{reason}:
      J.obj([J.kv("folder", J.str(folder)), J.kv("state", J.str("unknown")),
        J.kv("reason", J.str(reason))])

def count_named(es: List<&2, Status.Entry>, +name: String) -> Status.Count:
  match es:
    case []:
      Status.Unknown{Status.NotReturned{}}
    case Status.Entry{I.Folder{folder, _, _}, count} <> t:
      Bool.pick(Status.Count, String.eq(name, folder), count, count_named(t, name))

type ResultRows is Data:
  ResultRows{rows: List<&2, J.Json>, complete: Bool}

def row_put(name: String, observed: Observation, tail: ResultRows) -> ResultRows:
  match observed tail:
    case Observed{state, next, validity} ResultRows{rows, complete}:
      ResultRows{entry(name, Observed{state, next, validity}) <> rows, complete}
    case Unknown{reason} ResultRows{rows, _}:
      ResultRows{entry(name, Unknown{reason}) <> rows, False{}}

def result_rows(cps: List<&2, Checkpoint>, +entries: List<&2, Status.Entry>) -> ResultRows:
  match cps:
    case []:
      ResultRows{[], True{}}
    case +cp <> tail:
      +name = folder_name(cp)
      row_put(name, observation(cp, count_named(entries, name)), result_rows(tail, entries))

def requested_folders(cps: List<&2, Checkpoint>) -> List<&2, I.Folder>:
  match cps:
    case []:
      []
    case cp <> tail:
      I.Folder{folder_name(cp), "", []} <> requested_folders(tail)

def folder_names(cps: List<&2, Checkpoint>) -> List<&2, String>:
  match cps:
    case []:
      []
    case cp <> tail:
      folder_name(cp) <> folder_names(tail)

def poll_name(name: String) -> Bool:
  match name:
    case "LIST":
      True{}
    case "STATUS":
      True{}
    case "CAPABILITY":
      True{}
    case _:
      False{}

def response_head_ok(head: Refresh.ResponseHead) -> Bool:
  match head:
    case Refresh.NamedResponse{_, Refresh.InvalidName{}}:
      False{}
    case Refresh.NamedResponse{name, Refresh.BareName{}}:
      Bool.not(poll_name(name))
    case Refresh.NamedResponse{_, Refresh.NameWithArguments{}}:
      True{}
    case Refresh.NumberedResponse{_, _, _, Refresh.InvalidName{}}:
      False{}
    case Refresh.NumberedResponse{"EXISTS", valid, zero, _}:
      valid || zero
    case Refresh.NumberedResponse{"RECENT", valid, zero, _}:
      valid || zero
    case Refresh.NumberedResponse{name, valid, _, _}:
      valid && Bool.not(poll_name(name))

def response_line_ok(wire: String) -> Bool:
  match wire:
    case SCon{'*', SCon{' ', body}}:
      response_head_ok(Refresh.response_head(body, True{}))
    case SCon{'*', _}:
      False{}
    case _:
      True{}

def prefixes_ok(lines: List<&2, I.RLine>) -> Bool:
  match lines:
    case []:
      True{}
    case I.RLine{wire, _} <> t:
      response_line_ok(wire) && prefixes_ok(t)

def capabilities(+lines: List<&2, I.RLine>) -> Maybe<&2, List<&2, String>>:
  # Only the authenticated CAPABILITY command's unique reply is evidence.
  Status.caps_go(I.after_line(lines, I.tag(1) ++ " ", False{}), Status.caps(lines), True{})

def fast_listing(listing: Status.Listing, +rs: List<&2, Status.Record>,
  wanted: List<&2, I.Folder>) -> List<&2, Status.Entry>:
  match listing:
    case Status.Listed{+folders}:
      Status.evidence_entries(folders, rs, Status.assigned(rs, folders))
    case Status.TooMany{}:
      Status.unknown_entries(wanted, Status.ResultLimit{})
    case Status.Unlisted{}:
      Status.unknown_entries(wanted, Status.InvalidResponse{})

def fast_entries(ok: Bool, +replies: List<&2, I.RLine>, wanted: List<&2, I.Folder>)
  -> List<&2, Status.Entry>:
  match ok:
    case True{}:
      fast_listing(Status.listed(replies), Status.records(replies, False{}), wanted)
    case False{}:
      Status.unknown_entries(wanted, Status.CommandFailed{})

def listed_status(folders: List<&2, I.Folder>, +name: String, +count: Status.Count)
  -> Status.Count:
  match folders:
    case []:
      Status.Unknown{Status.NotReturned{}}
    case I.Folder{listed, _, attrs} <> tail:
      Bool.pick(Status.Count, String.eq(name, listed),
        Bool.pick(Status.Count, Policy.selectable(attrs), count, Status.Unknown{Status.NotSelectable{}}),
        listed_status(tail, name, count))

def fallback_entries(es: List<&2, Status.Entry>, +folders: List<&2, I.Folder>)
  -> List<&2, Status.Entry>:
  match es:
    case []:
      []
    case Status.Entry{+f, count} <> t:
      Status.Entry{f, listed_status(folders, Status.folder_name(f), count)} <>
        fallback_entries(t, folders)

def fallback_listing(listing: Status.Listing, +wanted: List<&2, I.Folder>, lines: List<&2, I.RLine>)
  -> List<&2, Status.Entry>:
  match listing:
    case Status.Listed{folders}:
      fallback_entries(Status.batch_entries(wanted, lines, 3, False{}), folders)
    case Status.TooMany{}:
      Status.unknown_entries(wanted, Status.ResultLimit{})
    case Status.Unlisted{}:
      Status.unknown_entries(wanted, Status.InvalidResponse{})

def fallback_scope(ok: Bool, +lines: List<&2, I.RLine>, wanted: List<&2, I.Folder>)
  -> List<&2, Status.Entry>:
  match ok:
    case True{}:
      fallback_listing(Status.listed(Status.replies(lines, 2)), wanted, lines)
    case False{}:
      Status.unknown_entries(wanted, Status.CommandFailed{})

def entries(fast: Bool, prefixes: Bool, +lines: List<&2, I.RLine>, +wanted: List<&2, I.Folder>)
  -> List<&2, Status.Entry>:
  match fast prefixes:
    case _ False{}:
      Status.unknown_entries(wanted, Status.InvalidResponse{})
    case True{} True{}:
      fast_entries(String.eq(I.status(lines, 2), "OK"), Status.replies(lines, 2), wanted)
    case False{} True{}:
      fallback_scope(String.eq(I.status(lines, 2), "OK"), lines, wanted)

def probe_missing(cs: Maybe<&2, List<&2, String>>) -> Bool:
  match cs:
    case Some{caps}:
      Bool.not(I.has_cap(caps, "LIST-STATUS"))
    case None{}:
      False{}

def probe_lines(+lines: List<&2, I.RLine>) -> Bool:
  prefixes_ok(lines) && probe_missing(capabilities(lines))

def should_fallback(p: Policy.Proc) -> Bool:
  match p:
    case Policy.ProcOk{5, output, _}:
      probe_lines(I.frame(output))
    case _:
      False{}

def process_wire(usable: Bool, +fast: Bool, wire: String, wanted: List<&2, I.Folder>)
  -> List<&2, Status.Entry>:
  match usable:
    case True{}:
      +lines = I.frame(wire)
      entries(fast, Status.capabilities_match(capabilities(lines), fast, False{}) &&
        prefixes_ok(lines), lines, wanted)
    case False{}:
      Status.unknown_entries(wanted, Status.HelperFailure{})

def result(p: Policy.Proc, fast: Bool, +cps: List<&2, Checkpoint>) -> ResultRows:
  match p:
    case Policy.ProcOk{+code, out, _}:
      result_rows(cps, process_wire(U32.is_eq(code, 0) || U32.is_eq(code, 5), fast, out,
        requested_folders(cps)))
    case _:
      result_rows(cps, Status.unknown_entries(requested_folders(cps), Status.HelperFailure{}))
