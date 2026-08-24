## Browser-side RTS prototype for precompiled GIS tiles.
##
## The first format is deliberately JSON for inspectability. The world compiler
## emits tile-local coordinates in [0, 1000], so the browser never handles GIS
## projections. The rendering path uses SVG through CPS Web UI's typed VDOM;
## this can later be replaced by a WebGPU host bridge without changing tile IO.

import std/[json, strutils, math]
import cps/ui

type
  Point = object
    x, y: float
  Polyline = seq[Point]
  Building = object
    id: string
    footprint: Polyline
    height: float
  Road = object
    kind: string
    points: Polyline
  Area = object
    kind: string
    points: Polyline
  RtsTile = object
    name: string
    buildings: seq[Building]
    roads: seq[Road]
    water: seq[Area]
    landuse: seq[Area]

proc parsePoints(n: JsonNode): Polyline =
  for p in n:
    if p.kind == JArray and p.len >= 2:
      result.add Point(x: p[0].getFloat, y: p[1].getFloat)

proc parseTile(body: string): RtsTile =
  let root = parseJson(body)
  result.name = root{"name"}.getStr("unknown")
  for n in root{"buildings"}:
    result.buildings.add Building(
      id: n{"id"}.getStr(""),
      footprint: parsePoints(n{"footprint"}),
      height: n{"height"}.getFloat(8.0)
    )
  for n in root{"roads"}:
    result.roads.add Road(kind: n{"kind"}.getStr("road"), points: parsePoints(n{"points"}))
  for n in root{"water"}:
    result.water.add Area(kind: n{"kind"}.getStr("water"), points: parsePoints(n{"points"}))
  for n in root{"landuse"}:
    result.landuse.add Area(kind: n{"kind"}.getStr("landuse"), points: parsePoints(n{"points"}))

proc svgPoints(points: Polyline): string =
  for i, p in points:
    if i > 0: result.add " "
    result.add $p.x & "," & $p.y

proc polygonNode(points: Polyline, className: string, key = ""): VNode =
  element("polygon", attrs = [attr("points", svgPoints(points)), attr("class", className)], key = key)

proc roadNode(road: Road, i: int): VNode =
  element("polyline", attrs = [
    attr("points", svgPoints(road.points)),
    attr("class", "road road-" & road.kind),
    attr("fill", "none")
  ], key = "r" & $i)

proc buildingNode(b: Building, i: int): VNode =
  ## Cheap pseudo-3D extrusion. At RTS zoom the height cue matters more than
  ## physically exact wall geometry, and this stays entirely in the VDOM/SVG path.
  let lift = min(18.0, max(2.0, b.height * 0.35))
  var roof = b.footprint
  for p in roof.mitems:
    p.x -= lift * 0.55
    p.y -= lift
  element("g", attrs = [attr("class", "building")], children = [
    polygonNode(b.footprint, "building-base", "bb" & $i),
    polygonNode(roof, "building-roof", "br" & $i)
  ], key = "b" & $i)

proc mapSvg(tile: RtsTile, zoom: float, panX, panY: float): VNode =
  var children: seq[VNode] = @[]
  children.add element("rect", attrs = [attr("x", "0"), attr("y", "0"), attr("width", "1000"), attr("height", "1000"), attr("class", "ground")])
  for i, a in tile.landuse: children.add polygonNode(a.points, "landuse landuse-" & a.kind, "l" & $i)
  for i, a in tile.water: children.add polygonNode(a.points, "water", "w" & $i)
  for i, r in tile.roads: children.add roadNode(r, i)
  for i, b in tile.buildings: children.add buildingNode(b, i)

  let span = 1000.0 / zoom
  let x = max(0.0, min(1000.0 - span, panX))
  let y = max(0.0, min(1000.0 - span, panY))
  element("svg", attrs = [
    attr("class", "world"),
    attr("viewBox", $x & " " & $y & " " & $span & " " & $span),
    attr("preserveAspectRatio", "xMidYMid slice")
  ], children = children)

proc app(): VNode =
  let (status, setStatus) = useState("loading tile")
  let (tileJson, setTileJson) = useState("")
  let (zoom, setZoom) = useState(1.0)
  let (panX, setPanX) = useState(0.0)
  let (panY, setPanY) = useState(0.0)

  useEffect(proc(): EffectCleanup =
    let request = fetch(
      "/tiles/demo.json",
      onSuccess = proc(resp: FetchResponse) =
        if resp.ok:
          setTileJson(resp.body)
          setStatus("ready")
        else:
          setStatus("tile HTTP " & $resp.status),
      onError = proc(message: string) = setStatus("tile error: " & message)
    )
    proc() = discard abortFetch(request)
  , deps(1))

  var tile = RtsTile(name: "loading")
  if tileJson.len > 0:
    try: tile = parseTile(tileJson)
    except CatchableError: discard

  ui:
    `div`(className = "rts-shell"):
      `div`(className = "topbar"):
        strong: text("GEO COMMAND")
        span(className = "status"): text(status & " · " & tile.name)
        button(onClick = proc(ev: UiEvent) = setZoom(min(8.0, zoom * 1.5))): text("+")
        button(onClick = proc(ev: UiEvent) = setZoom(max(1.0, zoom / 1.5))): text("−")
      `div`(className = "main"):
        `div`(className = "map-wrap"):
          mapSvg(tile, zoom, panX, panY)
          `div`(className = "panpad"):
            button(onClick = proc(ev: UiEvent) = setPanY(max(0.0, panY - 80.0 / zoom))): text("↑")
            button(onClick = proc(ev: UiEvent) = setPanX(max(0.0, panX - 80.0 / zoom))): text("←")
            button(onClick = proc(ev: UiEvent) = setPanX(panX + 80.0 / zoom)): text("→")
            button(onClick = proc(ev: UiEvent) = setPanY(panY + 80.0 / zoom)): text("↓")
        aside(className = "hud"):
          h2: text("Sector")
          p: text("Buildings: " & $tile.buildings.len)
          p: text("Roads: " & $tile.roads.len)
          p: text("Water: " & $tile.water.len)
          p: text("Land use: " & $tile.landuse.len)
          hr:
          p(className = "hint"): text("V1 renders real GIS-derived geometry as lightweight SVG. The tile contract is renderer-independent, so WebGPU can replace SVG for the production renderer.")

setRootComponent(app)
