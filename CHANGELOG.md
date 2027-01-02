# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- The new Spectral features work in controllers and in the OpenAPI spec: `spectral(discriminator: ...)`, `spectral(component_name: ...)` and recursive types. With `config :spectra, :unknown_fields, :reject`, an unknown field in a JSON request body gives a 400 detail with `"type": "unknown_field"`, and the schema has `"additionalProperties": false`. Unknown query params and headers are still ignored.
- `spectral(field_case: :camel)` on a type gives camelCase names in requests, responses and the OpenAPI spec. `config :spectra, :field_case, :camel` does so for request and response bodies, but path args, query params and headers keep their names.

### Changed
- Requires the next versions of spectral and spectra. See their changelogs for all changes. These affect requests, responses and the generated spec:
  - **Breaking**: `generate_openapi/2,3` raises `ArgumentError` when two different types get the same component name. Before, one of them was dropped. Set `spectral(component_name: "...")` on one of the types.
  - **Breaking**: `generate_openapi/2,3` raises `ArgumentError` when two operations have the same method and path, for example routes in scopes with different `host:`. Before, only the first one was in the spec. Use `:include_tags` or `:exclude_tags` to make one document for each.
  - **Breaking**: The literal types `true` and `false` are sent as JSON booleans in a response, not as strings. A JSON body with `"true"` or `"false"` for such a type gives 400.
  - The schema of a struct or a map with fixed keys has no `"additionalProperties": false` by default.
  - A whole number such as `1` is accepted for `float()` and becomes `1.0`, in JSON bodies, path args, query params and headers. For `float() | integer()`, `1` now becomes `1.0`, so put `integer()` first.
  - `min_length`, `max_length` and `pattern` in `type_parameters` on a `binary()` type are now checked for path args, query params and headers. Before, only those on `String.t()` were.
  - **Breaking**: `min_length` and `max_length` count Unicode code points. Before, they counted visible characters, so an emoji or an accented letter of several code points counted as one.
  - The parameters in the spec are in the reverse order of before. A request body whose type refers to another type can gain that type's `description`.

## [0.11.0] - 2026-12-07

### Added
- `:include_tags` and `:exclude_tags` on `PhoenixSpectral.generate_openapi/3` and on `use PhoenixSpectral.OpenAPIController`, for several documents from one router. An operation is kept if it has at least one tag in `:include_tags` (when given) and no tag in `:exclude_tags`. The tags are the `tags` of the operation's doc, which an action sets with `spectral(summary: "...", tags: ["partner"])` before its `@spec`. Without either option the output is unchanged. A value that is not a list of strings raises.
- `:endpoints` on the same two places: endpoints built with `Spectral.OpenAPI.endpoint/2,3` that are not routes in the router, for example endpoints a third party hosts. They are added to `paths` after the router's routes and go through the tag filter. A path that a route in the document also uses raises `ArgumentError`.

### Changed
- Requires spectral 0.17.1 and spectra 0.17.2. `spectral(tags: [...])` before an action needs them: older versions raise `{:invalid_spectra_field, :tags, ...}`.

## [0.10.0] - 2026-10-31

### Added
- A webhook entry accepts `nil_fields: :null`, for a payload that your code encodes with `nil_fields: :null`. Its payload schema lists every field that allows `nil` in `required` and allows `null`. If the same type is also used without the option, the webhook gets a second schema with `Nullable` added to its name.

### Changed
- Requires spectral 0.17 and spectra 0.17. Visible effects: the schema of a field that can be `nil` now also allows `null` (e.g. `["string", "null"]`) while staying optional; a header or parameter `description` is no longer repeated inside its `schema`; and JSON responses follow the global `nil_fields` setting, so with `config :spectra, :nil_fields, :null` a `nil` field is sent as JSON `null` instead of the string `"null"`.

