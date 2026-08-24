## Offline GIS -> RTS tile compiler.
##
## Usage:
##   nim c -r examples/geo_rts/world_compiler.nim -- \
##     --bbox=-0.145,51.500,-0.105,51.525 --name=central-london \
##     --out=examples/geo_rts/public/tiles/demo.json
##
## Requires DuckDB on PATH. DuckDB does the GeoParquet scan/geometry decoding;
## CPS Runtime owns asynchronous process execution and runs layer extraction
## concurrently. Nothing here is required by the live game server.

import std/[os, strutils, parseopt, json, math]
import cps
import cps/io/process

type
  BBox = object
    west, south, east, north: float
  Config = object
    bbox: BBox
    name, outPath, release: string

proc usage() =
  echo "world_compiler --bbox=west,south,east,north [--name=sector] [--out=tile.json] [--release=2026-08-19.0]"

proc parseBBox(s: string): BBox =
  let p = s.split(',')
  if p.len != 4: raise newException(ValueError, "bbox requires west,south,east,north")
  BBox(west: parseFloat(p[0]), south: parseFloat(p[1]), east: parseFloat(p[2]), north: parseFloat(p[3]))

proc parseConfig(): Config =
  result = Config(
    bbox: BBox(west: -0.145, south: 51.500, east: -0.105, north: 51.525),
    name: "central-london",
    outPath: "examples/geo_rts/public/tiles/demo.json",
    release: "2026-08-19.0"
  )
  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      case p.key
      of "bbox": result.bbox = parseBBox(p.val)
      of "name": result.name = p.val
      of "out": result.outPath = p.val
      of "release": result.release = p.val
      of "help", "h": usage(); quit(0)
      else: discard
    else: discard

proc q(s: string): string = "'" & s.replace("'", "''") & "'"

proc source(release, theme, typ: string): string =
  "s3://overturemaps-us-west-2/release/" & release & "/theme=" & theme & "/type=" & typ & "/*"

proc bboxWhere(b: BBox): string =
  ## Overture exposes a bbox struct, allowing Parquet predicate pushdown before
  ## geometry decoding. This is essential for keeping compilation cheap.
  "bbox.xmin <= " & $b.east & " AND bbox.xmax >= " & $b.west &
  " AND bbox.ymin <= " & $b.north & " AND bbox.ymax >= " & $b.south

proc duck(sql: string): CpsFuture[string] {.cps.} =
  let r = await exec("duckdb", @["-json", "-c", "INSTALL spatial; LOAD spatial; INSTALL httpfs; LOAD httpfs; " & sql])
  if r.exitCode != 0:
    raise newException(IOError, "duckdb failed: " & r.stderr)
  return r.stdout

proc fetchBuildings(c: Config): CpsFuture[string] {.cps.} =
  let sql = "SELECT id, coalesce(height, greatest(3.0, coalesce(num_floors, 2) * 3.0)) AS height, ST_AsGeoJSON(geometry) AS geometry FROM read_parquet(" & q(source(c.release, "buildings", "building")) & ", hive_partitioning=1) WHERE " & bboxWhere(c.bbox) & " LIMIT 25000;"
  return await duck(sql)

proc fetchRoads(c: Config): CpsFuture[string] {.cps.} =
  let sql = "SELECT id, ST_AsGeoJSON(geometry) AS geometry FROM read_parquet(" & q(source(c.release, "transportation", "segment")) & ", hive_partitioning=1) WHERE " & bboxWhere(c.bbox) & " LIMIT 25000;"
  return await duck(sql)

proc fetchBase(c: Config, typ: string): CpsFuture[string] {.cps.} =
  let sql = "SELECT id, ST_AsGeoJSON(geometry) AS geometry FROM read_parquet(" & q(source(c.release, "base", typ)) & ", hive_partitioning=1) WHERE " & bboxWhere(c.bbox) & " LIMIT 25000;"
  return await duck(sql)

proc project(lon, lat: float, b: BBox): JsonNode =
  ## Equirectangular is sufficient inside a small compilation bbox. We discard
  ## geographic coordinates after quantizing into a 1000x1000 game tile.
  let x = ((lon - b.west) / (b.east - b.west) * 1000.0).clamp(0.0, 1000.0)
  let y = ((b.north - lat) / (b.north - b.south) * 1000.0).clamp(0.0, 1000.0)
  %*[round(x, 2), round(y, 2)]

proc firstLineOrRing(g: JsonNode): JsonNode =
  let kind = g{"type"}.getStr
  let c = g{"coordinates"}
  case kind
  of "LineString": c
  of "MultiLineString": if c.len > 0: c[0] else: newJArray()
  of "Polygon": if c.len > 0: c[0] else: newJArray()
  of "MultiPolygon": if c.len > 0 and c[0].len > 0: c[0][0] else: newJArray()
  else: newJArray()

proc gamePoints(geometryText: string, b: BBox): JsonNode =
  result = newJArray()
  let g = parseJson(geometryText)
  for p in firstLineOrRing(g):
    if p.len >= 2: result.add project(p[0].getFloat, p[1].getFloat, b)

proc rows(s: string): JsonNode =
  if s.strip.len == 0: newJArray() else: parseJson(s)

proc compileTile(c: Config, buildingsText, roadsText, waterText, landText: string): JsonNode =
  result = %*{"version": 1, "name": c.name, "buildings": [], "roads": [], "water": [], "landuse": []}
  for r in rows(buildingsText):
    let pts = gamePoints(r{"geometry"}.getStr, c.bbox)
    if pts.len >= 3:
      result["buildings"].add %*{"id": r{"id"}.getStr, "height": r{"height"}.getFloat(8.0), "footprint": pts}
  for r in rows(roadsText):
    let pts = gamePoints(r{"geometry"}.getStr, c.bbox)
    if pts.len >= 2:
      result["roads"].add %*{"id": r{"id"}.getStr, "kind": "road", "points": pts}
  for r in rows(waterText):
    let pts = gamePoints(r{"geometry"}.getStr, c.bbox)
    if pts.len >= 3:
      result["water"].add %*{"id": r{"id"}.getStr, "kind": "water", "points": pts}
  for r in rows(landText):
    let pts = gamePoints(r{"geometry"}.getStr, c.bbox)
    if pts.len >= 3:
      result["landuse"].add %*{"id": r{"id"}.getStr, "kind": "generic", "points": pts}

proc main(): CpsVoidFuture {.cps.} =
  let c = parseConfig()
  let buildings = fetchBuildings(c)
  let roads = fetchRoads(c)
  let water = fetchBase(c, "water")
  let landuse = fetchBase(c, "land_use")
  await waitAll(buildings, roads, water, landuse)
  let tile = compileTile(c, buildings.read(), roads.read(), water.read(), landuse.read())
  createDir(parentDir(c.outPath))
  writeFile(c.outPath, pretty(tile))
  echo "wrote ", c.outPath, " (", tile["buildings"].len, " buildings, ", tile["roads"].len, " roads)"

runCps(main())
