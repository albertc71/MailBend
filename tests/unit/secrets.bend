# Unit tests for src/secrets.bend: the local secret scan's rules, what it
# reads of an outgoing message, and its limits. Fake secrets only.

import Base
import ../../src/codec.bend as C
import ../../src/mime.bend as M
import ../../src/secrets.bend as Secrets
import ../../src/otp.bend as Otp

def show_scan(s: Secrets.Scan) -> String:
  match s:
    case Secrets.Found{part}:
      "found in " ++ part
    case Secrets.Incomplete{reason}:
      "incomplete: " ++ reason
    case Secrets.Clean{}:
      "clean"

def found_flag(s: Secrets.Scan) -> String:
  match s:
    case Secrets.Found{part}:
      "T"
    case Secrets.Incomplete{reason}:
      "I"
    case Secrets.Clean{}:
      "F"

# Whether the scan finds a secret in each body text.
def secret_flags(ts: List<&2, String>) -> String:
  match ts:
    case Nil{}:
      ""
    case t <> rest:
      found_flag(Secrets.secret_scan([], t, [])) ++ secret_flags(rest)

def flags(xs: List<&2, Bool>) -> String:
  match xs:
    case Nil{}:
      ""
    case x <> t:
      Bool.pick(String, x, "T", "F") ++ flags(t)

def github_token() -> String:
  "ghp_" ++ String.repeat("a1B2", 9n)

def pem() -> String:
  "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAfakefakefake\n-----END RSA PRIVATE KEY-----\n"

# Texts that hold a secret.
def secrets() -> List<&2, String>:
  [
    "-----BEGIN RSA PRIVATE KEY-----\nMIIE",
    "x\n-----BEGIN OPENSSH PRIVATE KEY-----",
    "-----BEGIN PGP PRIVATE KEY BLOCK-----",
    "the key AKIAIOSFODNN7EXAMPLE works",
    "token: " ++ github_token(),
    "(xoxb-123456789012-abcdefABCDEF)",
    "sk-ant-api03-abcdefghijklmnop",
    "Password: hunter22",
    "  PWD = s3cret!x",
    "intro\npasscode:   7391-ab more",
    "> Password: hunter22",
    "On Monday you wrote:\n> > >Password: hunter22\n> thanks",
    ">\tpwd=abc123x",
    "Your Apple Account verification code is 482603.",
    "Use this Google verification code: 054173",
    "Password reset code: 123456",
    "GitHub authentication code: 09527138",
    "Notice-verification code: 482603"
  ]

# Texts that only look like one.
def lookalikes() -> List<&2, String>:
  [
    "-----BEGIN PUBLIC KEY-----",
    "the AKIA prefix marks an AWS access key",
    "XAKIAIOSFODNN7EXAMPLE",
    "my_" ++ github_token(),
    "ghp_short",
    "sk-ant-",
    "Password: required",
    "Your password: (see the vault)",
    "Passwords must have 8 characters: 2 digits",
    "Order number: 607142",
    "Hotel booking confirmation code is 482603.",
    "Your order confirmation code is 482603.",
    "Reservation confirmation code: 482603",
    "Door security code: 482603",
    "Alarm security code: 482603",
    "Your verification code expires in 120000 seconds",
    "Verification code: 123456789",
    "Verification code: 123",
    "Verification code: ab042751",
    "password:",
    "> Password: required",
    "x > Password: hunter22",
    ""
  ]

