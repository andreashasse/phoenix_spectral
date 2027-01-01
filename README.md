# PhoenixSpectral

PhoenixSpectral integrates [Spectral](https://hexdocs.pm/spectral) with Phoenix, making controller typespecs the single source of truth for OpenAPI 3.1 spec generation and request/response validation. Define your types once — PhoenixSpectral derives the API docs and enforces them at runtime.

> **Most of the power lives in Spectral.** PhoenixSpectral is a thin Phoenix adapter; the type system that shapes and validates your requests and responses is [Spectral](https://hexdocs.pm/spectral). Features like string/length/pattern constraints, camelCase field aliases, custom codecs, and the built-in date/time codecs are configured on your *types* via Spectral, not here. Read the [Spectral docs](https://hexdocs.pm/spectral) and the [Going further with Spectral](#going-further-with-spectral) section below before assuming a capability is missing.

## Installation

Add `phoenix_spectral` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:phoenix_spectral, "~> 0.11.0"}
  ]
end
```

## Usage

### Step 1: Define typed structs with Spectral

[Spectral](https://hexdocs.pm/spectral) is an Elixir library that validates, decodes, and encodes data according to your `@type` definitions. Add `use Spectral` to a module and your types become the schema — PhoenixSpectral reads them to validate requests, decode inputs, encode responses, and generate the OpenAPI spec.

```elixir
defmodule MyApp.User do
  use Spectral

  defstruct [:id, :name, :email]

  spectral(title: "User", description: "A user resource")
  @type t :: %__MODULE__{
    id: integer(),
    name: String.t(),
    email: String.t()
  }
end

defmodule MyApp.Error do
  use Spectral

  defstruct [:message]

  spectral(title: "Error")
  @type t :: %__MODULE__{message: String.t()}
end
```

### Step 2: Create a typed controller

`use PhoenixSpectral.Controller` replaces the standard Phoenix `action(conn, params)` convention with five typed arguments. The four request inputs are kept separate rather than merged into one `params` map: the body can be a typed struct, which cannot be merged into a flat map alongside path args and query params without losing its type, and the OpenAPI generator needs to know where each field comes from — path, query, header, or body — to produce a correct spec.

```elixir
@spec update(Plug.Conn.t(), %{id: integer()}, %{}, %{}, MyApp.User.t()) ::
        {200, %{}, MyApp.User.t()}
        | {404, %{}, MyApp.Error.t()}
def update(_conn, %{id: id}, _query_params, _headers, body), do: ...
```

- **`conn`** (`Plug.Conn.t()`) — the Plug connection, for out-of-band context (`conn.assigns`, `conn.remote_ip`, etc.)
- **`path_args`** (map, e.g. `%{id: integer()}`) — path parameters declared in the router, decoded from strings to the types declared in the spec
- **`query_params`** (map) — query string parameters, decoded to typed values; required keys use atom syntax (`key: type`), optional keys use arrow syntax (`optional(key) => type`)
- **`headers`** (map) — request headers, decoded from binary strings to typed values; required keys use atom syntax (`key: type`), optional keys use arrow syntax (`optional(key) => type`)
- **`body`** (any Elixir type (e.g., a struct), or `nil`) — decoded and validated request body, or `nil` for requests without a body

> **Note:** Use `conn` only for context that isn't already captured in the typed arguments — primarily `conn.assigns` (auth data from upstream plugs), `conn.remote_ip`, `conn.host`, or `conn.method`. Do not read `conn.path_params`, `conn.query_params`, `conn.req_headers`, or `conn.body_params` directly; use the decoded and validated arguments instead.

Actions return `{status_code, response_headers, response_body}`. Union return types produce multiple OpenAPI response entries.

Use the `spectral/1` macro to annotate actions with OpenAPI metadata such as `summary` and `description`:

```elixir
defmodule MyAppWeb.UserController do
  use PhoenixSpectral.Controller, formats: [:json]  # opts forwarded to use Phoenix.Controller

  spectral(summary: "Get user", description: "Returns a user by ID")
  @spec show(Plug.Conn.t(), %{id: integer()}, %{}, %{}, nil) ::
          {200, %{}, MyApp.User.t()}
          | {404, %{}, MyApp.Error.t()}
  def show(_conn, %{id: id}, _query, _headers, _body) do
    case MyApp.Users.get(id) do
      {:ok, user} -> {200, %{}, user}
      :not_found -> {404, %{}, %MyApp.Error{message: "User not found"}}
    end
  end

  spectral(summary: "Create user")
  @spec create(Plug.Conn.t(), %{}, %{}, %{}, MyApp.User.t()) :: {201, %{}, MyApp.User.t()}
  def create(_conn, _path_args, _query, _headers, body) do
    {201, %{}, MyApp.Users.insert!(body)}
  end
