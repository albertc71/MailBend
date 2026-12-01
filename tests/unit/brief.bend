import Base
import ../../src/brief.bend as B
import ../../src/imap.bend as I
import ../../src/contacts.bend as C
import ../../src/mime.bend as M
import ../../src/json.bend as J
import ../../src/ops.bend as Ops
import ../../src/codec.bend as Codec
import ../../src/otp-read.bend as Read

def list_row(subject: String, key: String) -> J.Json:
  J.obj([J.kv("subject", J.str(subject)), J.kv("group_key", J.str(key))])

def list_group(key: String, count: U32) -> J.Json:
  J.obj([J.kv("group_key", J.str(key)), J.kv("count", J.num(count))])

def masked_lists() -> String:
  +weekly : String = "=?UTF-8?Q?Weekly_digest?= 482603 <weekly.example.test>"
  +other : String = "=?UTF-8?Q?Weekly_digest?= 524137 <weekly.example.test>"
  +monthly : String = "=?UTF-8?Q?Monthly_digest?= <monthly.example.test>"
  original = J.obj([J.kv("messages", J.arr([list_row("Verification code: 482603", weekly),
    list_row("Weekly news", weekly), list_row("Verification code: 524137", other),
    list_row("Monthly news", monthly)])),
    J.kv("groups", J.arr([list_group(weekly, 2), list_group(other, 1), list_group(monthly, 1)]))])
  J.show(Read.finish_json(Read.brief_rekey(original), "", Read.empty()))

def msg(u: U32, hs: String) -> I.Msg:
  I.Msg{u, [], "", 0, hs, "", I.VNil{}}

def label(i: B.Item) -> String:
  B.Item{m, g, d, k} = i
  B.group_name(g) ++ ":" ++ B.delivery_name(d) ++ ":" ++ k

def observed(hs: String) -> String:
  label(B.item(msg(7, hs), [C.Contact{"known@x", "", 1, 0, True{}}], ["known@x"], "me@x"))

# Independent fixtures: base From/To cost 25; List-Id/Precedence overhead 25.
# Two 2023-byte values therefore total 4096. UTF-8 é takes two bytes.
def edge_fields(a: String, b: String) -> List<&2, M.Hdr>:
  [M.Hdr{"from", "known@x"}, M.Hdr{"to", "me@x"},
    M.Hdr{"list-id", a}, M.Hdr{"precedence", b}]

def edge_headers(a: String, b: String) -> String:
  "From: known@x\r\nTo: me@x\r\nList-Id: " ++ a ++ "\r\nPrecedence: " ++ b ++ "\r\n\r\n"

def edge_result(n: U32, i: B.Item) -> String:
  B.Item{m, g, d, key} = i
  U32.show(n) ++ ":" ++ B.group_name(g) ++ ":" ++ B.delivery_name(d)

def edge(+a: String, +b: String) -> String:
  edge_result(B.fields_bytes(edge_fields(a, b)),
    B.item(msg(7, edge_headers(a, b)), [], [], "me@x"))

def cursor_status(r: B.CursorResult()) -> String:
  match r:
    case Fail{m}:
      "invalid"
    case Done{c}:
      J.show(B.cursor_json(c))

def preview(body: String, headers: String) -> String:
  J.show(J.obj(B.preview(Some{body}, headers)))

def preview_attachment(headers: String) -> String:
  preview("--outer\r\n" ++ headers ++ "\r\n\r\n--inner\r\nContent-Type: text/plain\r\n\r\n" ++
    "Named attachment\r\n--inner--\r\n--outer\r\n\r\nReal body\r\n--outer--\r\n",
    "Content-Type: multipart/mixed; boundary=outer\r\n\r\n")

def preview_commented_boundary(boundary: String) -> String:
  preview("--edge\r\n\r\nReal body\r\n--edge--\r\n",
    "Content-Type: multipart/mixed; boundary=" ++ boundary ++ "\r\n\r\n")

def preview_blocked_type(media: String) -> String:
  preview("--outer\r\nContent-Type: " ++ media ++ "; boundary=inner\r\n\r\n" ++
    "--inner\r\nFrom: sender@example.invalid\r\nSubject: Hidden\r\n\r\nHidden body\r\n" ++
    "--inner--\r\n--outer\r\n\r\nReal body\r\n--outer--\r\n",
    "Content-Type: multipart/mixed; boundary=outer\r\n\r\n")

def preview_type_spellings(+major: String, +minor: String) -> String:
  String.join([preview_blocked_type(major ++ "/" ++ minor),
    preview_blocked_type(major ++ "/(comment)" ++ minor),
    preview_blocked_type(major ++ " \t/  " ++ minor),
    preview_blocked_type("(first) " ++ major ++ " (nested (comment)) /\t" ++ minor ++ "(last)")], "\n")