# `s` as UTF-16LE, each character followed by a NUL.
def wide(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{c, t}:
      SCon{c, SCon{'\0', wide(t)}}

def text_entity(headers: String, body: String) -> String:
  headers ++ "\r\n" ++ body

# A forwarded message whose single text part holds `body`, encoded by
# `cte`, in the charset `cs`.
def forwarded_in(cs: String, cte: String, body: String) -> String:
  text_entity("Subject: fwd\r\nContent-Type: text/plain; charset=" ++ cs ++ "\r\n" ++
    "Content-Transfer-Encoding: " ++ cte ++ "\r\n", body)

def forwarded(cte: String, body: String) -> String:
  forwarded_in("utf-8", cte, body)

# A forwarded message holding `inner` forwarded inside it, `n` times over,
# each level with a boundary of its own.
def nested(n: Nat, inner: String) -> String:
  match n:
    case Zero{}:
      inner
    case Succ{+k}:
      +b = "b" ++ Nat.show(k)
      text_entity("Subject: fwd\r\nContent-Type: multipart/mixed; boundary=\"" ++ b ++ "\"\r\n",
        "--" ++ b ++ "\r\nContent-Type: text/plain\r\n\r\nsee below\r\n--" ++ b ++
          "\r\nContent-Type: message/rfc822\r\n\r\n" ++ nested(k, inner) ++ "\r\n--" ++ b ++
          "--\r\n")

# `inner` inside `n` levels of multipart/mixed, each with a boundary of its
# own, in one message.
def multiparts(n: Nat, inner: String) -> String:
  match n:
    case Zero{}:
      inner
    case Succ{+k}:
      +b = "m" ++ Nat.show(k)
      text_entity("Content-Type: multipart/mixed; boundary=\"" ++ b ++ "\"\r\n",
        "--" ++ b ++ "\r\n" ++ multiparts(k, inner) ++ "\r\n--" ++ b ++ "--\r\n")

# A forwarded message with a text part and a part of type `ctype` holding
# `data` in base64.
def with_part(ctype: String, data: String) -> String:
  text_entity("Subject: keys\r\nContent-Type: multipart/mixed; boundary=\"k\"\r\n",
    "--k\r\nContent-Type: text/plain\r\n\r\nthe key you asked for\r\n--k\r\n" ++
      "Content-Type: " ++ ctype ++ "\r\nContent-Transfer-Encoding: base64\r\n\r\n" ++
      C.b64_encode(data, False{}) ++ "\r\n--k--\r\n")

def eml(data: String) -> M.Attach:
  M.Attach{"forwarded-message.eml", "message/rfc822", data}

# An encoded word: `bytes` in base64, labelled `cs`.
def b_word(cs: String, bytes: String) -> String:
  "=?" ++ cs ++ "?B?" ++ C.b64_encode(bytes, False{}) ++ "?="

def subject(value: String) -> M.Attach:
  eml("Subject: " ++ value ++ "\r\n\r\nsee the subject\r\n")

def subject_in(cs: String, bytes: String) -> M.Attach:
  subject(b_word(cs, bytes))

# A forwarded subject with a password line behind 75 quote marks, whose
# value is two encoded words: an emoji labelled iso-8859-1, then three
# emoji and a digit labelled `cs`. With the first word read in Windows-1252
# and the second as UTF-8, the value is 8 characters long and its digit is
# the 94th character of the line, within the 96 that the rule reads.
def quoted_password_in(cs: String) -> M.Attach:
  +face = C.utf8_encode("\u{1F600}")
  subject(String.repeat(">", 75n) ++ " Password: " ++ b_word("iso-8859-1", face) ++ " " ++
    b_word(cs, String.repeat(face, 3n) ++ "2"))

# `n` words of 5 characters each, built without deep recursion.
def words(n: Nat, acc: String) -> String:
  match n:
    case 0n:
      acc
    case 1n+k:
      words(k, "word " ++ acc)

def binary(data: String) -> M.Attach:
  M.Attach{"blob.bin", "application/octet-stream", data}

# 1,048,555 bytes of words, then `tail`: a tail of 21 bytes ends exactly at
# the 1 MB the scan reads of the parts that are not text.
def fill(tail: String) -> String:
  words(209711n, tail)

def scan_atts(atts: List<&2, M.Attach>) -> String:
  show_scan(Secrets.secret_scan([M.Hdr{"subject", "Hello"}], "See the attachment.", atts))

def check_rules() -> IO(Unit):
  do IO<Unit>:
    IO.print(secret_flags(secrets()) ++ " " ++ secret_flags(lookalikes()))
    IO.print(flags([Secrets.scannable_encoding("", ""),
      Secrets.scannable_encoding("Base64", "UTF-8"),
      Secrets.scannable_encoding(" quoted-printable ", "iso-8859-1"),
      Secrets.scannable_encoding("x-uuencode", ""),
      Secrets.scannable_encoding("7bit", "UTF-16LE"),
      Secrets.scannable_encoding("", "utf-7")]))

def check_fields() -> IO(Unit):
  +secret : String = "Password: hunter22"
  do IO<Unit>:
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], "See you at noon.", [])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", secret}], "Hi", [])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], "Hi\n" ++ secret, [])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"},
      M.Hdr{"to", "\"" ++ github_token() ++ "\" <a@x.com>"}], "Hi", [])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"},
      M.Hdr{"in-reply-to", "<" ++ github_token() ++ "@x.com>"}], "Hi", [])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}],
      "Hi\0", [])))

