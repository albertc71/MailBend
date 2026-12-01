import Base
import ../src/json.bend as J
import ../src/otp-output.bend as Out
import ../src/otp-read.bend as Read
import ../src/policy.bend as P

def message(text: String) -> J.Json:
  J.obj([J.kv("text", J.str(text))])

def matches(out: P.Out, expected: J.Json) -> Bool:
  match out:
    case P.Ok{actual}:
      String.eq(J.show(actual), J.show(expected))
    case _:
      False{}

def main() -> IO(Unit):
  # The 32-byte suffix and repetitions fill the default 262,144-byte read.
  +prefix = String.repeat("we expect weather updates today.", 8191n)
  original = message(prefix ++ "verification code: 482603.      ")
  expected = J.obj([J.kv("text", J.str(prefix ++ "verification code: [redacted].      ")),
    J.kv("sensitive", J.str("otp"))])
  ok = matches(Out.read(P.Ok{original}, "", True{}, Read.empty()), expected)
  IO.print(Bool.pick(String, ok, "masked default-size response", "unexpected response"))
