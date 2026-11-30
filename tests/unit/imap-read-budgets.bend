# Exercise the real read plans with generated reply lengths. Count repetitions
# without allocating the largest wire transcripts in the interpreter.
import Base
import ../../src/codec.bend as C
import ../../src/image.bend as Image
import ../../src/imap.bend as I
import ../../src/imap-transport.bend as Transport
import ../../src/ops.bend as Ops
import ../../src/thread.bend as Thread

def mib(n: U32) -> U32:
  (n * 1048576 : U32)

def uids(n: Nat, +uid: U32) -> List<&2, U32>:
  match n:
    case 0n:
      []
    case 1n+rest:
      uid <> uids(rest, (uid + 1 : U32))

def ids(n: Nat, +id: U32) -> List<&2, String>:
  match n:
    case 0n:
      []
    case 1n+rest:
      ("<ref" ++ U32.show(id) ++ "@example.test>") <> ids(rest, (id + 1 : U32))

def ranges(n: Nat, +section: U32, +size: U32) -> List<&2, Ops.PartRange>:
  match n:
    case 0n:
      []
    case 1n+rest:
      Ops.PartRange{[section], size} <> ranges(rest, (section + 1 : U32), size)

def fold_ref() -> U32:
  +refs = String.join(ids(40n, 10), " ")
  (C.utf8_len("References: " ++ refs ++ "\r\n\r\n") +
    425 * C.utf8_len(" " ++ refs ++ "\r\n") : U32)

def keyword_metadata() -> U32:
  keywords = (8192 * C.utf8_len(" " ++ String.repeat("k", 128n)) - 1 : U32)
  (C.utf8_len("* FLAGS ()\r\n* OK [PERMANENTFLAGS ()]\r\n") + 2 * keywords + 4096 : U32)

type Fixture is Data:
  Fixture{
    name: String, plan: List<&2, I.Cmd>, raw: U32, encoded: U32, commands: U32, ceiling: U32
  }

def ascii(name: String, plan: List<&2, I.Cmd>, +raw: U32, commands: U32, ceiling: U32)
  -> Fixture:
  Fixture{name, plan, raw, raw, commands, ceiling}

# The FETCH literal(s) can double on stdout. Include 4 KiB for the FETCH
# envelope and the other replies in the session.
def content(name: String, plan: List<&2, I.Cmd>, +payload: U32, commands: U32, ceiling: U32)
  -> Fixture:
  Fixture{name, plan, (4096 + payload : U32), (4096 + 2 * payload : U32), commands, ceiling}

def cases() -> List<&2, Fixture>:
  +thread = Ops.plan_thread_search(["Custom", "INBOX", "Sent", "Archive"],
    Thread.search_keys(ids(Thread.max_ids(), 1)))
  +folder_row = C.utf8_len("* LIST () \"/\" \"" ++ String.repeat("x", 200n) ++ "\"\r\n")
  +search_line = (C.utf8_len("* SEARCH\r\n") + 3050401 * C.utf8_len(" 4294967295") : U32)
  +esearch_line = (C.utf8_len("* ESEARCH (TAG \"a3\") UID ALL  COUNT 3050394\r\n") +
    3050394 * C.utf8_len("4294967295,") : U32)
  +body = mib(16)
  +download = mib(25)
  +image = (Image.encoded_ceiling("base64") + 1 : U32)
  +width = Image.quota_round(Image.quota_new())
  +main_cap = mib(128)
  +metadata = keyword_metadata()
  +large_greeting_reply = (mib(34) + 4096 : U32)
  [
    ascii("capability discovery", Ops.plan_search_capabilities(), mib(32), 1, main_cap),
    ascii("17 MiB greeting and CAPABILITY", Ops.plan_search_capabilities(),
      large_greeting_reply, 1, main_cap),
    ascii("17 MiB greeting and tagged completion", Ops.plan_search_capabilities(),
      large_greeting_reply, 1, main_cap),
    ascii("folder status", Ops.plan_folder_status(["INBOX"], False{}, False{}),
      mib(32), 2, main_cap),
    ascii("quota roots", Ops.plan_quota(), mib(60), 1, main_cap),
    ascii("folder discovery", Ops.plan_probe(), mib(60), 2, main_cap),
    ascii("LIST 5000 folders", Ops.plan_folders(), (5000 * folder_row + 4096 : U32), 2, main_cap),
    ascii("LIST and LSUB", Ops.plan_folder_scan(), (10000 * folder_row + 4096 : U32), 3, main_cap),
    ascii("role inventory", Ops.plan_roles(), mib(60), 1, main_cap),
    ascii("SEARCH", Ops.plan_search("INBOX", []), (search_line + 4096 : U32), 2, main_cap),
    ascii("ESEARCH", Ops.plan_search_uids("INBOX", [], True{}, None{}),
      (esearch_line + 4096 : U32), 3, main_cap),
    ascii("new now with keywords", Ops.plan_new_now("INBOX"), metadata, 1, main_cap),
    ascii("brief with keywords", Ops.plan_brief("INBOX", False{}, 0), metadata, 1, main_cap),
    ascii("empty brief range with keywords", Ops.plan_brief_range("INBOX", 1, 5, 5),
      metadata, 1, main_cap),
    ascii("reread flags with keywords", Ops.plan_reread_flags("INBOX", [1]),
      (metadata + C.utf8_len("* 1 FETCH (UID 1 FLAGS (\\Seen))\r\n") : U32), 2, main_cap),
    ascii("20 folded summaries", Ops.plan_headers("INBOX", uids(20n, 1)),
      (20 * (fold_ref() + 256) + 4096 : U32), 2, main_cap),
    content("largest summary literal", Ops.plan_headers("INBOX", [1]),
      (mib(60) - 4096 : U32), 2, main_cap),
    content("body structure", Ops.plan_parts("INBOX", 1), (mib(60) - 4096 : U32),
      2, main_cap),
    content("full message", Ops.plan_get("INBOX", 1, body), body, 2, main_cap),
    content("body range", Ops.plan_part("INBOX", 1, 1, [1], body), body, 2, main_cap),
    content("attachment download", Ops.plan_part("INBOX", 1, 1, [1], download),
      download, 2, main_cap),
    content("image round", Ops.plan_image_round("INBOX", 1,
      [Ops.PartRead{1, ranges(U32.to_nat(width), 1, image)}]), (width * image : U32), 2, main_cap),
    ascii("thread 50 IDs over four folders", thread, 65536, 604, main_cap),
    ascii("thread at transcript ceiling", thread, mib(60), 604, main_cap),
    content("thread headers", Ops.plan_thread_headers([Ops.FolderUids{"INBOX", [1]},
      Ops.FolderUids{"Sent", [2]}]), (mib(60) - 4096 : U32), 4, main_cap),
    content("range item without headers", [I.CExamine{"INBOX"}, I.CFetch{[1],
      [I.IPart{[1], body}, I.IPart{[2], body}]}], (2 * body : U32), 2, main_cap)
  ]

