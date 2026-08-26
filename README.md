# CPS Web UI

A React-like frontend framework written in Nim and compiled to standalone
WebAssembly. It provides a typed virtual DOM, hooks, keyed reconciliation,
routing, server-side rendering, and a macro DSL for HTML/SVG/MathML.

The browser runtime does not depend on Emscripten. The intended toolchain is
Nim's C backend plus clang and wasm-ld, with a small DOM bridge between the
generated WebAssembly module and JavaScript.

## Features

- Function components and declarative `ui:` syntax
- Keyed and unkeyed VDOM reconciliation
- State, effect, memo, callback, reducer, context, ref, and transition hooks
- Event delegation and controlled form inputs
- Error boundaries, suspense, fragments, and portals
- Client-side router with parameters, loaders, actions, redirects, and history
- Server-side rendering and hydration metadata
- Generated HTML, SVG, MathML, attribute, and event schema
- Fail-soft browser boundary for uncaught Nim exceptions

## Requirements

- Nim 2.0 or newer
- clang and wasm-ld for standalone WebAssembly builds
- A WASI libc sysroot when the selected Nim toolchain requires one

## Install

```sh
nimble install https://github.com/gabearro/cps-web-ui@#v1.0.1
```

## Counter component

```nim
import cps/ui

proc app(): VNode =
  let (count, setCount) = useState(0)

  ui:
    `div`(className = "counter"):
      h1:
        text("Count: " & $count)
      button(onClick = proc(event: UiEvent) = setCount(count + 1)):
        text("Increment")

setRootComponent(app)
```

## Router

```nim
import cps/ui

proc app(): VNode =
  ui:
    Router:
      Route(path = "/"):
        text("Home")
      Route(path = "/about"):
        text("About")
      Route(path = "/users/{id}"):
        text("User " & useParams()["id"])
```

The router handles precedence, optional and wildcard segments, query strings,
browser history, loaders, actions, redirects, and popstate navigation.

## Hooks

| Hook | Use |
| --- | --- |
| `useState` | Local component state |
| `useEffect` | Side effect with cleanup |
| `useMemo` | Memoized value |
| `useCallback` | Stable callback |
| `useReducer` | Reducer-managed state |
| `useContext` | Context value |
| `useRef` | Persistent mutable reference |
| `useTransition` | Non-urgent state update |
| `useDeferredValue` | Deferred rendering |
| `useId` | Stable unique ID |

## Server-side rendering

```nim
import cps/ui

let html = renderToString(app)
echo html
```

The same component tree is used for browser rendering and HTML generation,
which keeps route and component behavior in one place.

## Build model

A standalone build needs to:

1. Compile the Nim application for `wasm32`.
2. Link the generated objects with clang/wasm-ld.
3. Load the module alongside the DOM bridge in the browser.
4. Call the exported initialization entry point.

The original build and browser-integration scripts remain available on the
`monorepo-archive` branch of
[cps-runtime](https://github.com/gabearro/cps-runtime/tree/monorepo-archive).
This repository contains the framework itself and its schema/runtime tests.

## Module map

| Module | Responsibility |
| --- | --- |
| `vdom` / `types` | VDOM nodes, properties, events |
| `dsl` | Compile-time UI syntax |
| `reconciler` | DOM diff and keyed identity |
| `hooks` | Component state and lifecycle |
| `router` | Client-side routing |
| `scheduler` | Render scheduling |
| `dombridge` | Browser host calls |
| `ssr` | HTML rendering |
| `errors` | Error boundary and fail-soft behavior |

## Development

```sh
nimble install -d -y
nimble test
nimble testMms
```

The library supports ARC, ORC, and AtomicARC. `nimble testMms` runs the
same supported surface under all three memory managers.

The default suite covers the DSL, state hooks, keyed reconciliation, and route
precedence. The source tree also retains the broader browser and WASM fixtures
used for integration work.

## License

MIT
