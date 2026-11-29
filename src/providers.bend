# Reviewed, print-only iCloud configuration. No environment or IO access.

import Base
import ./json.bend as J
import ./mime.bend as M

def name() -> String:
  "icloud"

# Setup prints this date in the iCloud Reviewed field.
def reviewed_on() -> String:
  "2026-10-31"

def password_path() -> String:
  "/absolute/path/to/mailbend-password"

def env_fields(email: String) -> List<&2, J.Json>:
  [J.kv("MAILBEND_EMAIL", J.str(email)), J.kv("MAILBEND_LOGIN", J.str("")),
    J.kv("MAILBEND_PASSWORD_FILE", J.str(password_path())),
    J.kv("MAILBEND_IMAP_HOST", J.str("imap.mail.me.com")), J.kv("MAILBEND_IMAP_PORT", J.str("993")),
    J.kv("MAILBEND_SMTP_HOST", J.str("smtp.mail.me.com")), J.kv("MAILBEND_SMTP_PORT", J.str("587")),
    J.kv("MAILBEND_SMTP_TLS_MODE", J.str("starttls")),
    J.kv("MAILBEND_READ_ONLY", J.str("1")), J.kv("MAILBEND_SAVE_SENT", J.str("1"))]

def shell_quote.body(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'\'', t}:
      "'\"'\"'" ++ shell_quote.body(t)
    case SCon{c, t}:
      SCon{c, shell_quote.body(t)}

def shell_quote(s: String) -> String:
  "'" ++ shell_quote.body(s) ++ "'"

def shell_fields(xs: List<&2, J.Json>) -> String:
  match xs:
    case Nil{}:
      ""
    case J.JKv{name, J.JStr{value}} <> t:
      "export " ++ name ++ "=" ++ shell_quote(value) ++ "\n" ++ shell_fields(t)
    case _ <> t:
      shell_fields(t)

def password_instructions() -> String:
  "Choose a new absolute file path outside attachment directories. " ++
  "Its parent directories must already exist and must not be symlinks. " ++
  "Replace the placeholder in both configuration blocks and in the Bash commands below. " ++
  "Use a file you own with mode 600. Unset any other password source.\n" ++
  "These are instructions for you, not commands that setup runs. " ++
  "Do not paste a password into chat, command arguments, or configuration JSON.\n\n" ++
  "```bash\n(\n  set +x\n  umask 077\n  set -o noclobber\n" ++
  "  IFS= read -rs -p 'App password: ' mailbend_password </dev/tty &&\n" ++
  "    printf '\\n' >/dev/tty &&\n" ++
  "    printf '%s' \"$mailbend_password\" > " ++ shell_quote(password_path()) ++ "\n" ++
  "  mailbend_status=$?\n  unset mailbend_password\n  exit \"$mailbend_status\"\n)\n```\n"

def metadata() -> String:
  "Provider: " ++ name() ++ "\nTier: documented; existing default profile, not newly live-tested" ++
    "\nReviewed: " ++ reviewed_on() ++
    "\nUsername: Full primary iCloud Mail address for both protocols." ++
    "\nPrerequisites: Create an Apple app-specific password with " ++
    "two-factor authentication enabled. " ++
    "Apple permits the full address for IMAP and requires it for SMTP. " ++
    "The existing iCloud profile recommends saving a Sent copy." ++
    "\nSources:\nhttps://support.apple.com/102525\nhttps://support.apple.com/102654\n"

def render.icloud(email: String) -> String:
  +fields = env_fields(email)
  metadata() ++ "\nNothing was applied or checked. " ++
    "Read-only is on; enabling writes is a separate decision. " ++
    "Sent-copy is off unless the profile explicitly recommends it.\n\n" ++
    "Environment block:\n```sh\n" ++ shell_fields(fields) ++ "```\n\n" ++
    "MCP env block:\n```json\n" ++ J.show(J.obj([J.kv("env", J.obj(fields))])) ++
    "\n```\n\n" ++ password_instructions() ++
    "\nAfter applying settings yourself, run mailbend setup --check. " ++
    "That command connects to the configured servers and reports local folder names. " ++
    "For shareable output use mailbend diagnose --imap --smtp instead.\n"

def render(+provider: String, +email: String) -> Result<&2, &2, String, String>:
  do Result<&2, &2, String, String>:
    bounded : Unit <- Bool.pick(Result<&2, &2, String, Unit>,
      Nat.is_le(String.length(email), 254n), Done{Unit{}},
      Fail{"--email must be at most 254 ASCII characters"})
    valid : Unit <- Bool.pick(Result<&2, &2, String, Unit>,
      M.addr_ok(email) && String.eq(email, M.addr_spec(email)), Done{Unit{}},
      Fail{"--email must be a bare printable ASCII email address, without spaces or controls"})
    password_only : Unit <- Bool.pick(Result<&2, &2, String, Unit>,
      List.contains(~String, ~String.eq,
        ["outlook", "outlook.com", "hotmail", "hotmail.com", "office365", "microsoft365"],
        String.to_lower(provider)),
      Fail{"This provider requires OAuth, which MailBend does not support. " ++
        "No configuration was generated. See https://github.com/albertc71/MailBend/issues/28"},
      Done{Unit{}})
    supported : Unit <- Bool.pick(Result<&2, &2, String, Unit>,
      String.eq(String.to_lower(provider), name()), Done{Unit{}},
      Fail{"Unknown provider; no configuration was guessed. Supported names: " ++
        name() ++ ". OAuth is unsupported; see https://github.com/albertc71/MailBend/issues/28"})
    Done{render.icloud(email)}