end
```

#### Parameter descriptions

To add a description to a path or header parameter in the OpenAPI output, define a named type alias and annotate it with `spectral`:

```elixir
spectral(description: "The user's unique identifier")
@type user_id :: integer()

@spec show(Plug.Conn.t(), %{id: user_id()}, %{}, %{}, nil) ::
        {200, %{}, MyApp.User.t()}
        | {404, %{}, MyApp.Error.t()}
def show(_conn, %{id: id}, _query, _headers, _body), do: ...
```

#### Typed response headers

Response headers are declared in the return type map:

```elixir
@spec show(Plug.Conn.t(), %{id: integer()}, %{}, %{}, nil) ::
        {200, %{"x-request-id": String.t()}, MyApp.User.t()}
def show(_conn, %{id: id}, _query, _headers, _body) do
  {200, %{"x-request-id": "abc123"}, MyApp.Users.get!(id)}
end
```

`content-type` is reserved in this map: it must be a literal atom, and it declares the response's media type (see [Non-JSON response bodies](#non-json-response-bodies)). The entry is validated like the headers around it, but it sets the media type instead of being emitted as a header of its own.

### Step 3: Serve the OpenAPI spec

```elixir
defmodule MyAppWeb.OpenAPIController do
  use PhoenixSpectral.OpenAPIController,
    router: MyAppWeb.Router,
    title: "My API",
    version: "1.0.0"
end
```

Add routes in your router:

```elixir
scope "/api" do
  get "/users/:id", MyAppWeb.UserController, :show
  post "/users", MyAppWeb.UserController, :create
  get "/openapi", MyAppWeb.OpenAPIController, :show
  get "/swagger", MyAppWeb.OpenAPIController, :swagger
end
```

`GET /openapi` returns the OpenAPI JSON spec. `GET /swagger` serves a Swagger UI page.

#### OpenAPIController options

| Option | Required | Description |
|--------|----------|-------------|
| `:router` | yes | Your Phoenix router module |
| `:title` | yes | API title |
| `:version` | yes | API version string |
| `:summary` | no | Short one-line summary |
| `:description` | no | Longer description |
| `:terms_of_service` | no | URL to terms of service |
| `:contact` | no | Map with `:name`, `:url`, `:email` |
| `:license` | no | Map with `:name` and optional `:url`, `:identifier` |
| `:servers` | no | List of maps with `:url` and optional `:description` |
| `:security_schemes` | no | Map of named [Security Scheme Objects](https://spec.openapis.org/oas/v3.1.0#security-scheme-object), emitted under `components.securitySchemes`. This is what makes Swagger UI render the **Authorize** button. E.g. `%{"api_key" => %{type: "apiKey", in: "header", name: "x-api-key"}}` |
| `:security` | no | List of [Security Requirement Objects](https://spec.openapis.org/oas/v3.1.0#security-requirement-object) applied as the global default to every operation, e.g. `[%{"api_key" => []}]`. Each key should name a scheme from `:security_schemes` (the list holds required scopes, empty for apiKey/http). Passed through to the spec as-is — not validated by PhoenixSpectral |
| `:openapi_url` | no | URL path for the JSON spec, used by Swagger UI. Defaults to the path of this controller's `:show` route as declared in the router (scope prefixes included). Set explicitly to use a different path. |
| `:cache` | no | Cache the generated JSON in `:persistent_term` (default: `false`) |
| `:webhooks` | no | List of webhook declarations, emitted under the spec's top-level `webhooks` key. See [Webhooks](#webhooks) below |
| `:include_tags` | no | List of strings. Keep only the operations that have at least one of these tags. See [Several documents from one router](#several-documents-from-one-router) |
| `:exclude_tags` | no | List of strings. Drop every operation that has one of these tags |
| `:endpoints` | no | List of endpoints built with `Spectral.OpenAPI.endpoint/2,3` that are not routes in the router, added to `paths` |

## Several documents from one router

One router and one set of Spectral types can produce several OpenAPI documents. Tag an action next to its summary, with `tags` in the `spectral` call before its `@spec`:

```elixir
defmodule MyAppWeb.Api.V1.PartnerHandoffController do
  use PhoenixSpectral.Controller, formats: [:json]

  spectral(summary: "Create a one-time login link", tags: ["partner"])

  @spec create(Plug.Conn.t(), %{}, %{}, %{}, HandoffRequest.t()) ::
          {201, %{}, HandoffResponse.t()} | {422, %{}, ApiError.t()}
  def create(conn, _path_args, _query_params, _headers, body), do: ...