def check_attachments() -> IO(Unit):
  +secret : String = "Password: hunter22"
  do IO<Unit>:
    IO.print(scan_atts([M.Attach{"notes.txt", "text/plain", "x\n" ++ secret}]))
    IO.print(scan_atts([M.Attach{"AKIAIOSFODNN7EXAMPLE.txt", "text/plain", "x"}]))
    IO.print(scan_atts([M.Attach{"bill.pdf", "application/pdf", "%PDF-1.7 no secret here"}]))
    IO.print(scan_atts([M.Attach{"config.json", "application/json",
      "{\"token\": \"" ++ github_token() ++ "\"}"}]))
    IO.print(scan_atts([M.Attach{"id_rsa", "application/octet-stream", pem()}]))
    IO.print(scan_atts([M.Attach{"creds.env", "application/octet-stream", "DB_" ++ secret}]))
    IO.print(scan_atts([M.Attach{"creds.env", "application/octet-stream", secret}]))
    IO.print(scan_atts([M.Attach{"photo.png", "image/png",
      "\u{89}PNG\0no secret"}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain", wide(secret)}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain",
      SCon{Char.from_u32(255), SCon{Char.from_u32(254), wide(secret)}}}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain; charset=utf-16", "x"}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain; charset*=ISO-2022-KR''utf-16",
      "hello"}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain; charset=utf-16", "x"},
      M.Attach{"notes.txt", "text/plain", secret}]))
    IO.print(scan_atts([M.Attach{"notes.txt", "text/plain", secret},
      M.Attach{"wide.txt", "text/plain; charset=utf-16", "x"}]))
    IO.print(scan_atts([M.Attach{"id_rsa", "application/octet-stream", pem()},
      M.Attach{"notes.txt", "text/plain", secret}]))
    IO.print(scan_atts([M.Attach{"wide.txt", "text/plain; charset=utf-16", "x"},
      M.Attach{"id_rsa", "application/octet-stream", pem()}]))

def check_forwards() -> IO(Unit):
  +secret : String = "Password: hunter22"
  +key : String = "AKIAIOSFODNN7EXAMPLE"
  # A password line of 55 characters read as UTF-8, ending in the digit that
  # makes its value a password; byte by byte it is 99 characters long.
  +long : String = "Password: " ++ String.repeat("\u{C3}\u{A9}", 44n) ++ "2"
  +plain = forwarded("7bit", "nothing to see\r\n")
  do IO<Unit>:
    IO.print(scan_atts([eml(plain)]))
    IO.print(scan_atts([eml(forwarded("base64", C.b64_encode(secret, False{})))]))
    IO.print(scan_atts([eml(forwarded("quoted-printable", "Pass=\r\nword: hunter=322"))]))
    IO.print(scan_atts([eml(nested(2n, forwarded("7bit", secret)))]))
    IO.print(scan_atts([eml(nested(3n, forwarded("7bit", secret)))]))
    IO.print(scan_atts([eml(nested(3n, plain))]))
    IO.print(scan_atts([eml(text_entity("Subject: fwd\r\n" ++
      "Content-Type: multipart/mixed; boundary*=ISO-2022-KR''council\r\n",
      "--council\r\nContent-Type: text/plain\r\n\r\n" ++ secret ++ "\r\n--council--\r\n"))]))
    IO.print(scan_atts([eml(forwarded("x-uuencode", "begin 644 x"))]))
    IO.print(scan_atts([eml(forwarded_in("unicode", "base64", C.b64_encode(wide(secret),
      False{})))]))
    IO.print(scan_atts([eml(forwarded_in("iso-10646-ucs-2", "base64",
      C.b64_encode(wide(secret), False{})))]))
    IO.print(scan_atts([eml(forwarded_in("csUnicode", "base64", C.b64_encode(wide(secret),
      False{})))]))
    IO.print(scan_atts([eml(forwarded_in("unicodefeff", "base64", C.b64_encode(wide(secret),
      False{})))]))
    IO.print(scan_atts([eml(with_part("application/octet-stream; name=\"id_rsa\"", pem()))]))
    IO.print(scan_atts([eml(with_part("message/global", "Subject: inner\r\n\r\n" ++ secret))]))
    IO.print(scan_atts([eml("Subject: Deploy\r\nX-Deploy-Token: " ++ github_token() ++
      "\r\n\r\nsee the header\r\n")]))
    IO.print(scan_atts([subject_in("utf-8", key)]))
    IO.print(scan_atts([subject_in("koi8-r", key)]))
    IO.print(scan_atts([subject_in("shift_jis", key)]))
    IO.print(scan_atts([subject_in("utf-7", key)]))
    IO.print(scan_atts([subject_in("iso-2022-kr", key)]))
    IO.print(scan_atts([subject_in("hz-gb-2312", key)]))
    IO.print(scan_atts([subject_in("utf-16", key)]))
    IO.print(scan_atts([subject_in("utf-16le", wide(key))]))
    IO.print(scan_atts([subject_in("iso-2022-kr", "hello")]))
    IO.print(scan_atts([subject_in("koi8-r", long)]))
    IO.print(scan_atts([subject_in("shift_jis", long)]))
    IO.print(scan_atts([quoted_password_in("koi8-r")]))
    IO.print(scan_atts([quoted_password_in("shift_jis")]))
    IO.print(scan_atts([subject_in("utf-8", C.utf8_encode("Password: 1月2日"))]))
    IO.print(scan_atts([M.Attach{"key.eml", "message/rfc822", pem()}]))
    IO.print(scan_atts([eml(multiparts(7n, forwarded("7bit", secret)))]))
    IO.print(scan_atts([eml(multiparts(8n, forwarded("7bit", secret)))]))

