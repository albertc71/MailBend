# Sender evidence from the outer header block only.

import Base
import ../../src/codec.bend as C
import ../../src/json.bend as J
import ../../src/sender-auth.bend as Sender

def render(config: String, raw: String) -> String:
  J.show(Sender.json(Sender.from_message(raw), config, None{}))

def auth(config: String, raw: String) -> String:
  evidence = Sender.json(Sender.from_message(raw), config, None{})
  J.show(Maybe.default(&2, J.Json, J.get(evidence, "auth"), J.JNull{}))

def field(raw: String, name: String) -> String:
  evidence = Sender.json(Sender.from_message(C.utf8_encode(raw)), "", None{})
  J.show(Maybe.default(&2, J.Json, J.get(evidence, name), J.JNull{}))

def main() -> IO(Unit):
  do IO<Unit>:
    +trusted : String = "auth.example.test"
    +from : String = "From: \"staff@example.test\" <updates@xn--example.test>\r\n"
    +received : String = "Received: by mx.example.test\r\n"
    +result : String = "Authentication-Results: auth.example.test; " ++
      "spf=pass smtp.mailfrom=bounce@xn--example.test; (check)\r\n" ++
      " dkim=fail; dmarc=pass header.from=xn--example.test; arc=none\r\n"
    +mx : String = "Reply-To: staff@example.test\r\n"
    +outer : String = from ++ mx ++ "\r\n"
    IO.print(render(trusted, result ++ received ++ outer))
    IO.print(render("", result ++ received ++ outer))
    IO.print(render("other.example.test", result ++ received ++ outer))
    IO.print(render(trusted, received ++ result ++ outer))
    IO.print(render(trusted, received ++ outer ++ result ++ received ++ outer))
    IO.print(render(trusted, result ++ outer))
    IO.print(render(trusted, "Authentication-Results: auth.example.test; spf=fail " ++
      "reason=\"; dkim=pass\"\r\n" ++ received ++ outer))
    IO.print(render(trusted, result ++ received ++ from))
    IO.print(render(trusted, result ++ received ++ C.utf8_encode(
      "From: Sender <a@exаmple.test>\r\n\r\n")))
    IO.print(auth(trusted, result ++
      "Authentication-Results: auth.example.test; spf=fail; dkim=fail\r\n" ++ received ++ outer))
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

#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"pass","dkim":"fail","dmarc":"pass","arc":"none","from_aligned":true},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":"staff@example.test","address":"updates@xn--example.test","domain":"xn--example.test","auth":{"spf":"fail","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":true,"display_name_address_differs":true,"punycode_domain":true,"mixed_script_domain":false,"first_contact":null}
#|{"display_name":null,"address":null,"domain":null,"auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified","arc":"unverified","from_aligned":null},"reply_to_differs":null,"display_name_address_differs":null,"punycode_domain":null,"mixed_script_domain":null,"first_contact":null}
#|{"display_name":"Sender","address":"a@exаmple.test","domain":"exаmple.test","auth":{"spf":"unverified","dkim":"fail","dmarc":"unverified","arc":"none","from_aligned":null},"reply_to_differs":false,"display_name_address_differs":false,"punycode_domain":false,"mixed_script_domain":true,"first_contact":null}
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