end
```

The tags appear as `tags` on the operation in the document. Then filter with `:include_tags` and `:exclude_tags`, on `PhoenixSpectral.generate_openapi/3` or on `use PhoenixSpectral.OpenAPIController`. An operation is kept if it has at least one tag in `:include_tags` (when that option is given) and no tag in `:exclude_tags`. An operation without tags is dropped by `:include_tags` and kept by `:exclude_tags`. Without either option nothing changes. Schemas that only a dropped operation used are not emitted.

The public document leaves the partner routes out:

```elixir
use PhoenixSpectral.OpenAPIController,
  router: MyAppWeb.Router,
  title: "My API",
  version: "1.0.0",
  exclude_tags: ["partner"]
```

### Endpoints that are not in the router

`:endpoints` adds operations that your router does not serve, such as endpoints a partner hosts and your application calls. Build them with `Spectral.OpenAPI.endpoint/2,3` and the builder functions, from the same Spectral types your client code encodes and decodes, so the document cannot drift from the code. They go into `paths` after the router's routes and pass through the same tag filter, using the `tags` in their doc map. A script can write a document for the partner only:

```elixir
{:ok, json} =
  PhoenixSpectral.generate_openapi(
    MyAppWeb.Router,
    %{title: "Partner integration", version: "0.1.0"},
    include_tags: ["partner"],
    endpoints: [
      Spectral.OpenAPI.endpoint(:post, "/search", %{summary: "Search", tags: ["partner"]})
      |> Spectral.OpenAPI.with_request_body(Partner.Search, {:type, :request, 0})
      |> Spectral.OpenAPI.add_response(
        Spectral.OpenAPI.response(200, "OK")
        |> Spectral.OpenAPI.response_with_body(Partner.Search, {:type, :response, 0})
      )
    ]
  )

File.write!("partner.openapi.json", json)
```

A path that a route of the router in the document also uses raises `ArgumentError`. Paths are compared with parameter names ignored, so `/users/{id}` collides with `/users/:user_id`. A route that the tag filter drops is not in the document and does not collide.

## Webhooks

> **Note:** The author of this library has not reviewed the webhook support. Treat it as experimental.

OpenAPI 3.1 [webhooks](https://spec.openapis.org/oas/v3.1.0#oasWebhooks) describe requests your API *sends out*, rather than requests it receives. They have no route in the router, so they are declared explicitly — as the `:webhooks` option, either on `PhoenixSpectral.OpenAPIController` or on `PhoenixSpectral.generate_openapi/3`.

A webhook is keyed by an **event name** instead of a URL path, because the consumer owns the URL your API calls. The direction is inverted relative to a route: the payload is what your API *sends*, and the responses describe what the consumer is expected to *return*.

```elixir
defmodule MyAppWeb.OpenAPIController do
  use PhoenixSpectral.OpenAPIController,
    router: MyAppWeb.Router,
    title: "My API",
    version: "1.0.0",
    webhooks: [
      %{
        name: "userCreated",
        method: :post,
        module: MyApp.Events,
        payload: {:type, :user_created, 0},
        responses: [{200, "Acknowledged"}],
        doc: %{summary: "Sent when a user is created"}
      }
    ]
