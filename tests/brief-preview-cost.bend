import Base
import ../src/brief.bend as B
import ../src/json.bend as J

def main() -> IO(Unit):
  # An unterminated comment after every apparent separator used to make
  # the parser scan each remaining suffix. This header is just over 200 KB.
  headers = "Content-Type: multipart/mixed; boundary=edge" ++
    String.repeat("; (", 66667n) ++ "\r\n\r\n"
  IO.print(J.show(J.obj(B.preview(Some{"--edge\r\n\r\nAttachment text\r\n--edge--\r\n"}, headers))))
