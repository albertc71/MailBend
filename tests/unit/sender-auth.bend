# Sender evidence from the outer header block only.

import Base
import ../../src/codec.bend as C
import ../../src/json.bend as J
import ../../src/mime.bend as M
import ../../src/sender-auth.bend as Sender

def render(config: String, raw: String) -> String:
  J.show(Sender.json(Sender.from_message(raw), config, None{}))

def auth(config: String, raw: String) -> String:
  evidence = Sender.json(Sender.from_message(raw), config, None{})
  J.show(Maybe.default(&2, J.Json, J.get(evidence, "auth"), J.JNull{}))

def field(raw: String, name: String) -> String:
  evidence = Sender.json(Sender.from_message(C.utf8_encode(raw)), "", None{})
  J.show(Maybe.default(&2, J.Json, J.get(evidence, name), J.JNull{}))

def domain_verdicts(+result: String, +domain: String) -> String:
  auth("auth.example.test", "Authentication-Results: auth.example.test; " ++
    "spf=" ++ result ++ " smtp.mailfrom=bounce@" ++ domain ++ "; " ++
    "dkim=" ++ result ++ " header.d=" ++ domain ++ "; " ++
    "dmarc=" ++ result ++ " header.from=" ++ domain ++ "\r\n" ++
    "Received: by mx.example.test\r\nFrom: bob@example.test\r\n\r\n")

def domain_table(results: List<&2, String>) -> IO(Unit):
  match results:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case +result <> rest:
      do IO<Unit>:
        IO.print(domain_verdicts(result, "example.test"))
        IO.print(domain_verdicts(result, "other.test"))
        domain_table(rest)

def display_case(phrase: String, mailbox: String) -> String:
  field("From: \"" ++ phrase ++ "\" <" ++ mailbox ++ ">\r\n\r\n", "display_name_address_differs")

type Wrapper is Data:
  Wrapper{before: String, after: String}

def display_table(wrappers: List<&2, Wrapper>) -> IO(Unit):
  match wrappers:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Wrapper{+before, +after} <> rest:
      do IO<Unit>:
        +phrase : String = before ++ "bob@example.test" ++ after
        IO.print(display_case(phrase, "bob@example.test") ++ " " ++
          display_case(phrase, "ann@example.test"))
        display_table(rest)

