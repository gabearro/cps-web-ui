# Geo RTS prototype

An end-to-end prototype for compiling real-world GIS data into a browser RTS map using the CPS ecosystem.

## Architecture

- `world_compiler.nim` runs offline. It uses `cps-runtime` to concurrently execute spatial DuckDB scans against Overture GeoParquet and compiles geometry into tile-local coordinates.
- `geo_rts_app.nim` is the browser client built with `cps-web-ui`. It fetches immutable compiled tiles and renders them as a lightweight top-down pseudo-3D SVG scene.
- The live game backend is intentionally absent from the GIS path. Compiled `/tiles/*` objects should be placed behind a CDN/object store; a future simulation server only needs dynamic unit/ownership/combat state.

## Build browser client

From the `cps-web-ui` repository root:

```sh
scripts/build_ui_wasm.sh examples/geo_rts/geo_rts_app.nim examples/geo_rts/geo_rts_app.wasm
```

Serve the repository root with any static HTTP server and open `examples/geo_rts/index.html`. Copy or route `examples/geo_rts/public/tiles/` to `/tiles/` in the static server. A checked-in `demo.json` is provided so frontend work does not depend on downloading GIS data.

## Compile a real sector

Install DuckDB and the CPS runtime, then run:

```sh
nim c -r examples/geo_rts/world_compiler.nim -- \
  --bbox=-0.145,51.500,-0.105,51.525 \
  --name=central-london \
  --out=examples/geo_rts/public/tiles/demo.json
```

The Overture release is configurable with `--release`. The compiler defaults to `2026-08-19.0`; update it when moving to a newer release.

## Current tile contract

V1 is JSON on purpose so the pipeline is easy to inspect while geometry semantics stabilize:

- `buildings`: tile-local footprint + height
- `roads`: tile-local polyline
- `water`: tile-local polygon
- `landuse`: tile-local polygon

Coordinates are normalized into `[0,1000]²`; browser code never sees longitude/latitude or performs map projection.

## Next production steps

1. Replace JSON with a versioned binary format using quantized `uint16` coordinates and Brotli at the CDN.
2. Preserve Overture road classes and land-use subtypes instead of V1's generic labels.
3. Add Copernicus GLO-30 heightfield compilation as a separate raster layer.
4. Tile by a fixed global hierarchy rather than an arbitrary bounding box.
5. Replace SVG with a WebGPU renderer while keeping the same compiled tile contract.
6. Derive the RTS routing graph and movement-cost raster during the offline compile.
