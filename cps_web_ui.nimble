version = "1.0.1"
author = "Gabriel Arrouye"
description = "React-like Nim frontend framework targeting standalone WebAssembly."
license = "MIT"
srcDir = "src"
skipDirs = @["tests", "examples", "benchmarks", ".github", "scripts"]

requires "nim >= 2.0.0"


task test, "Run the project test suite":
  exec "nim c -r tests/ui/test_dsl_macro.nim"
  exec "nim c -r tests/ui/test_hooks_state.nim"
  exec "nim c -r tests/ui/test_reconciler_keyed.nim"
  exec "nim c -r tests/ui/test_router_match_precedence.nim"

task testMms, "Run web UI host tests under ARC, ORC, and AtomicARC":
  for mm in ["arc", "orc", "atomicArc"]:
    exec "nim c -r --threads:on --mm:" & mm & " tests/ui/test_dsl_macro.nim"
    exec "nim c -r --threads:on --mm:" & mm & " tests/ui/test_hooks_state.nim"
    exec "nim c -r --threads:on --mm:" & mm & " tests/ui/test_reconciler_keyed.nim"
    exec "nim c -r --threads:on --mm:" & mm & " tests/ui/test_router_match_precedence.nim"