def check_limits() -> IO(Unit):
  +secret : String = "Password: hunter22"
  do IO<Unit>:
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209700n, ""),
      [M.Attach{"notes.txt", "text/plain", secret}])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209710n, ""),
      [M.Attach{"notes.txt", "text/plain", secret}])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209700n, ""),
      [M.Attach{"creds.env", "application/octet-stream", secret}])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209710n, ""),
      [M.Attach{"creds.env", "application/octet-stream", secret}])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209716n, ""),
      [M.Attach{"creds.env", "application/octet-stream", secret}])))
    IO.print(scan_atts([binary(fill("x\n" ++ secret ++ "\n" ++ words(10n, "")))]))
    IO.print(scan_atts([binary(fill("xx\n" ++ secret ++ "\n" ++ words(10n, "")))]))
    IO.print(scan_atts([binary(fill("xxx")), binary(secret)]))
    IO.print(scan_atts([binary(fill("xxxx")), binary(secret)]))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(209520n, ""),
      [M.Attach{"sample.eml", "message/rfc822", "Subject: " ++ words(80n, "") ++
        "\r\n\r\nHello"}])))
    IO.print(show_scan(Secrets.secret_scan([M.Hdr{"subject", "Lunch"}], words(207000n, ""),
      [subject_in("koi8-r", String.repeat("\u{C1}", 3000n)),
        M.Attach{"creds.env", "application/octet-stream", String.repeat("x", 5000n) ++ "\n" ++
          secret}])))

def check_otp(s: String, hint: Bool) -> IO(Unit):
  +reading = Otp.scan(s, hint, True{})
  IO.print(Bool.pick(String, Otp.detected(reading), "sensitive: ", "ordinary: ") ++ Otp.shown(reading))

def main() -> IO(Unit):
  do IO<Unit>:
    check_rules()
    check_fields()
    check_attachments()
    check_forwards()
    check_limits()
    check_otp("Your Apple Account Code is: 482603.", False{})
    check_otp("Use this Google verification code: 054173", False{})
    check_otp("09527138 is your GitHub authentication code.", False{})
    check_otp("Your bank sign-in code is 4827. Repeat: A4827. Order number: 607142.", False{})
    check_otp("Use code 4821 to reset your password.", False{})
    check_otp("Booking confirmation code: 482603. Door security code: 482603.", False{})
    check_otp("Password reset requested for your account.", False{})
    check_otp("Use this magic link to sign in.", False{})
    check_otp("Booking 482603 confirmed. Forgot your password? Reset your password at example.com", False{})
    check_otp("Reset your password: 482603.", False{})
    check_otp("482603 is valid for 10 minutes.", True{})
    check_otp("An order number: 607142.", False{})
    IO.print(show_scan(Secrets.secret_scan([], "482603 is your verification code.", [])))
    IO.print(show_scan(Secrets.secret_scan([], "Reset your password: 482603.", [])))
    IO.print(show_scan(Secrets.secret_scan([], "Magic link: 482603.", [])))