end
```

Each entry is a map:

| Key | Required | Description |
|-----|----------|-------------|
| `:name` | yes | Event name the webhook is keyed by, e.g. `"userCreated"` |
| `:method` | yes | HTTP method your API uses when calling the consumer, usually `:post` |
| `:module` | yes | Module owning the payload type |
| `:payload` | yes | Payload type reference, e.g. `{:type, :t, 0}` |
| `:headers` | no | Reference to a map type in `:module` listing the headers your API sends, e.g. `{:type, :webhook_headers, 0}`. Each field becomes a header parameter, required when its key is `required(...)`. A type that is not a map raises |
| `:responses` | no | List of `{status_code, description}` tuples. `status_code` is an integer or a range from `"1XX"` to `"5XX"`. Defaults to none — OpenAPI 3.1 does not require responses |
| `:nil_fields` | no | `:null` when your code encodes the payload with `nil_fields: :null`. The payload schema then lists every field that allows `nil` in `required` and allows `null`. Any other value raises |
| `:doc` | no | Operation documentation map: `:summary`, `:description`, `:operationId`, `:tags`, `:deprecated`, `:externalDocs`, `:security` |

Or directly:

```elixir
PhoenixSpectral.generate_openapi(MyAppWeb.Router, metadata, webhooks: webhooks)
```

A malformed entry raises rather than producing a broken spec, consistent with the crash-on-bad-code convention. So does an unrecognized option: Spectra ignores option keys it does not know, so a typo like `webhook:` would otherwise drop every webhook from the spec in silence.

Notes:

- Payload types share `components/schemas` with your routes, so a type used by both is emitted once.
- With `nil_fields: :null`, the payload type keeps its schema name. If your routes or another webhook also use that type without the option, this webhook gets a second schema with `Nullable` added to the name, such as `PaymentNullable`. Your app sends the webhook itself, so it must also pass the option when it encodes the payload: `Spectral.encode(payment, Payment, :t, :json, nil_fields: :null)`. PhoenixSpectral cannot check that the two match. With `config :spectra, :nil_fields, :null` the key changes nothing. Generation raises `ArgumentError` with `:omit`, and when another schema already has the `Nullable` name.
- One event name can carry several methods; a webhook value is a Path Item Object, exactly like a `paths` entry.
- Headers your API sends with each call, such as a signature and an event id, go in `:headers`:

  ```elixir
  # in MyApp.Events
  @type webhook_headers :: %{
          required(:"x-signature") => String.t(),
          optional(:"x-event-id") => String.t()
        }
  ```

  and `headers: {:type, :webhook_headers, 0}` in the entry.
- A global `:security` requirement is emitted at the top level and therefore applies to webhook operations too, per OpenAPI — even though its meaning is inverted there, since it would describe your API authenticating *to* the consumer. Give the webhook its own `:security` inside `:doc` to override that, or `[]` to opt out entirely. This is how an API authenticates inbound calls one way and signs its outgoing webhooks another:

```elixir
use PhoenixSpectral.OpenAPIController,
  router: MyAppWeb.Router,
  title: "My API",
  version: "1.0.0",
  security_schemes: %{
    "bearer_auth" => %{type: "http", scheme: "bearer"},
    "webhook_signature" => %{type: "apiKey", in: "header", name: "x-signature"}
  },
  security: [%{"bearer_auth" => []}],
  webhooks: [
    %{
      name: "userCreated",
      method: :post,
      module: MyApp.Events,
      payload: {:type, :user_created, 0},
      doc: %{security: [%{"webhook_signature" => []}]}
    }
  ]
```

Note that route-based endpoints cannot set their own `:security` this way — their operation docs come from the controller's `spectral` annotation, which only carries `summary`, `description` and `deprecated`. Endpoints therefore use the global requirement.

## Non-JSON response bodies

A response's media type is declared as a `content-type` entry in its response headers map, with the media type as a literal atom. PhoenixSpectral documents the body under that media type instead of `application/json`, and sends the bytes verbatim instead of JSON-encoding them:

```elixir
@spec mandate_pdf(Plug.Conn.t(), %{id: String.t()}, %{}, %{}, nil) ::
        {200, %{"content-type": :"application/pdf"}, binary()}
        | {404, %{}, MyApp.Error.t()}
def mandate_pdf(_conn, %{id: id}, _query, _headers, _body) do
  case MyApp.Documents.pdf(id) do
    {:ok, pdf} -> {200, %{"content-type": :"application/pdf"}, pdf}
    :not_found -> {404, %{}, %MyApp.Error{message: "Not found"}}
  end