### Fixed
- Path args, query params, request and response headers, and webhook `:headers` typed as an alias to a map type in another module no longer fail with `{:type_not_found, ...}` when that map's fields use types local to the other module. Both OpenAPI generation and request decoding now resolve those fields in the module that defines the map.

## [0.9.0] - 2026-10-31

### Added
- Webhook header parameters. A webhook entry accepts an optional `:headers` key, a reference to a map type in the entry's `:module` (e.g. `{:type, :webhook_headers, 0}`). Each map field becomes a header parameter on the webhook operation, required when its key is required — for a signature or event-id header your API sends with each webhook. A `:headers` type that is not a map type raises.

### Changed
- Upgraded spectral and spectra dependencies to `~> 0.16.0`. A webhook response can use a status code range from `"1XX"` to `"5XX"`. A request value that matches none of an enum's values now gives a 400 detail with `"type": "type_mismatch"` instead of `"no_match"`. See the spectral and spectra changelogs for the other changes, such as the NaiveDateTime and Time codecs and the `nil_fields` setting.

## [0.8.0] - 2026-10-30

### Added
- Per-webhook OpenAPI `security`. A webhook entry's `:doc` map now accepts a `:security` key, emitted on that webhook's operation alone and overriding the global `:security` requirement; `[]` opts it out entirely. This is what lets an API authenticate inbound calls one way and sign its outgoing webhooks another. Route-based endpoints still use the global requirement — their operation docs come from the controller's `spectral` annotation, which does not carry security.
- OpenAPI 3.1 webhooks. `PhoenixSpectral.generate_openapi/3` accepts a `:webhooks` option, as does `PhoenixSpectral.OpenAPIController`. They are emitted under the spec's top-level [`webhooks`](https://spec.openapis.org/oas/v3.1.0#oasWebhooks) key, keyed by event name, and their payload types share `components/schemas` with the routes. Webhooks describe requests your API sends out, so they have no route in the router and are declared explicitly: each entry is a map of `:name`, `:method`, `:module` and `:payload`, plus optional `:responses` and `:doc`. A malformed entry raises rather than producing a broken spec, as does an unrecognized option — Spectra ignores option keys it does not know, so a typo would otherwise drop every webhook silently. A spec generated without the option is unchanged and emits no `webhooks` key. The author has not reviewed the webhook support yet.

### Changed
- Upgraded spectral and spectra dependencies to `~> 0.15.0`, which add the webhook support.

## [0.7.0] - 2026-09-14

### Added

- Non-JSON response content types. A `content-type` entry in a response headers map, with the media type as a literal atom (e.g. `{200, %{"content-type": :"application/pdf"}, binary()}`), is now the declaration of that response's media type: the OpenAPI spec emits the body under it instead of `application/json` rather than listing it in the response's `headers` object, the response's `content-type` is set from it, and at runtime a non-JSON body is sent verbatim rather than JSON-encoded (it must be a `binary()`). The entry is validated like the response headers around it — a `required` declaration the action omits raises, as does a returned value that does not match the declared media type — while `optional(:"content-type")` lets the action leave it out and take the media type from the typespec alone. The declaration applies per response, so other statuses in the same union stay JSON, and it also documents actions that return `conn` directly for streaming or file sends.

### Fixed

- A response whose declared body type is `nil` now raises when the action returns a body anyway, instead of sending those bytes under a spec that documents no content for the response. The JSON path already rejected the mismatch; the raw path did not.
- A type alias that resolves to `nil` (`@type empty :: nil`) is now treated as a `nil` body type wherever a bare `nil` already was: the OpenAPI response carries no `content` instead of a `"null"` enum, and the runtime sends an empty body instead of encoding `"null"` or — under a declared non-JSON media type — raising for a body that is not a binary.
- A parameterized type alias (`@type tagged(t) :: %{...}`) used as a response headers map or a response body now resolves. Both resolution sites looked the alias up at arity 0 and crashed with a `MatchError`; type references are now resolved in one place, at the arity the reference carries, with the reference's arguments substituted for the alias's variables.

