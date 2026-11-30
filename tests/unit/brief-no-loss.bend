# Synthetic compatibility corpus for attachment names and brief preview prose.

import Base
import ../../src/brief.bend as B
import ../../src/codec.bend as C
import ../../src/json.bend as J
import ../../src/mime.bend as M

def excerpt(body: String) -> String:
  j = J.obj(B.preview(Some{C.utf8_encode(body)}, ""))
  Maybe.default(&2, String, J.as_str(J.get(j, "preview")), "")

def main() -> IO(Unit):
  do IO<Unit>:
    # Comment-free attachment names pinned to origin/main at 223a607.
    IO.print(M.file_name("application/pdf", "attachment; filename=report(1).pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=report(2).pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=file (1).pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=file (March) final.pdf; size=3"))
    IO.print(M.file_name("application/pdf; name=Q3(final).pdf", "attachment"))
    IO.print(M.file_name("application/pdf", "attachment; filename=\u{C3}\u{A9}t\u{C3}\u{A9} (final).pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=Ops report.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=report(final.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=(draft.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=notes (draft"))
    IO.print(M.file_name("application/pdf", "attachment; filename=report.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=\"Q1; final (notes).pdf\""))
    IO.print(M.file_name("application/pdf", "attachment; filename*=utf-8''caf%C3%A9.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename*0=\"Q1 (final)\"; filename*1=.pdf"))
    # Structured comments may still be removed immediately before or after the value.
    IO.print(M.file_name("application/pdf", "attachment; filename=(notes)report.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename= (notes)report.pdf"))
    IO.print(M.file_name("application/pdf", "attachment; filename=report.pdf (notes (nested)) (more); size=3"))
    IO.print(M.file_name("application/pdf", "attachment; filename=\"report (final).pdf\"(notes)"))
    # Preserve every prose line kept by 39d907f, with evidenced attributions removed.
    IO.print(excerpt("On Friday, cancel the shipment.\r\nPat <pat@example.invalid> wrote:\r\n> Ship today."))
    IO.print(excerpt("On Friday, cancel the shipment\r\nPat <pat@example.invalid> wrote:\r\n> Ship today."))
    IO.print(excerpt("On Friday, cancel the shipment!\r\nPat <pat@example.invalid> wrote:\r\n> Ship today."))
    IO.print(excerpt("On your first question, use staging.\r\nOn the second, wait for approval."))
    IO.print(excerpt("Hi Ada, cancel the shipment!\r\n> Ship today.\r\nRegards,\r\nPat"))
    IO.print(excerpt("Dear Ada,\r\nOn Friday, use staging.\r\nOn Monday, Pat wrote:\r\n> Ship to production."))
    IO.print(excerpt("On Monday, Pat wrote:\r\n> Use production?\r\nNo, use staging."))
    IO.print(excerpt("> Start now?\r\nWait until noon.\r\n> Use production?\r\nUse staging."))
    IO.print(excerpt("On the whiteboard I wrote:\r\nUse staging."))
    IO.print(excerpt("Use staging.\r\n-- \r\nPat Smith\r\nOperations"))
    IO.print(excerpt("On Mon, 30 Nov, Pat Smith <\r\npat@example.invalid> wrote:\r\n> Start now?\r\nWait until noon."))
    IO.print(excerpt("On Mon, 30 Nov, Pat Smith <pat@example.invalid>\r\nwrote:\r\n> Start now?\r\nWait until noon."))
    IO.print(excerpt("On Friday, use staging.\r\nwrote:\r\n> Start now?\r\nWait until noon."))
    IO.print(excerpt("On Friday, use staging. <pat@example.invalid>\r\nwrote:\r\n> Start now?\r\nWait until noon."))
    IO.print(excerpt("On the whiteboard I wrote <@>\r\nwrote:\r\n> Start now?\r\nWait until noon."))
    IO.print(excerpt("On Mon, 30 Nov, Pat Smith <pat@example.invalid>\r\nwrote:\r\nWait until noon."))

#|report(1).pdf
#|report(2).pdf
#|file (1).pdf
#|file (March) final.pdf
#|Q3(final).pdf
#|été (final).pdf
#|Ops report.pdf
#|report(final.pdf
#|(draft.pdf
#|notes (draft
#|report.pdf
#|Q1; final (notes).pdf
#|café.pdf
#|Q1 (final).pdf
#|report.pdf
#|report.pdf
#|report.pdf
#|report (final).pdf
#|On Friday, cancel the shipment. Pat <pat@example.invalid> wrote:
#|On Friday, cancel the shipment Pat <pat@example.invalid> wrote:
#|On Friday, cancel the shipment! Pat <pat@example.invalid> wrote:
#|On your first question, use staging. On the second, wait for approval.
#|Hi Ada, cancel the shipment! Regards, Pat
#|On Friday, use staging.
#|No, use staging.
#|Wait until noon. Use staging.
#|On the whiteboard I wrote: Use staging.
#|Use staging. -- Pat Smith Operations
#|Wait until noon.
#|Wait until noon.
#|On Friday, use staging. wrote: Wait until noon.
#|On Friday, use staging. <pat@example.invalid> wrote: Wait until noon.
#|On the whiteboard I wrote <@> wrote: Wait until noon.
#|On Mon, 30 Nov, Pat Smith <pat@example.invalid> wrote: Wait until noon.
