# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

PhoenixSpectral integrates Spectral (Elixir type-driven validation/OpenAPI generation) with Phoenix. Controller typespecs become the single source of truth for OpenAPI docs and request/response validation. Analogous to how `elli_openapi` integrates `spectra` with Elli.

## Commands

Tasks live in `mise.toml`; `mise tasks` lists them. Run `mise run ci` before every commit and when done with a task.

## Architecture

### `PhoenixSpectral` (lib/phoenix_spectral.ex) — OpenAPI generation
`generate_openapi/2,3` takes a Phoenix router + metadata (+ options) and returns an OpenAPI spec. Pipeline:
1. `Phoenix.Router.routes(router)`, keeping only routes whose controller exports `__spectra_type_info__/0` (i.e., uses Spectral)
2. `route_endpoint/1` builds a bare `Spectral.OpenAPI.endpoint/5` per route. It carries the operation doc (incl. `tags`) but no types yet, so the tag filter can run cheaply
3. `:include_tags` / `:exclude_tags` filter those endpoints, and also the user-supplied `:endpoints`
4. `check_path_collisions!/2` raises if an extra endpoint's path (with `{...}` normalised) matches a route's
5. `complete_endpoint/2` reads the handler's function spec from the controller's type info, then adds request body, header/query/path parameters and responses (a union return type gives one response per member)
6. `:spectra_openapi.to_openapi/4` combines endpoints (routes ++ extras), `:webhooks` and encode options into the final spec

Options are split in `split_options/1`; `:webhooks`, `:endpoints`, `:include_tags` and `:exclude_tags` may be repeated and are concatenated.

### `PhoenixSpectral.OpenAPIController` (lib/phoenix_spectral/openapi_controller.ex)
`use PhoenixSpectral.OpenAPIController, router: ..., title: ..., version: ...` defines `show` (the spec as JSON) and `swagger`. It forwards `:webhooks`, `:include_tags`, `:exclude_tags` and `:endpoints` to `generate_openapi/3`, so one router can serve several documents (e.g. a public one with `exclude_tags: ["partner"]`). `cache: true` memoises the generated JSON.

### `PhoenixSpectral.Controller` (lib/phoenix_spectral/controller.ex) — Runtime plug
`use PhoenixSpectral.Controller` implies `use Phoenix.Controller` + `use Spectral`. Overrides `action/2` to:
- Call handlers as `action(conn, path_args, query_params, headers, body)` instead of Phoenix's `action(conn, params)`
- Encode struct response bodies via `Spectral.encode`
- Return 400 on validation failure, raise on non-struct response bodies

### `PhoenixSpectral.Internal` (lib/phoenix_spectral/internal.ex)
`Record.defrecordp` definitions for spectra's `sp_*` types, extracted from `spectra_internal.hrl`.

## Key Conventions

- **Crash on bad code, error on bad user input.** Never silently swallow unexpected inputs with defensive catch-all clauses that return defaults or empty results. If a controller has a malformed typespec, let it crash with a clear match error rather than generating a broken spec. Only return `{:error, ...}` tuples for expected failures from user input.
- Controller actions use `(conn, path_args, query_params, headers, body)` and return `{status_code, headers, body}`
- Use `conn` only for out-of-band context (`conn.assigns`, `conn.remote_ip`, etc.). Do not read `conn.path_params`, `conn.query_params`, `conn.req_headers`, or `conn.body_params` — use the decoded and validated arguments instead.
- Union return types (e.g., `{200, map(), User.t()} | {404, map(), Error.t()}`) produce multiple OpenAPI response entries
- Response bodies must be Spectral-typed structs (not plain maps)
- `Code.ensure_loaded/1` must be called before `function_exported?/3` checks on controller modules

## Working with Spectra Types

Use `Spectral.TypeInfo` to access type info — never destructure the `type_info` record tuple directly:
```elixir
type_info = controller.__spectra_type_info__()
{:ok, func_specs} = Spectral.TypeInfo.find_function(type_info, :action_name, 5)
```

Individual sp_type records are defined via `Record.defrecordp` in `PhoenixSpectral` (sourced from `deps/spectra/include/spectra_internal.hrl`). Use record syntax for pattern matching:
```elixir
sp_union(types: types)                          # not {:sp_union, types, _meta}
sp_tuple(fields: [status, headers, body])       # not {:sp_tuple, [...], _meta}
sp_literal(value: 200)                          # not {:sp_literal, 200, _, _}
sp_user_type_ref(type_name: name)               # not {:sp_user_type_ref, name, _, _}
sp_simple_type(type: :binary)                   # construction and matching
```

All records use `Record.extract` from the `.hrl` file directly.

## Example App

A self-contained Phoenix app in `example/` (a users API with OpenAPI generation, codecs, a `text/vcard` endpoint). Its `mix.exs` uses `{:phoenix_spectral, path: ".."}`. Run `mise run integration-test` when changing anything that touches the Controller or OpenAPI generation: it covers live HTTP round-trips the unit tests don't.

## Test Support

Test support modules live in `test/support/` and are compiled via `elixirc_paths(:test)` in mix.exs. They must be separate files (not inline in test files) because `__spectra_type_info__/0` requires beam files on disk.