### Changed

- Depends on `spectral ~> 0.14.0` and `spectra ~> 0.14.0`, up from the 0.13 line, and accepts every later 0.14.x release of both.
- **Breaking:** a `content-type` entry in a response headers map is now a media type declaration, not a header. Declaring one whose value is not a literal atom media type — e.g. `%{"content-type": String.t()}`, which 0.6.x documented as a response header and then overwrote with `application/json` at runtime — now raises, in the generator and on dispatch. Drop the entry, or make it a literal atom (`%{"content-type": :"application/pdf"}`). Header names are matched case-insensitively, so `Content-Type` is affected too.

## [0.6.1] - 2026-06-17

### Changed

- Documentation now surfaces Spectral's type features directly: a "Going further with Spectral" reference table in the README (string/length/pattern constraints, field aliases, `only`, struct defaults, enums, built-in and custom codecs), hexdocs links throughout, and "powered by Spectral" pointers in the module docs. The example app gained a `type_parameters` string-constraint demonstration with a test.

## [0.6.0] - 2026-06-14

### Added

- `:on_invalid_request` option on `use PhoenixSpectral.Controller` — a 2-arity function or `{module, function}` tuple, called with `(conn, [%Spectral.Error{}])` when request validation fails, returning a `Plug.Conn`. Lets applications render validation failures into their own error envelope and status code instead of the built-in `400`.

### Changed

- The default `400 Bad Request` body now enriches each `details` entry with a human-readable `message` (e.g. `"no_match at currency"`) and `got` (the offending request value, when available), alongside the existing `type` and `location`.

## [0.5.2] - 2026-06-12

### Added

- OpenAPI security schemes via two new `PhoenixSpectral.OpenAPIController` options: `:security_schemes` (a map of named Security Scheme Objects, emitted under `components.securitySchemes`) and `:security` (a list of Security Requirement Objects applied as the global default to every operation). Declaring `:security_schemes` is what makes Swagger UI render the **Authorize** button.

## [0.5.1] - 2026-06-09

### Added

- Support for Elixir 1.20.

## [0.5.0] - 2026-05-03

### Added

- Built-in codecs (`Spectral.Codec.Date`, `Spectral.Codec.DateTime`, `Spectral.Codec.MapSet`, `Spectral.Codec.String`) are now automatically registered at application startup. Explicit `config :spectra, :codecs, ...` configuration is no longer required for these codecs — though explicit config still takes precedence if present.

### Changed

