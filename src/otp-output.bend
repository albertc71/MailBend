import Base
import ./json.bend as J
import ./otp-read.bend as Read
import ./policy.bend as Policy

def finish_with(o: Policy.Out, mask: Bool, known: Read.Matches,
  by_uid: Map<&2, Map<&2, Bool>>) -> Policy.Out:
  match o mask:
    case Policy.Ok{j} True{}:
      Policy.Ok{Read.finish_json_with(j, "", known, by_uid)}
    case Policy.Partial{j} True{}:
      Policy.Partial{Read.finish_json_with(j, "", known, by_uid)}
    case _ _:
      o

def finish(o: Policy.Out, mask: Bool, known: Read.Matches) -> Policy.Out:
  finish_with(o, mask, known, Read.no_codes_by_uid())

def brief_keys(o: Policy.Out, mask: Bool) -> Policy.Out:
  match o mask:
    case Policy.Ok{j} True{}:
      Policy.Ok{Read.brief_rekey(j)}
    case Policy.Partial{j} True{}:
      Policy.Partial{Read.brief_rekey(j)}
    case _ _:
      o

def read(o: Policy.Out, parent: String, +mask: Bool, +known: Read.Matches) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{fields}}:
      Policy.Ok{Read.read(fields, parent, mask, known)}
    case _:
      finish(o, mask, known)
