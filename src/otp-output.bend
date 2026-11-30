import Base
import ./json.bend as J
import ./otp.bend as Otp
import ./otp-read.bend as Read
import ./policy.bend as Policy

def finish(o: Policy.Out, mask: Bool, known: Read.Matches) -> Policy.Out:
  match o mask:
    case Policy.Ok{j} True{}:
      Policy.Ok{Read.finish_json(j, "", known)}
    case Policy.Partial{j} True{}:
      Policy.Partial{Read.finish_json(j, "", known)}
    case Policy.Err{+why} True{}:
      Policy.Err{Otp.redact_known(why, Otp.mail_codes(Otp.scan(why, False{}, True{}), "", Read.codes(known)))}
    case _ _:
      o

def read(o: Policy.Out, parent: String, +mask: Bool, +known: Read.Matches) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{fields}}:
      Policy.Ok{Read.read(fields, parent, mask, known)}
    case _:
      finish(o, mask, known)
