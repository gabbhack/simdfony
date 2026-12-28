## ELF body-count client 1 (§7.6, §11.5): import filter without calling any op -> 0 hardware bodies.
import std/[assertions, syncio]
import simdfony/bytes

if not isAscii("a", 0):
  failedAssertImpl("expected ASCII")
echo "import_only ok"