end
```

The 200 above is documented as

```json
"200": { "description": "OK", "content": { "application/pdf": { "schema": { "type": "string" } } } }
```

while the 404 in the same union stays `application/json` — the declaration applies per response, not per endpoint.

- The media type must be a **literal atom**: it is read from the typespec, so it is available to the OpenAPI generator. Anything else in that position — a `String.t()`, an integer, a union of two media types — raises, as does a second `content-type` entry: one response carries one media type.
- The response carries the `content-type` header, set from the declared media type. The entry is validated like any other declared response header — a required declaration the action omits raises, and so does a returned value that does not match the declared media type — but its value is not what gets sent, and the OpenAPI response keys the body under the media type instead of listing it as a response header.
- Any other entry in the headers map keeps behaving as a [typed response header](#typed-response-headers).
- Under a non-JSON media type the body is sent as-is, so it must be typed `binary()`; declaring anything else raises when the spec is generated, and returning a non-binary raises on the request. A `nil` body type is the exception: it declares no body at all, so the response is empty and the spec carries no `content` — an alias that resolves to `nil` counts as one, and returning a body under it raises. `application/json` and `*+json` bodies are still encoded by Spectral, whatever the media type's casing.
- Only JSON responses get `; charset=utf-8` appended. Bake a charset into the atom when a text format needs one: `:"text/csv; charset=utf-8"` is sent verbatim and keyed verbatim in the spec.
- The `%{"content-type": ...}` shorthand above declares a required key, so the action returns it and Dialyzer expects it there. Write `%{optional(:"content-type") => :"application/pdf"}` to leave it out of the return value — the media type then comes from the typespec alone, which is what an action returning `conn` does.
- An action that returns `conn` directly (below) sets its own `content-type`; declaring the entry makes the generated spec describe what the action actually sends.

## Streaming and raw responses

An action can return a `Plug.Conn` directly instead of `{status, headers, body}`. This enables `send_file/3`, `send_chunked/2`, and any other conn-based response mechanism:

```elixir
@spec download(Plug.Conn.t(), %{id: String.t()}, %{}, %{}, nil) ::
        {200, %{optional(:"content-type") => :"application/octet-stream"}, binary()}
def download(conn, %{id: id}, _query, _headers, _body) do
  path = MyApp.Files.path_for(id)
  conn
  |> put_resp_content_type("application/octet-stream")
  |> send_file(200, path)