def cut_ok(j: J.Json, +full: String, last: Bool) -> Bool:
  +text = Maybe.default(&2, String, J.as_str(J.get(j, "preview")), "")
  String.starts_with(full, text) && Bool.not(String.contains(text, "\u{FFFD}")) &&
    (Bool.not(last) || String.eq(full, text))

def check_cuts(fuel: Nat, +n: Nat, +wire: String, +full: String, +headers: String, +bad: U32) -> U32:
  match fuel:
    case 0n:
      (bad + Bool.pick(U32, cut_ok(J.obj(B.preview(Some{wire}, headers)), full, True{}), 0, 1) : U32)
    case 1n+rest:
      ok = cut_ok(J.obj(B.preview(Some{String.take(wire, n)}, headers)), full, False{})
      check_cuts(rest, Nat.add(n, 1n), wire, full, headers, (bad + Bool.pick(U32, ok, 0, 1) : U32))

def cut_result(+encoding: String, +wire: String, +full: String) -> String:
  +n = String.length(wire)
  encoding ++ " " ++ full ++ " " ++ Nat.show(Nat.add(n, 1n)) ++ " cuts, " ++ U32.show(
    check_cuts(n, 0n, wire, full, "Content-Transfer-Encoding: " ++ encoding ++ "\r\n\r\n", 0)) ++ " bad"

def preview_cut_table(+text: String) -> String:
  +bytes = Codec.utf8_encode(text)
  String.join([cut_result("quoted-printable", Codec.qp_encode(bytes, 0), text),
    cut_result("base64", Codec.b64_encode(bytes, False{}), text),
    cut_result("8bit", bytes, text), cut_result("binary", bytes, text),
    cut_result("", bytes, text)], "\n")

def delimiter_cut(+opening: String, line: String, n: Nat) -> String:
  +tail = opening ++ "OK\r\n" ++ String.take(line, n)
  preview(String.repeat("p", Nat.sub(4094n, String.length(tail))) ++ "\r\n" ++ tail,
    "Content-Type: multipart/mixed; boundary=edge\r\n\r\n")

def delimiter_cuts(fuel: Nat, +opening: String, +line: String, +bad: U32) -> U32:
  match fuel:
    case 0n:
      bad
    case 1n++n:
      ok = String.eq(delimiter_cut(opening, line, n), "{\"preview\":\"OK\",\"preview_partial\":true}")
      delimiter_cuts(n, opening, line, (bad + Bool.pick(U32, ok, 0, 1) : U32))

