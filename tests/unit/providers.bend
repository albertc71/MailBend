# iCloud setup output and print-only safety defaults.

import Base
import ../../src/providers.bend as P

def render_text(r: Result<&2, &2, String, String>) -> String:
  match r:
    case Done{text}:
      text
    case Fail{reason}:
      reason

def succeeds(r: Result<&2, &2, String, String>) -> Bool:
  match r:
    case Done{text}:
      True{}
    case Fail{reason}:
      False{}

def safe(+text: String) -> Bool:
  Bool.not(String.contains(text, "MAILBEND_APP_PASSWORD")) &&
    Bool.not(String.contains(text, "MAILBEND_CA_FILE"))

def rendered(r: Result<&2, &2, String, String>, shell: String, json: String) -> Bool:
  match r:
    case Done{+text}:
      safe(text) && String.contains(text, shell) && String.contains(text, json)
    case Fail{reason}:
      False{}

def refused(r: Result<&2, &2, String, String>) -> Bool:
  match r:
    case Done{text}:
      False{}
    case Fail{+reason}:
      safe(reason) && Bool.not(String.contains(reason, "```"))

def retired_refusals(providers: List<&2, String>) -> Bool:
  match providers:
    case Nil{}:
      True{}
    case provider <> rest:
      +result = P.render(provider, "reader@web.de")
      refused(result) && String.contains(render_text(result), "Supported names: icloud.") &&
        retired_refusals(rest)

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(P.shell_quote("o'hara+$`whoami`@example.com"))
    IO.print(Bool.show(succeeds(P.render("ICLOUD", "reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("unknown", "reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("outlook", "reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("hotmail.com", "reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("office365", "reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("icloud", "reader@example.com\nexport BAD=1"))))
    IO.print(Bool.show(succeeds(P.render("icloud", "Name <reader@example.com>"))))
    IO.print(Bool.show(succeeds(P.render("icloud", "reader@example.com (comment)"))))
    IO.print(Bool.show(succeeds(P.render("icloud", " reader@example.com"))))
    IO.print(Bool.show(succeeds(P.render("icloud", "no-address"))))
    IO.print(Bool.show(rendered(P.render("icloud", "reader@example.com"),
      "export MAILBEND_EMAIL='reader@example.com'\nexport MAILBEND_LOGIN=''\n",
      "{\"env\":{\"MAILBEND_EMAIL\":\"reader@example.com\",\"MAILBEND_LOGIN\":\"\",\"MAILBEND_PASSWORD_FILE\":\"/absolute/path/to/mailbend-password\",\"MAILBEND_IMAP_HOST\":\"imap.mail.me.com\",\"MAILBEND_IMAP_PORT\":\"993\",\"MAILBEND_SMTP_HOST\":\"smtp.mail.me.com\",\"MAILBEND_SMTP_PORT\":\"587\",\"MAILBEND_SMTP_TLS_MODE\":\"starttls\",\"MAILBEND_READ_ONLY\":\"1\",\"MAILBEND_SAVE_SENT\":\"1\"}}")))
    +output : String = render_text(P.render("icloud", "reader@example.com"))
    IO.print(Bool.show(String.contains(output, "\nTier: documented; existing default profile, not newly live-tested\n") &&
      String.contains(output, "\nReviewed: 2026-10-31\nUsername: ") &&
      String.contains(output, "\nSources:\nhttps://support.apple.com/102525\nhttps://support.apple.com/102654\n")))
    IO.print(P.reviewed_on())
    IO.print(Bool.show(retired_refusals(["gmail", "yahoo", "aol", "fastmail", "zoho", "gmx",
      "web.de", "WEB.DE", "mailbox.org", "posteo", "proton-bridge"])))

#|'o'"'"'hara+$`whoami`@example.com'
#|True
#|False
#|False
#|False
#|False
#|False
#|False
#|False
#|False
#|False
#|True
#|True
#|2026-10-31
#|True