#|TTTTTTTTTTTTTTTTTT FFFFFFFFFFFFFFFFFFFFFFF
#|TTTFFF
#|clean
#|found in the subject field
#|found in the body
#|found in the to field
#|found in the in-reply-to field
#|incomplete: the body cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|found in attachment 1 > text/plain
#|found in the name of attachment 1
#|clean
#|found in attachment 1 > application/json
#|found in attachment 1 > application/octet-stream
#|clean
#|found in attachment 1 > application/octet-stream
#|clean
#|incomplete: attachment 1 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|incomplete: attachment 1 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|incomplete: the text part attachment 1 > text/plain cannot be decoded
#|incomplete: the text part attachment 1 > text/plain cannot be decoded
#|found in attachment 2 > text/plain
#|found in attachment 1 > text/plain
#|found in attachment 2 > text/plain
#|found in attachment 2 > application/octet-stream
#|clean
#|found in attachment 1 > message/rfc822 > text/plain
#|found in attachment 1 > message/rfc822 > text/plain
#|found in attachment 1 > message/rfc822 > message/rfc822 > message/rfc822 > text/plain
#|incomplete: attachment 1 > message/rfc822 > message/rfc822 > message/rfc822 > message/rfc822 nests forwarded messages more than 3 levels deep
#|incomplete: attachment 1 > message/rfc822 > message/rfc822 > message/rfc822 > message/rfc822 nests forwarded messages more than 3 levels deep
#|found in attachment 1 > message/rfc822 > text/plain
#|incomplete: the text part attachment 1 > message/rfc822 > text/plain cannot be decoded
#|incomplete: attachment 1 > message/rfc822 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|incomplete: attachment 1 > message/rfc822 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|incomplete: attachment 1 > message/rfc822 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|incomplete: attachment 1 > message/rfc822 > text/plain cannot be decoded: it holds a NUL character, as UTF-16 and UTF-32 text do
#|found in attachment 1 > message/rfc822 > application/octet-stream
#|found in attachment 1 > message/rfc822 > message/global > text/plain
#|found in the header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|incomplete: an encoded word in the header of attachment 1 > message/rfc822 cannot be decoded
#|incomplete: an encoded word in the header of attachment 1 > message/rfc822 cannot be decoded
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|found in the decoded header of attachment 1 > message/rfc822
#|clean
#|found in the header of attachment 1 > message/rfc822
#|found in attachment 1 > message/rfc822 > text/plain
#|incomplete: attachment 1 > message/rfc822 nests its parts more than 8 levels deep
#|found in attachment 1 > text/plain
#|incomplete: it holds more than 1 MB of text
#|found in attachment 1 > application/octet-stream
#|found in attachment 1 > application/octet-stream
#|found in attachment 1 > application/octet-stream
#|found in attachment 1 > application/octet-stream
#|clean
#|found in attachment 2 > application/octet-stream
#|clean
#|clean
#|found in attachment 2 > application/octet-stream
#|sensitive: Your Apple Account Code is: [redacted].
#|sensitive: Use this Google verification code: [redacted]
#|sensitive: [redacted] is your GitHub authentication code.
#|sensitive: Your bank sign-in code is [redacted]. Repeat: A[redacted]. Order number: 607142.
#|sensitive: Use code [redacted] to reset your password.
#|ordinary: Booking confirmation code: 482603. Door security code: 482603.
#|ordinary: Password reset requested for your account.
#|ordinary: Use this magic link to sign in.
#|ordinary: Booking 482603 confirmed. Forgot your password? Reset your password at example.com
#|sensitive: Reset your password: [redacted].
#|sensitive: [redacted] is valid for 10 minutes.
#|ordinary: An order number: 607142.
#|found in the body
#|found in the body
#|found in the body
