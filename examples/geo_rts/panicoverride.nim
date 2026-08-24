## Standalone WASM panic override. Mirrors the CPS Web UI example convention.

when defined(wasm):
  proc uiWasmPanic(message: cstring, len: int32) {.importc: "ui_wasm_panic", nodecl.}
  proc rawoutput(s: string) = discard
  proc panic(msg: string) {.noreturn.} =
    if msg.len > 0:
      uiWasmPanic(msg.cstring, msg.len.int32)
    else:
      uiWasmPanic("panic".cstring, 5)
    while true: discard
