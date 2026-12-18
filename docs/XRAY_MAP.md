# X-ray 2D map

The X-ray app's **Map** mode shows RubyOS's own files, modules and classes as a
small deterministic 2D graph. It is a starter map: nodes can be selected and
inspected, and pressing `Enter` on a node whose label matches an X-ray class
switches back to the list with that class selected. There is no editing, 3D or
layout editing.

## Building the graph artifact

The canonical input is `graphify-out/graph.bin`, produced by the pinned
`ldlt-gfy` index image:

```sh
mkdir -p graphify-out
docker run --rm --network none \
  -v "$GITHUB_WORKSPACE:/work" \
  ghcr.io/jpeckenpaugh/gfy-index@sha256:d44374237ca4d77feb97846d0287f63fe67c12ffe985431a64447a80ba0a0335 \
  build /work --out /work/graphify-out
```

CI does this in the `build` job of `.github/workflows/pages.yml` and uploads
`graphify-out/graph.bin`, `graph.json` and `GRAPH_REPORT.md` as the
`rubyos-graph-index` workflow artifact. A separate release/manual workflow,
`.github/workflows/graph-index.yml`, calls the reusable
`jpeckenpaugh/ldlt-gfy/.github/workflows/graph-index.yml@main` with the same
digest and uploads release assets only for releases.

The host converter is:

```sh
ruby tools/graph_map.rb GRAPH_BIN OUT_C
```

`build.sh` and `wasm/build.sh` run it with `GRAPH_BIN` if set, otherwise with
`graphify-out/graph.bin` relative to the repository root, then compile the
resulting `build/graph_map.c` (or `build-wasm/graph_map.c` for wasm) to
`graph_map.o` and link it into the kernel image. A missing input is not an
error for local builds: the converter warns and writes a valid empty map, so
X-ray degrades to its unavailable state. An input that exists but is malformed
fails the build with a clear `FormatError`.

## Projection and layout

The converter reads the `GPHYBIN1` format (44-byte little-endian header, string
table, community labels, 4-byte padding, 36-byte node records, 16-byte edge
records):

- **Map nodes** are the original `file`, `module` and `class` nodes only.
- **Owners**: a non-map node maps to its nearest map-node ancestor through
  `defines` edges (up to 8 hops); if unresolved it maps by matching its source
  file to a map file node; otherwise edges through it are dropped. Map nodes
  map to themselves.
- **Map edges** collapse every original edge through the owner mapping, drop
  self-edges, and aggregate by `(src, dst)`. The displayed relation uses the
  priority `inherits > imports > references > calls > defines` (`implements`
  maps to `inherits`; `documents` maps to `references`). Provenance keeps the
  strongest present value (`EXTRACTED > INFERRED > AMBIGUOUS`). Weight is the
  number of underlying edges, capped at 999. Edges are sorted by `(src, dst)`.
- **Node order** is deterministic: `[label, file, kind, original id]`.
  Node `degree` is its incident collapsed-edge count, at least 1. `line` is 0
  for file nodes and `line_start` otherwise. `community_count` is the number of
  distinct communities represented by map nodes.
- **Layout** is deterministic and uses no random state: communities are
  shelf-packed into cells sorted by size, nodes spiral inward-out from each
  cell center with hubs nearest the center, and the whole map is centered and
  uniformly scaled into the bounded integer world `-980..980`. Coordinates are
  integers. Labels and file paths are scrubbed to valid UTF-8 and tabs/newlines
  become spaces.
- On the real RubyOS sample artifact this yields 373 nodes, 1755 edges,
  38 communities and about 21.7 KB of packed map bytes.

## Embedded map data

`tools/graph_map.rb` packs the body with `XrayPack` (the packing side in
`tools/xray_packer.rb`, unpacking in `lib/xray_pack.rb`) and writes a C array:

```c
static const unsigned char rubyos_graph_map[] = { ... };
long hw_graph_map(void) { return (long)rubyos_graph_map; }
```

The container is 12 bytes little-endian:

| Offset | |
|--------|-|
| 0 | `XMAP` |
| 4 | offset of the packed text body (12) |
| 8 | packed body length |

The unpacked body is tab-separated rows with `\n` between them:

- Header: `XMAP\t<node_count>\t<edge_count>\t<community_count>`
- Node: `N\t<id>\t<label>\t<kind>\t<community>\t<degree>\t<file>\t<line>\t<x>\t<y>`
- Edge: `E\t<src>\t<dst>\t<relation>\t<provenance>\t<weight>`

Field meanings:

- Node `id`: dense local id `0..node_count-1`.
- Node `kind`: `class`, `module` or `file`.
- Node `community`: integer community id from the graph index.
- Node `file`, `line`: repo-relative path and source line (0 for file nodes).
- Node `x`, `y`: deterministic integer layout coordinates.
- Edge `src`, `dst`: local node ids.
- Edge `relation`: `inherits`, `imports`, `references`, `calls` or `defines`.
- Edge `provenance`: `EXTRACTED`, `INFERRED` or `AMBIGUOUS`.
- Edge `weight`: underlying edge count, `1..999`.

## Kernel reader

`lib/graph_map_data.rb` (required from `os.rb`) provides:

- `GraphMapNode#id, #label, #kind, #community, #degree, #file, #line, #x, #y`
- `GraphMapEdge#src, #dst, #relation, #provenance, #weight`
- `GraphMapData.present?`, `.nodes`, `.edges`, `.node_count`, `.edge_count`,
  `.community_count`, and `ffi_func :hw_graph_map, [], :long`

Loading is lazy and idempotent. It reads the embedded bytes through
`HW.hw_peek8`, validates the `XMAP` header and row counts, and returns empty
arrays with `present? == false` for absent, empty or malformed/truncated data.
It never raises on bad data. The reader uses only integer arithmetic and the
Spinel-safe Ruby subset.

## Keys and limits

In map mode (when `GraphMapData.present?`): `M` toggles list/map, arrows or
`WASD` pan, `+`/`-` or the wheel zoom, `F` centers and zooms in on the selected
node's community, `Home` resets the fit, click selects the nearest node, drag
pans, and `Enter` opens a selected class/module in the X-ray list when its
label matches. Existing list-mode keys are unchanged.

Limits: starter 2D view only; no editing or 3D; unsupported graph relations
are folded into the displayed five as described above; labels are not drawn
for every node to avoid clutter; map data lives in the kernel image and is
regenerated by the build rather than read from disk at runtime.