- Bumped `spectral` requirement to `~> 0.12.0`. **Users with custom `Spectral.Codec` implementations must update their callbacks** to the new 6-argument signatures: the separate `params` argument has been removed — use `:spectra_type.parameters(target_type)` in your callback to read `type_parameters` instead. The `module` argument is renamed `caller_type_info` and `sp_type` is renamed `target_type`. See the [spectral 0.12.0 changelog](https://github.com/andreashasse/spectral) for details.

## [0.4.0] - 2026-04-18

### Added

- Documented and demonstrated support for struct defaults: JSON fields absent from a request body are filled from the struct's `defstruct` defaults. Fields whose default is `nil` are required on input only when their type does not allow `nil`.
- Documented and demonstrated field filtering via Spectral's `only:` option: fields outside the list are dropped on encode and filled from defaults on decode, making it straightforward to hide sensitive fields (e.g. `password_hash`) from responses.
- Example app tests migrated to Elixir `Phoenix.ConnTest` so the full request/response flow is exercised by `mix test` instead of external `curl` scripts.

### Changed

- Bumped `spectral` requirement to `~> 0.11.0`. **Users with custom `Spectral.Codec` implementations must update their callbacks** to the new arities (`encode/7`, `decode/7`, `schema/6` with the new `_config` parameter); see the updated example codec in `example/lib/example/types.ex`.

### Fixed

- Module docstrings now correctly state that PhoenixSpectral emits OpenAPI 3.1 (previously said 3.0).

## [0.3.3] - 2026-04-02

### Changed

- Bumped `spectral` requirement to `~> 0.9.2`, picking up spectra 0.9.3 which fixes codec `type_parameters` handling for string types.

### Fixed

- README `update` action example corrected to use the right argument names.

## [0.3.2] - 2026-04-01

### Added

- `OpenAPIController` now auto-detects the OpenAPI spec URL from the router, so `:openapi_url` no longer needs to be set explicitly in the common case. Set it explicitly only when serving the spec at a non-standard path.

### Changed

- Type info and action types are now resolved once per request dispatch instead of once per decode step, reducing redundant BEAM metadata lookups.

### Fixed

- Format check in CI pinned to Elixir 1.19 to avoid spurious failures from formatter behaviour differences between 1.18 and 1.19.

## [0.3.1] - 2026-03-25

### Changed

- Upgraded `spectral` dependency to `~> 0.9.0` (and `spectra` transitively). No API changes required in PhoenixSpectral itself.
- Example app `UserId` codec updated to the 6-argument `Spectral.Codec` callbacks introduced in spectral 0.9.0 (`_sp_type` inserted before `params` in `encode/6`, `decode/6`, and `schema/5`).

### Fixed

- Corrected stale `/4` arity references in controller error messages to `/5` (the correct arity since the `conn` argument was added in 0.3.0).

## [0.3.0] - 2026-03-23

### Added

- `conn` is now passed as the first argument to every controller action, giving direct access to `conn.assigns` (auth context from upstream plugs), `conn.remote_ip`, `conn.host`, `conn.method`, and other connection data.
- Actions may return a `Plug.Conn` directly instead of `{status, headers, body}`, enabling `send_file/3`, `send_chunked/2`, and other raw response mechanisms. Schema validation is intentionally bypassed in that case.

### Fixed

- Requests without a body (e.g. GET) no longer return 400 when the endpoint is configured with `Plug.Parsers` `pass: ["*/*"]`, which sets `body_params` to `%{}` rather than leaving it unfetched.

### Changed

- **Breaking:** Controller action signature changed from `(path_args, query_params, headers, body)` to `(conn, path_args, query_params, headers, body)`. All existing actions must add `conn` (or `_conn`) as the first argument and include `Plug.Conn.t()` in their `@spec`.

## [0.2.0] - 2026-03-22

### Added

- Query parameters are now passed as the second argument to controller actions. Declare them in the typespec as a map and they are extracted from `conn.query_params`, validated against the typespec, and decoded accordingly.
- OpenAPI spec generation emits query parameter fields as `in: query` parameters with correct required/optional annotations.

### Changed

- **Breaking:** Controller action arity changed from 3-arity `(path_args, headers, body)` to 4-arity `(path_args, query_params, headers, body)`. Existing actions must add a `query_params` argument and update their typespecs accordingly.

## [0.1.1] - 2026-03-22

### Changed

- README and CHANGELOG are now published to hexdocs.pm

## [0.1.0] - 2026-03-21

### Added

- OpenAPI 3.1 spec generation from Phoenix router and typed controllers
- Request decoding and validation via Spectral — invalid requests return `400` with structured error details
- Response encoding via Spectral — encoding failures return `500` and are logged
- Union return types (e.g. `{200, %{}, User.t()} | {404, %{}, Error.t()}`) produce multiple OpenAPI response entries
- Typed request and response headers: declare and validate headers in action typespecs
- Path parameter decoding from binary strings to typed values
- Parameter descriptions via named type aliases annotated with `spectral`
- `PhoenixSpectral.OpenAPIController` for serving the OpenAPI JSON spec and a Swagger UI page
- Optional caching of the generated spec via `:persistent_term`
- Support for remote types in OpenAPI schema generation