def main() -> IO(Unit):
  do IO<Unit>:
    +trusted : String = "auth.example.test"
    +from : String = "From: \"staff@example.test\" <updates@xn--example.test>\r\n"
    +received : String = "Received: by mx.example.test\r\n"
    +result : String = "Authentication-Results: auth.example.test; " ++
      "spf=pass smtp.mailfrom=bounce@xn--example.test; (check)\r\n" ++
      " dkim=fail header.d=xn--example.test; dmarc=pass header.from=xn--example.test; arc=none\r\n"
    +mx : String = "Reply-To: staff@example.test\r\n"
    +outer : String = from ++ mx ++ "\r\n"
    IO.print(render(trusted, result ++ received ++ outer))
    IO.print(render("", result ++ received ++ outer))
    IO.print(render("other.example.test", result ++ received ++ outer))
    IO.print(render(trusted, received ++ result ++ outer))
    IO.print(render(trusted, received ++ outer ++ result ++ received ++ outer))
    IO.print(render(trusted, result ++ outer))
    IO.print(render(trusted, "Authentication-Results: auth.example.test; spf=fail " ++
      "smtp.mailfrom=xn--example.test reason=\"; dkim=pass\"\r\n" ++ received ++ outer))
    IO.print(render(trusted, result ++ received ++ from))
    IO.print(render(trusted, result ++ received ++ C.utf8_encode(
      "From: Sender <a@exаmple.test>\r\n\r\n")))
    IO.print(auth(trusted, result ++
      "Authentication-Results: auth.example.test; spf=fail; dkim=fail header.d=xn--example.test\r\n" ++
      received ++ outer))
    IO.print(auth(trusted, "Authentication-Results: auth.example.test 2; spf=pass\r\n" ++
      received ++ outer))
    IO.print(render(trusted, "Authentication-Results: auth.example.test; spf=pass " ++
      "smtp.mailfrom=elsewhere.test; dkim=pass header.d=example.test\r\n" ++ received ++
      "From: \"Support: Europe\" <support@example.test> (Ops: <other@elsewhere.test>)\r\n\r\n"))
    IO.print(auth(trusted, "Authentication-Results: auth.example.test; spf=pass " ++
      "smtp.helo=example.test; dkim=pass header.i=@example.test\r\n" ++ received ++
      "From: support@example.test\r\n\r\n"))
    IO.print(render(trusted, "From: a@ex" ++ SCon{'\u{00d0}', "mple.test\r\n\r\n"}))
    +padded : String = "From: \"" ++ String.repeat("A", 256n) ++
      " ann@example.test\" <bob@example.test>\r\n\r\n"
    IO.print(field(padded, "display_name_address_differs"))
    shown : J.Json = Sender.json(Sender.from_message(padded), "", None{})
    name : String = Maybe.default(&2, String, J.as_str(J.get(shown, "display_name")), "")
    IO.print(Nat.show(String.length(name)))
    IO.print(field("From: ann@\u{2c65}\u{0430}.test\r\n\r\n", "mixed_script_domain"))
    IO.print(field("From: x@\u{0251}\u{0440}\u{0440}.example\r\n\r\n", "mixed_script_domain"))
    IO.print(field("From: x@\u{0251}pp.example\r\n\r\n", "mixed_script_domain"))
    IO.print(render("", "From: \"Sales Team\"@example.test\r\n\r\n"))
    IO.print(field("From: Sales <\"a\\\"@b\"@example.test>\r\n\r\n", "address"))
    IO.print(field("From: \"a\"b@example.test\r\n\r\n", "address"))
    IO.print(auth(trusted, "Authentication-Results: auth.example.test; " ++
      "dmarc=pass header.from=evil.test\r\n" ++ received ++ "From: bob@example.test\r\n\r\n"))
    IO.print(field("From: Bob \"ann@example.test\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \"\\\"ann@example.test\\\"\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \"[bob@example.test] [ann@example.test]\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \"[bob@example.test][ann@example.test]\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(display_case("ann@example.test:bob@example.test", "bob@example.test"))
    IO.print(display_case("ann@example.test][bob@example.test", "bob@example.test"))
    IO.print(display_case("Contact:ann@example.test:x@y", "bob@example.test"))
    IO.print(display_case("(Contact)bob@example.test", "bob@example.test"))
    IO.print(display_case("!bob@example.test", "!bob@example.test"))
    IO.print(display_case("?bob@example.test", "?bob@example.test"))
    IO.print(display_case("+!bob@example.test?!", "!bob@example.test"))
    IO.print(display_case("x!ann@example.test", "bob@example.test"))
    IO.print(display_case("ann@example.test@x", "bob@example.test"))
    IO.print(display_case("bob@example.test@", "bob@example.test"))
    IO.print(display_case("=?UTF-8?Q?=7F!@!=7F?=", "bob@example.test"))
    IO.print(display_case("=?UTF-8?Q?a=7F!@b?=", "bob@example.test"))
    IO.print(field("From: \"\\\\ann@example.test\\\\\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \":bob@example.test:\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \"Contact ann@example.test.\" <bob@example.test>\r\n\r\n",
      "display_name_address_differs"))
    IO.print(field("From: \"Sales\r\n  Team\"@example.test\r\n\r\n", "address"))
    IO.print(field("From: \"Sales\r\n \tTeam\" <bob@example.test>\r\n\r\n", "display_name"))
    +comment : String = "From: bob@example.test (Sales\r\n  Team)\r\n\r\n"
    IO.print(M.header(Sender.from_message(comment), "from") ++
      " -> " ++ field(comment, "address"))
    domain_table(["pass", "fail", "softfail", "neutral", "none", "temperror", "permerror", "policy"])
    display_table([Wrapper{"Contact \\\"", "\\\""}, Wrapper{"'", "'"}, Wrapper{"{", "}"}, Wrapper{"[", "]"},
      Wrapper{"\u{00ab}", "\u{00bb}"}, Wrapper{"Contact\u{00a0}", "\u{00a0}Desk"}, Wrapper{"Contact\u{ff1a}", ""},
      Wrapper{"=?UTF-8?Q?Contact=C2=A0", "?="}, Wrapper{"Contact\u{200e}", "\u{200e}Desk"},
      Wrapper{"Contact ", "."}, Wrapper{"Contact ", "!"}, Wrapper{"(", ")"},
      Wrapper{"<", ">"}, Wrapper{"Contact:", ","}, Wrapper{"Contact;", ""},
      Wrapper{"\u{0060}", "\u{0060}"}, Wrapper{"!?", "+="}])
    IO.print(display_case("Contact bob@EXAMPLE.TEST!", "bob@example.test"))
    IO.print(display_case("=?UTF-8?Q?Contact=01ann@example.test?=", "bob@example.test"))
    IO.print(display_case("=?UTF-8?Q?Contact=7Fann@example.test?=", "bob@example.test"))
    IO.print(display_case("Contact\u{0001}ann@example.test", "bob@example.test"))
    IO.print(display_case("Contact\u{001f}ann@example.test", "bob@example.test"))
    IO.print(display_case("Bob@Example.test", "bob@example.test"))

#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"pass","dkim":"fail","dmarc":"pass","arc":"none","from_aligned":true},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"fail","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":null,"address":null,"domain":null,"auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":null,"display_name_address_differs":null,"punycode_domain":null,"mixed_script_domain":null,"first_contact":null}
#|{"display_name":"Sender","address":"a@exаmple.test","domain":"exаmple.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"none","from_aligned":null},"reply_to_differs":false,"display_name_address_differs":false,"punycode_domain":false,"mixed_script_domain":true,"first_contact":null}
#|{"spf":"unverified","dkim":"fail","dmarc":"pass","arc":"none","from_aligned":true}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"display_name":"Support: Europe","address":"support@example.test","domain":"example.test","auth":{"spf":"unverified","dkim":"pass","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":false,"display_name_address_differs":false,"punycode_domain":false,"mixed_script_domain":false,"first_contact":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"display_name":null,"address":null,"domain":null,"auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":null,"display_name_address_differs":null,"punycode_domain":null,"mixed_script_domain":null,"first_contact":null}
#|true
#|256
#|true
#|true
#|false
#|{"display_name":"","address":"\"Sales Team\"@example.test","domain":"example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":false,"display_name_address_differs":false,"punycode_domain":false,"mixed_script_domain":false,"first_contact":null}
#|"\"a\\\"@b\"@example.test"
#|null
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|true
#|true
#|true
#|true
#|true
#|true
#|true
#|false
#|false
#|false
#|false
#|true
#|true
#|false
#|true
#|true
#|true
#|false
#|true
#|"\"Sales  Team\"@example.test"
#|"Sales  Team"
#|bob@example.test (Sales  Team) -> "bob@example.test"
#|{"spf":"pass","dkim":"pass","dmarc":"pass","arc":"unverified","from_aligned":true}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"fail","dkim":"fail","dmarc":"fail","arc":"unverified","from_aligned":false}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"softfail","dkim":"softfail","dmarc":"softfail","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"neutral","dkim":"neutral","dmarc":"neutral","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"none","dkim":"none","dmarc":"none","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"temperror","dkim":"temperror","dmarc":"temperror","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"permerror","dkim":"permerror","dmarc":"permerror","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|{"spf":"policy","dkim":"policy","dmarc":"policy","arc":"unverified","from_aligned":null}
#|{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null}
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false true
#|false
#|true
#|true
#|true
#|true
#|false