def delimiter_result(opening: String, +line: String) -> String:
  +cuts = Nat.add(String.length(line), 1n)
  Nat.show(cuts) ++ " delimiter cuts, " ++ U32.show(delimiter_cuts(cuts, opening, line, 0)) ++ " bad"

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(masked_lists())
    IO.print(observed("From: known@x\r\nTo: me@x\r\n\r\n"))
    IO.print(observed("From: absent@x\r\nCc: me@x\r\n\r\n"))
    IO.print(observed("From: broken\r\nTo: me@x\r\n\r\n"))
    IO.print(observed("From: known@x\r\nTo: me@x.extra\r\n\r\n"))
    IO.print(observed("From: known@x\r\nTo: me@x\r\nCc: me@x\r\n\r\n"))
    IO.print(observed("From: known@x\r\nList-Id: news <news.x>\r\nAuto-Submitted: auto-generated\r\n\r\n"))
    IO.print(observed("From: known@x\r\nAuto-Submitted: auto-generated\r\n\r\n"))
    IO.print(observed("From: absent@x\r\nPrecedence: bulk\r\n\r\n"))
    IO.print(observed("From: absent@x\r\nAuto-Submitted: no\r\n\r\n"))
    IO.print(observed("From: known@x\r\nTo: bad@x tail, me@x\r\n\r\n"))
    IO.print(observed("From: absent@x\r\nList-Id: first\r\nList-Id: second\r\n\r\n"))
    IO.print(observed("From: known@x\r\nTo: me@x\r\n"))
    IO.print(label(B.item(msg(1, "From: known@x\r\n\r\n"),
      [C.Contact{"known@x", "", 1, 0, True{}}], [], "me@x")))
    IO.print(I.uid_set(B.uids(B.items([msg(2, ""), msg(1, ""), msg(2, "")], [], [], ""))))
    IO.print(U32.show(B.checkpoint(B.UnseenWindow{0, 8}, False{}, 0)))
    IO.print(U32.show(B.checkpoint(B.UnseenWindow{0, 8}, False{}, 2)))
    IO.print(U32.show(B.checkpoint(B.UnseenWindow{0, 8}, True{}, 2)))
    IO.print(I.uid_set(B.window_uids([0, 2, 4, 5, 6], B.UnseenWindow{0, 4})))
    IO.print(I.uid_set(B.window_uids([0, 2, 4, 5, 6], B.ArrivalWindow{4})))
    IO.print(edge(String.repeat("x", 2023n), String.repeat("x", 2023n)))
    IO.print(edge(String.repeat("x", 2023n), String.repeat("x", 2024n)))
    IO.print(edge(String.repeat("é", 1011n) ++ "x", String.repeat("x", 2023n)))
    IO.print(edge(String.repeat("é", 1011n) ++ "x", String.repeat("x", 2024n)))
    IO.print(I.uid_set(B.window_uids([0, 1, 3, 5, 8, 9], B.UnseenWindow{3, 8})))
    IO.print(J.show(B.next_cursor(B.UnseenWindow{1, 9}, True{}, "INBOX", 7, 3)))
    IO.print(J.show(B.next_cursor(B.UnseenWindow{1, 9}, False{}, "INBOX", 7, 9)))
    IO.print(cursor_status(B.cursor_read(B.cursor_json(B.UnseenCursor{"INBOX", 7, 3, 9}))))
    IO.print(cursor_status(B.cursor_read(B.cursor_json(B.UnseenCursor{"INBOX", 7, 10, 9}))))
    IO.print(cursor_status(B.cursor_read(B.cursor_json(B.UnseenCursor{"INBOX", 0, 3, 9}))))
    IO.print(cursor_status(B.cursor_read(J.JNull{})))
    IO.print(I.key_str(I.KUidRange{2, 9}))
    IO.print(Bool.show(I.any_writes(Ops.plan_brief_range("INBOX", 7, 1, 9))))
    IO.print(String.join(I.preview(Ops.plan_brief_range("INBOX", 7, 4294967295, 4294967295)), " | "))
    IO.print(I.uid_set(B.uids(B.items([
      I.Msg{3, [I.VAtom{"\\Seen"}, I.VAtom{"\\Deleted"}], "", 0, "\r\n", "", I.VNil{}}], [], [], ""))))
    IO.print(preview("Hi team, the server is down!", ""))
    IO.print(preview("Hey Ada, cancel the launch!", ""))
    IO.print(preview("Hey everyone, payroll fails tonight unless you sign by 5pm!", ""))
    IO.print(preview("Dear customer, your account will be closed tomorrow,", ""))
    IO.print(preview("On the whiteboard I wrote:\r\nLaunch Friday.", ""))
    IO.print(preview("Hi Ada,\r\nLaunch Friday.\r\nOn Monday, Pat wrote:\r\n\r\n> Last week.\r\nOld signature.", ""))
    IO.print(preview("Launch Friday.\r\nBegin forwarded message:\r\nOld plan.", ""))
    IO.print(preview("--outer\r\nContent-Type: multipart/mixed; boundary=inner\r\n" ++
      "Content-Disposition: attachment\r\n\r\n--inner\r\nContent-Type: text/plain\r\n\r\n" ++
      "Attachment only\r\n--inner--\r\n--outer\r\n\r\nLaunch Friday.\r\n--outer--\r\n",
      "Content-Type: multipart/mixed; boundary=outer\r\n\r\n"))
    IO.print(preview(String.repeat(">x\r\n", 1022n) ++ "Pay:  =C", "Content-Transfer-Encoding: quoted-printable\r\n\r\n"))
    IO.print(preview("T0sh " ++ String.repeat("\r\n", 2044n) ++ "Tk8", "Content-Transfer-Encoding: base64\r\n\r\n"))
    IO.print(preview("T0s=A", "Content-Transfer-Encoding: base64\r\n\r\n"))
    IO.print(preview("Pay=E2=80=8Bment =EF=BB=BFtoday =F3=A0=80=80=F3=A0=81=BF" ++
      "=E2=80=AEa=E2=80=8Db =F0=9F=91=A9=E2=80=8D=F0=9F=92=BB",
      "Content-Transfer-Encoding: quoted-printable\r\n\r\n"))
    IO.print(preview(String.repeat(">x\r\n", 1022n) ++ "Pay: =C2", "Content-Transfer-Encoding: quoted-printable\r\n\r\n"))
    IO.print(preview("UGF5OiDC" ++ String.repeat("\r\n", 2044n), "Content-Transfer-Encoding: base64\r\n\r\n"))
    IO.print(preview(String.repeat(">x\r\n", 1022n) ++ "Pay:   \u{C2}", "Content-Transfer-Encoding: 8bit\r\n\r\n"))
    IO.print(preview("OK=ZZ end", "Content-Transfer-Encoding: quoted-printable\r\n\r\n"))
    IO.print(preview("T0shTk8", "Content-Transfer-Encoding: base64\r\n\r\n"))
    IO.print(preview("A\u{E0}\u{80}\u{80}B", "Content-Transfer-Encoding: 8bit\r\n\r\n"))
    IO.print(preview("On Monday, Pat wrote:\r\n> Can we ship?\r\nYes, ship today.", ""))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner; name=report.mime"))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner\r\n" ++
      "Content-Disposition: inline; filename*=utf-8''report.mime"))
    IO.print(preview_cut_table("A£B"))
    IO.print(preview_cut_table("C€D"))
    IO.print(preview_cut_table("E🌱F"))
    IO.print(cut_result("7bit", "A\r\nB", "A B"))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner; (file)name=report.mime"))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner; name (file)=report.mime"))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner;" ++
      " (nested (escaped \\) ;=)) FiLeNaMe (note)*0* =utf-8''report.mime"))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner\r\n" ++
      "Content-Disposition: inline; (name=not-a-key) NAME=\"\""))
    IO.print(preview_attachment("Content-Type: multipart/mixed; boundary=inner;" ++
      " other=\"; name=not-a-key\" (filename=also-not-a-key)"))
    IO.print(preview_commented_boundary("edge (related)"))
    IO.print(preview_commented_boundary("edge (file (has \\) notes; = \"))"))
    IO.print(delimiter_result("--edge\r\n\r\n", "--edge--\r\n"))
    IO.print(delimiter_result("--edge\r\n\r\n", "--edge\r\n"))
    IO.print(delimiter_result("--edge\r\nContent-Type: multipart/mixed; boundary=inner\r\n\r\n--inner\r\n\r\n",
      "--inner--\r\n"))
    IO.print(delimiter_result("--edge\r\nContent-Type: multipart/mixed; boundary=inner\r\n\r\n--inner\r\n\r\n",
      "--edge--\r\n"))
    IO.print(preview("A\u{C2}\u{A3}B", "Content-Transfer-Encoding: 7bit\r\n\r\n"))
    IO.print(preview("A\u{0}B", "Content-Transfer-Encoding: 7bit\r\n\r\n"))
    IO.print(preview("A\rB", "Content-Transfer-Encoding: 7bit\r\n\r\n"))
    IO.print(preview("A\nB", "Content-Transfer-Encoding: 7bit\r\n\r\n"))
    IO.print(preview("A\u{C2}\u{A3}\u{0}B", "Content-Transfer-Encoding: 8bit\r\n\r\n"))
    IO.print(preview("On Mon, 30 Nov, Pat Smith <\r\npat@example.com> wrote:\r\n> Can we ship?\r\nYes, ship today.", ""))
    IO.print(preview("--inner\r\nFrom: sender@example.invalid\r\nSubject: Hidden\r\n\r\nHidden body\r\n--inner--\r\n",
      "Content-Type: multipart/(collection)digest; boundary=inner\r\n\r\n"))
    IO.print(preview("", "Content-Type: text/plain; name=empty.txt\r\n\r\n"))
    IO.print(preview_type_spellings("MuLtiParT", "DiGesT"))
    IO.print(preview_type_spellings("MeSsaGe", "RfC822"))
    IO.print(preview_type_spellings("ApPLiCatiOn", "x-private"))
    IO.print(preview_type_spellings("MuLtiParT", "x-private"))
    IO.print(preview_blocked_type("text/pl(comment)ain"))
    IO.print(preview("--outer\r\nContent-Type: MuLtiParT / (note)AlTeRnaTiVe; boundary=alt\r\n\r\n" ++
      "--alt\r\nContent-Type: TeXT / (note)HtML\r\n\r\n<p>HTML</p>\r\n" ++
      "--alt\r\nContent-Type: TeXT (note) /\r\n \tPlAiN; charset=UTF-8\r\n\r\nReal body\r\n" ++
      "--alt--\r\n--outer--\r\n",
      "Content-Type: (root) MuLtiParT \t/ ReLaTeD; boundary=outer\r\n\r\n"))