def admitted(+b: Transport.Budget, +raw: U32, encoded: U32, commands: U32) -> Bool:
  Transport.Budget{bytes, millis} = b
  # The production helper checks raw bytes first. The Bend process separately
  # checks encoded bytes. At 4 Mbit/s, transfer needs a millisecond per 500 bytes.
  time = (30000 + (raw + 499) / 500 + 100 * commands : U32)
  U32.is_le(raw, mib(60)) && U32.is_le(encoded, bytes) && U32.is_le(time, millis)

def report_budget(name: String, raw: U32, encoded: U32, +commands: U32, actual_commands: U32,
  +ceiling: U32, budget: Transport.Budget) -> String:
  Transport.Budget{+bytes, +millis} = budget
  fits = admitted(Transport.Budget{bytes, millis}, raw, encoded, commands)
  name ++ " " ++ Bool.show(fits && U32.is_eq(bytes, ceiling) &&
    U32.is_eq(actual_commands, commands) && U32.is_le(millis, 300000))

def report(f: Fixture) -> String:
  Fixture{name, +plan, raw, encoded, commands, ceiling} = f
  report_budget(name, raw, encoded, commands, I.tag_count(plan), ceiling,
    Transport.budget_for(None{}, plan))

def reports(fs: List<&2, Fixture>) -> List<&2, String>:
  match fs:
    case Nil{}:
      []
    case f <> rest:
      report(f) <> reports(rest)

def command_share(before: Transport.Budget, after: Transport.Budget) -> Bool:
  Transport.Budget{+bytes, +short} = before
  Transport.Budget{same, long} = after
  U32.is_eq(bytes, same) && U32.is_eq(long, (short + 150 : U32)) &&
    U32.is_le((30000 + (bytes + 524287) / 524288 * 1000 : U32), short)

def override_kept(b: Transport.Budget) -> Bool:
  Transport.Budget{bytes, millis} = b
  U32.is_eq(bytes, 262144) && U32.is_eq(millis, 10000)

def deadline(b: Transport.Budget, expected: U32) -> Bool:
  Transport.Budget{_, millis} = b
  U32.is_eq(millis, expected)

def main() -> IO(Unit):
  +probe = Ops.plan_search_capabilities()
  do IO<Unit>:
    IO.print(String.join(reports(cases()), "\n"))
    IO.print("command share " ++ Bool.show(command_share(Transport.budget_for(None{}, probe),
      Transport.budget_for(None{}, I.CStatus{"Archive", False{}} <>
        I.CExpectWord{"STATUS"} <> probe))))
    IO.print("CAPABILITY deadline " ++ Bool.show(deadline(Transport.budget_for(None{}, probe),
      299150)))
    IO.print("EXAMINE deadline " ++ Bool.show(deadline(Transport.budget_for(None{},
      Ops.plan_new_now("INBOX")), 300000)))
    IO.print("SEARCH deadline " ++ Bool.show(deadline(Transport.budget_for(None{},
      Ops.plan_search("INBOX", [])), 300000)))
    IO.print("ESEARCH deadline " ++ Bool.show(deadline(Transport.budget_for(None{},
      Ops.plan_search_uids("INBOX", [], True{}, None{})), 300000)))
    IO.print("explicit override " ++ Bool.show(override_kept(Transport.budget_for(
      Some{Transport.Budget{262144, 10000}}, Ops.plan_folder_scan()))))

#|capability discovery True
#|17 MiB greeting and CAPABILITY True
#|17 MiB greeting and tagged completion True
#|folder status True
#|quota roots True
#|folder discovery True
#|LIST 5000 folders True
#|LIST and LSUB True
#|role inventory True
#|SEARCH True
#|ESEARCH True
#|new now with keywords True
#|brief with keywords True
#|empty brief range with keywords True
#|reread flags with keywords True
#|20 folded summaries True
#|largest summary literal True
#|body structure True
#|full message True
#|body range True
#|attachment download True
#|image round True
#|thread 50 IDs over four folders True
#|thread at transcript ceiling True
#|thread headers True
#|range item without headers True
#|command share True
#|CAPABILITY deadline True
#|EXAMINE deadline True
#|SEARCH deadline True
#|ESEARCH deadline True
#|explicit override True