end
```

**When a conn is returned, PhoenixSpectral passes it through without schema validation.** The typespec still documents the endpoint for the OpenAPI spec, but the actual response is your responsibility — including its `content-type`, which belongs in the typespec too (see [Non-JSON response bodies](#non-json-response-bodies)) so the generated spec matches what the action sends.

## Ecto schemas

PhoenixSpectral can work directly with Ecto schema structs. Two features in Spectral make this practical: struct defaults and field filtering with `only`.

### Struct defaults

When decoding a JSON request body into a struct, fields absent from the JSON are filled from the struct's `defstruct` defaults — the same values you get from `%MyStruct{}`. Whether a field is required or optional in the JSON depends on its default and type:

| Struct default | Type allows `nil`? | JSON field missing → |
|---|---|---|
| any non-`nil` value | either | struct default used |
| `nil` | yes (`T \| nil`) | `nil` |
| `nil` | no | **error** — field is required |

This means Ecto fields declared with `timestamps()` (which default to `nil`) are handled automatically: by default they are optional on input (the client omits them) and omitted from output when `nil`. No special handling required.

How the generated schema describes such a field, and how a response encodes it, depends on `config :spectra, :nil_fields`:

- `:omit_or_null` (default): the field is optional and allows `null` (for example `"type": ["string", "null"]`); a `nil` value is left out of the response.
- `:omit`: the field is optional and does not allow `null`, the schema from before this setting existed; a `nil` value is left out.
- `:null`: the field is required and allows `null`; a `nil` value is sent as `null`.

PhoenixSpectral encodes responses with this global setting. A webhook payload can instead always send `null`; see the `:nil_fields` key under [Webhooks](#webhooks). See the `nil_fields` table in [Spectral's docs](https://hexdocs.pm/spectral) for details.

### Field filtering with `only`

The `only` option restricts which struct fields appear in encode, decode, and schema generation. Fields not in the list are silently dropped on encode and filled from struct defaults on decode. This is the Ecto equivalent of `@derive {Jason.Encoder, only: [...]}`.

```elixir
defmodule MyApp.User do
  use Ecto.Schema
  use Spectral

  schema "users" do
    field :name, :string
    field :email, :string
    field :password_hash, :string
    has_many :posts, MyApp.Post
    timestamps()
  end

  # Expose only name and email. password_hash, posts association, and
  # timestamps are excluded — Spectral never tries to encode or decode them.
  spectral only: [:name, :email]
  @type public_t :: %__MODULE__{
          name: String.t() | nil,
          email: String.t() | nil,
          password_hash: String.t() | nil,
          posts: term(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }
end
```

You can define multiple types on the same module for different API views — for example a `create_t` for write input and a `response_t` for read output, each with a different `only` list.

### `only` without Ecto

`only` is also useful on plain Elixir structs to expose different views of the same struct or to keep a single struct for both internal and external use:

```elixir
defmodule User do
  use Spectral

  defstruct [:id, :name, :email, :password_hash]

  @type t :: %User{id: pos_integer(), name: String.t(), email: String.t(), password_hash: binary() | nil}

  spectral only: [:id, :name, :email]
  @type public_t :: %User{id: pos_integer(), name: String.t(), email: String.t(), password_hash: binary() | nil}
end
```

The example app in [`example/`](https://github.com/andreashasse/phoenix_spectral/tree/main/example) demonstrates both features: `User` uses `only` to hide `password_hash`, and `UserInput` uses a nil struct default to make `email` optional in the request body.

## Request/Response Behavior

- **Invalid requests** (type mismatch, missing required fields) return `400 Bad Request` with a JSON error body listing the validation errors
- **Response encoding failures** return `500 Internal Server Error` and log the error
- **Missing or malformed typespecs** raise at runtime — actions without `@spec` crash on dispatch; malformed specs crash on spec generation
- Only routes whose controllers `use PhoenixSpectral.Controller` appear in the generated OpenAPI spec; standard Phoenix controllers are ignored

## Example

The [`example/`](https://github.com/andreashasse/phoenix_spectral/tree/main/example) directory contains a complete runnable Phoenix app demonstrating a CRUD user API with path parameters, typed request headers, union return types, and an OpenAPI/Swagger UI endpoint. It also shows a `text/vcard` download endpoint whose media type is declared in the response headers map, and two authentication styles side by side: an `x-api-key` header (an `apiKey` security scheme validated from the controller typespec) and a `Bearer` token (an `http`/`bearer` security scheme verified by a plug, `Example.BearerAuth`, that strips the `Bearer ` prefix at runtime). Both surface in Swagger UI's **Authorize** dialog. To run it:

```bash
cd example
mix deps.get
mise run integration-test   # runs the ExUnit suite in-process
```

## Configuration

PhoenixSpectral delegates encoding, decoding, and schema generation to [Spectral](https://hexdocs.pm/spectral) / [spectra](https://hexdocs.pm/spectra). Configure them directly in `config/config.exs` (or `config/runtime.exs`).

### Custom codecs

Spectral automatically registers its built-in codecs (`Spectral.Codec.DateTime`, `Spectral.Codec.Date`, `Spectral.Codec.MapSet`, `Spectral.Codec.String`) at application startup — no configuration needed.

To register application-level custom codecs, or to override a built-in, add them under the `:spectra` application:

```elixir
# config/config.exs
config :spectra, :codecs, %{
  {MyApp.Money, {:type, :t, 0}} => MyApp.Codec.Money
}
```

The key is `{ModuleOwningType, {:type, type_name, arity}}`. User-configured codecs always take precedence over built-ins. See the [Spectral codec guide](https://hexdocs.pm/spectral/readme.html#custom-codecs) for writing your own codecs with `use Spectral.Codec`.

### Unknown fields

By default, a field in a JSON request body that is not in the type is ignored. To answer 400 instead:

```elixir
config :spectra, :unknown_fields, :reject
```

The generated schemas then have `"additionalProperties": false`. Unknown query params and headers are always ignored.

### camelCase field names

To use camelCase names in all request and response bodies, and in their schemas:

```elixir
config :spectra, :field_case, :camel
```

Path args, query params and headers keep their names. To convert query params too, put `field_case` on the map type:

```elixir
spectral field_case: :camel
@type paging :: %{optional(:page_size) => integer()}  # ?pageSize=20
```

### Production: enable the module types cache

By default, spectra extracts type info from BEAM metadata on every decode/encode call. In production, enable persistent-term caching to avoid that overhead:

```elixir
# config/prod.exs
config :spectra, :use_module_types_cache, true
```

This stores `__spectra_type_info__/0` results in `:persistent_term` after the first call. Safe whenever modules are not hot-reloaded (i.e., in Mix releases). Clear manually with `spectra_module_types:clear(Module)` if needed.

### Unicode validation

spectra skips Unicode validation of list-based strings by default. Enable it when strict validation matters:

```elixir
config :spectra, :check_unicode, true
```

## Going further with Spectral

PhoenixSpectral only wires Phoenix to Spectral — it adds no validation or schema features of its own. Everything below is a **Spectral** feature you configure on your *types*; PhoenixSpectral then applies it automatically to request decoding, response encoding, and the generated OpenAPI spec. This list is a map, not the full manual — follow the links into the [Spectral docs](https://hexdocs.pm/spectral) for the details.

| Want to… | Use Spectral's… | Docs |
|---|---|---|
| Constrain a string's length or shape (min/max length, regex `pattern`, `format`) **without writing a codec** | `spectral type_parameters: %{min_length: …, max_length: …, pattern: …}` on a `String.t()` type | [String and binary constraints](https://hexdocs.pm/spectral/readme.html#string-and-binary-constraints) |
| Expose `camelCase` (or any) JSON keys while keeping `snake_case` structs | `spectral field_aliases: %{first_name: "firstName"}` | [Field Aliases](https://hexdocs.pm/spectral/readme.html#field-aliases) |
| Hide internal fields (e.g. `password_hash`) or expose different views of one struct | `spectral only: [:id, :name]` | [Field Filtering with `only`](https://hexdocs.pm/spectral/readme.html#field-filtering-with-only) |
| Make a body field optional / supply a default | struct `defstruct` defaults + nullable types | [Struct defaults](https://hexdocs.pm/spectral/readme.html#struct-defaults) |
| Accept an enum from a path/query param (e.g. `?role=admin`) | an atom-union type `:: :admin \| :user`, decoded via the `binary_string` format | [Data Serialization API](https://hexdocs.pm/spectral/readme.html#data-serialization-api) |
| Serialize `DateTime`, `Date`, or `MapSet` | the built-in codecs (registered automatically) | [Built-in Codecs](https://hexdocs.pm/spectral/readme.html#built-in-codecs) |
| Encode/decode a domain type with custom rules (prefixed IDs, money, etc.) | `use Spectral.Codec` | [Custom Codecs](https://hexdocs.pm/spectral/readme.html#custom-codecs) |
| Add `title`, `description`, or example payloads to a schema | `spectral title:`, `description:`, `examples_function:` | [Documenting Types with `spectral`](https://hexdocs.pm/spectral/readme.html#documenting-types-with-spectral) |
| Annotate a path/header/query parameter's description | a named type alias with `spectral description: …` | [Parameter descriptions](#parameter-descriptions) (above) |

For example, length and pattern validation needs no controller code at all — declare the constraint on the type and PhoenixSpectral enforces it on every request and advertises it in the OpenAPI schema:

```elixir
defmodule MyApp.Types do
  use Spectral

  spectral type_parameters: %{min_length: 3, max_length: 30, pattern: "^[a-z0-9_]+$"}
  @type username :: String.t()
end

# A request body field typed as username() now rejects "ab" or "Bad Name" with a 400,
# and the OpenAPI schema shows minLength/maxLength/pattern.
```

If you reach for `conn.body_params` or hand-roll validation in a controller, stop and check this table first — Spectral almost certainly does it declaratively.

## Design

- **Typespecs are the single source of truth** — no separate schema definitions; `@spec` drives both docs and validation
- **Action convention** — `(conn, path_args, query_params, headers, body)` → `{status, headers, body}`; union return types produce multiple OpenAPI response entries
- **Crash on bad code, error on bad user input** — malformed typespecs raise; invalid requests return 400, encoding failures return 500
- **Automatic encoding/decoding** — Spectral handles struct serialization
- **Optional caching** — via `persistent_term` for production performance