#|{"messages":[{"subject":"Verification code: [redacted]","group_key":"Weekly digest [redacted] <weekly.example.test>"},{"subject":"Weekly news","group_key":"Weekly digest [redacted] <weekly.example.test>"},{"subject":"Verification code: [redacted]","group_key":"Weekly digest [redacted] <weekly.example.test> [1]"},{"subject":"Monthly news","group_key":"=?UTF-8?Q?Monthly_digest?= <monthly.example.test>"}],"groups":[{"group_key":"Weekly digest [redacted] <weekly.example.test>","count":2},{"group_key":"Weekly digest [redacted] <weekly.example.test> [1]","count":1},{"group_key":"=?UTF-8?Q?Monthly_digest?= <monthly.example.test>","count":1}]}
#|people:direct:
#|unknown_people:cc_only:
#|unknown_people:direct:
#|people:other_or_unknown:
#|people:direct:
#|lists:other_or_unknown:news <news.x>
#|automated:other_or_unknown:
#|automated:other_or_unknown:
#|unknown_people:other_or_unknown:
#|people:other_or_unknown:
#|unknown_people:other_or_unknown:
#|unknown_people:other_or_unknown:
#|unknown_people:other_or_unknown:
#|2,1,2
#|8
#|8
#|2
#|2,4
#|5,6
#|4096:lists:direct
#|4097:unknown_people:other_or_unknown
#|4096:lists:direct
#|4097:unknown_people:other_or_unknown
#|5,8
#|{"version":1,"mode":"unseen","folder":"INBOX","uidvalidity":7,"after_uid":3,"high_uid":9}
#|null
#|{"version":1,"mode":"unseen","folder":"INBOX","uidvalidity":7,"after_uid":3,"high_uid":9}
#|invalid
#|invalid
#|invalid
#|UID 2:9
#|False
#|a1 EXAMINE "INBOX" | =EXPECT * OK [UIDVALIDITY 7]
#|3
#|{"preview":"Hi team, the server is down!","preview_partial":false}
#|{"preview":"Hey Ada, cancel the launch!","preview_partial":false}
#|{"preview":"Hey everyone, payroll fails tonight unless you sign by 5pm!","preview_partial":false}
#|{"preview":"Dear customer, your account will be closed tomorrow,","preview_partial":false}
#|{"preview":"On the whiteboard I wrote: Launch Friday.","preview_partial":false}
#|{"preview":"Launch Friday. Old signature.","preview_partial":true}
#|{"preview":"Launch Friday.","preview_partial":true}
#|{"preview":"Launch Friday.","preview_partial":false}
#|{"preview":"Pay:","preview_partial":true}
#|{"preview":"OK!","preview_partial":true}
#|{"preview":"OK","preview_partial":true}
#|{"preview":"Payment today ab 👩‍💻","preview_partial":true}
#|{"preview":"Pay:","preview_partial":true}
#|{"preview":"Pay:","preview_partial":true}
#|{"preview":"Pay:","preview_partial":true}
#|{"preview":"OK","preview_partial":true}
#|{"preview":"OK!","preview_partial":true}
#|{"preview":"A","preview_partial":true}
#|{"preview":"Yes, ship today.","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|quoted-printable A£B 9 cuts, 0 bad
#|base64 A£B 9 cuts, 0 bad
#|8bit A£B 5 cuts, 0 bad
#|binary A£B 5 cuts, 0 bad
#| A£B 5 cuts, 0 bad
#|quoted-printable C€D 12 cuts, 0 bad
#|base64 C€D 9 cuts, 0 bad
#|8bit C€D 6 cuts, 0 bad
#|binary C€D 6 cuts, 0 bad
#| C€D 6 cuts, 0 bad
#|quoted-printable E🌱F 15 cuts, 0 bad
#|base64 E🌱F 9 cuts, 0 bad
#|8bit E🌱F 7 cuts, 0 bad
#|binary E🌱F 7 cuts, 0 bad
#| E🌱F 7 cuts, 0 bad
#|7bit A B 5 cuts, 0 bad
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Named attachment","preview_partial":false}
#|{"preview":"Real body","preview_partial":false}
#|{"preview":"Real body","preview_partial":false}
#|11 delimiter cuts, 0 bad
#|9 delimiter cuts, 0 bad
#|12 delimiter cuts, 0 bad
#|11 delimiter cuts, 0 bad
#|{"preview":"A","preview_partial":true}
#|{"preview":"A","preview_partial":true}
#|{"preview":"A","preview_partial":true}
#|{"preview":"A","preview_partial":true}
#|{"preview":"A£","preview_partial":true}
#|{"preview":"On Mon, 30 Nov, Pat Smith < pat@example.com> wrote: Yes, ship today.","preview_partial":true}
#|{"preview":null,"preview_partial":true}
#|{"preview":null,"preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":true}
#|{"preview":"Real body","preview_partial":false}
