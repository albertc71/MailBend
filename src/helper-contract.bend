# Versioned launches of the native helpers that the core calls.

import Base
import ./helper-contract-version.bend as Contract
import ./policy.bend as Policy

def result.usage(usage: Bool, err: String) -> Policy.Proc:
  match usage:
    case True{}:
      Policy.ProcContractRefused{"configuration error: helper did not accept core contract " ++
        Contract.version() ++ "; reinstall MailBend with scripts/install.sh or rebuild " ++
        "the core and helpers together"}
    case False{}:
      Policy.ProcOk{2, "", err}

def result.refusal(mismatch: Bool, prefix: String, +err: String) -> Policy.Proc:
  match mismatch:
    case True{}:
      Policy.ProcContractRefused{"configuration error: " ++ Policy.stderr_msg(err, prefix)}
    case False{}:
      result.usage(String.starts_with(err, prefix ++ "usage: "), err)

def result(+prefix: String, p: Policy.Proc) -> Policy.Proc:
  match p:
    case Policy.ProcOk{2, SNil{}, +err}:
      result.refusal(String.starts_with(err, prefix ++ "helper contract mismatch: "), prefix, err)
    case _:
      p

def run(path: String, program: String, args: List<&1, String>, input: String,
  max_output: U32, timeout: U32) -> IO(Policy.Proc):
  do IO<Policy.Proc>:
    r : Result<&1, &1, U32 & String, U32 & (String & String)> <-
      Process.run(path, ("--contract=" ++ Contract.version()) <> args, input, max_output, timeout)
    return result(program ++ ": ", Policy.proc_of(r))
