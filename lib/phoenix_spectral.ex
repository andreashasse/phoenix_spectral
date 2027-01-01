defmodule PhoenixSpectral do
  @moduledoc """
  Generates OpenAPI 3.1 specifications from Phoenix router and typed controllers.

  Controllers that `use PhoenixSpectral.Controller` and define typespecs on their
  action functions become the single source of truth for OpenAPI documentation.

  The schema for each request and response is derived from your types by `Spectral`.
  Schema details — descriptions, examples, string constraints, field aliases, custom
  codecs — are declared on the types via Spectral's `spectral/1` macro; see the
  [Spectral docs](https://hexdocs.pm/spectral).

  ## Usage

      {:ok, spec} = PhoenixSpectral.generate_openapi(MyAppWeb.Router, %{title: "My API", version: "1.0.0"})
  """

  # Records extracted from deps/spectra/include/spectra_internal.hrl.
  require Record

  # Mix does not see a change in a header of a dependency without this.
  @external_resource Application.app_dir(:spectra, "include/spectra_internal.hrl")

  Record.defrecordp(
    :sp_function_spec,
    Record.extract(:sp_function_spec, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_literal,
    Record.extract(:sp_literal, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_tuple,
    Record.extract(:sp_tuple, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :literal_map_field,
    Record.extract(:literal_map_field, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_union,
    Record.extract(:sp_union, from_lib: "spectra/include/spectra_internal.hrl")
  )

  @type webhook :: %{
          required(:name) => binary(),
          required(:method) => :spectra_openapi.http_method(),
          required(:module) => module(),
          required(:payload) => {:type, atom(), arity()},
          optional(:headers) => {:type, atom(), arity()},
          optional(:responses) => [{:spectra_openapi.http_status_code(), binary()}],
          optional(:nil_fields) => :null,
          optional(:doc) => :spectra_openapi.endpoint_doc()
        }

  @type option ::
          {:webhooks, [webhook()]}
          | {:include_tags, [String.t()]}
          | {:exclude_tags, [String.t()]}
          | {:endpoints, [:spectra_openapi.endpoint_spec()]}
          | :pre_encoded
          | {:pre_encoded, boolean()}

  @webhook_keys [:name, :method, :module, :payload, :headers, :responses, :nil_fields, :doc]

  @doc """
  Generates an OpenAPI 3.1 specification from a Phoenix router module.

  Introspects all routes in the router, extracts type information from
  controllers, and builds an OpenAPI spec.

  ## Parameters

  - `router` - A Phoenix router module
  - `metadata` - Map with API metadata. Required keys:
    - `:title` — API title
    - `:version` — API version string

    Optional keys:
    - `:summary` — short one-line summary of the API (appears in `info.summary`)
    - `:description` — longer description of the API (appears in `info.description`)
    - `:terms_of_service` — URL string for terms of service
    - `:contact` — map with `:name`, `:url`, and/or `:email`
    - `:license` — map with `:name` and optional `:url` or `:identifier`
    - `:servers` — list of server maps, each with `:url` and optional `:description`

  ## Returns

  - `{:ok, iodata}` - Complete OpenAPI 3.1 specification as JSON iodata
  - `{:error, errors}` - List of errors if generation fails

  ## Parameter descriptions via typed type aliases

  To add a description to a path or header parameter, define a named type alias
  for the parameter's type and annotate it with `spectral description: "..."`:

      spectral description: "The user's unique identifier"
      @type user_id :: String.t()

      @spec show(%{id: user_id()}, %{}, nil) :: {200, %{}, User.t()}
      def show(%{id: id}, _headers, _body), do: ...

  PhoenixSpectral reads the type's metadata when building the spec and adds the
  `description` field to the parameter object in the OpenAPI output.

  ## Response content types

  A response body is documented under `application/json` unless its response headers map
  declares a media type as a literal atom under `content-type`:

      @spec mandate_pdf(Plug.Conn.t(), %{id: String.t()}, %{}, %{}, nil) ::
              {200, %{"content-type": :"application/pdf"}, binary()}
              | {404, %{}, Error.t()}

  The 200 response is then emitted with `content: {"application/pdf": ...}`, the 404 stays
  JSON, and the `content-type` entry itself is not listed in the response's `headers`
  object — the media type it declares is where the body hangs instead. A
  non-JSON media type is sent verbatim at runtime, so its body type must be `binary()`;
  declaring anything else raises here rather than generating a spec the endpoint cannot
  serve. A `nil` body type is the exception — it declares no body, so the response carries
  no `content` at all, and a type alias that resolves to `nil` is treated the same way.
  See `PhoenixSpectral.Controller` for how such a body is sent.
  """
  @spec generate_openapi(module(), map()) :: {:ok, iodata()} | {:error, list()}
  def generate_openapi(router, metadata) do
    generate_openapi(router, metadata, [])
  end

  @doc """
  Generates an OpenAPI 3.1 specification, with options.

  ## Options

  - `:webhooks` — list of webhook declarations, emitted under the spec's top-level
    [`webhooks`](https://spec.openapis.org/oas/v3.1.0#oasWebhooks) key (see below)
  - `:include_tags` — list of strings. Keep only the operations that have at least one of
    these tags (see "Filtering by tag" below)
  - `:exclude_tags` — list of strings. Drop every operation that has one of these tags
  - `:endpoints` — list of endpoints built with `Spectral.OpenAPI.endpoint/2,3` that are not
    routes in the router, added to `paths` (see "Extra endpoints" below)
  - `:pre_encoded` — return a map instead of iodata, skipping JSON encoding

  Anything else raises.

  ## Filtering by tag

  One router and one set of types can produce several documents. Tag an action next to its
  summary, with `spectral(summary: "...", tags: ["partner"])` before its `@spec`, and filter
  with `:include_tags` and `:exclude_tags`. An operation is kept when it has at least one tag
  in `:include_tags` (if that option is given) and no tag in `:exclude_tags`. An operation
  without tags has none to match, so `include_tags: [...]` drops it and `exclude_tags: [...]`
  keeps it. `include_tags: []` therefore keeps nothing. A repeated option adds to the list.

  The tags are those in the operation's own doc, so they also appear as `tags` on the
  operations in the output. Without either option, the output is the same as before the
  options existed.

  A dropped operation contributes nothing to `components`: a schema that only it used is
  not emitted.

  ## Extra endpoints

  `:endpoints` describes operations that the router does not serve, such as endpoints a third
  party hosts and your application calls. Build each one with `Spectral.OpenAPI.endpoint/2,3`
  and the builder functions, using the same Spectral types your client code encodes and
  decodes, so the document cannot drift from the code. The endpoints are added to `paths`
  after the router's routes, and go through the tag filter like any route, using
  the `tags` in their doc map.

  A path that is already used by a route of the router raises `ArgumentError`. Only routes
  that are in the document count, so a route dropped by the tag filter does not collide.
  Paths are compared after the router's `:id` segments are written as `{id}`, and parameter
  names are ignored, because OpenAPI treats `/users/{id}` and `/users/{user_id}` as one path.

  ## Webhooks

  Webhooks describe requests your API sends out, so they have no route and are
  declared explicitly. See the README for details. Each entry is a map:

  - `:name` — event name the webhook is keyed by (required, e.g. `"userCreated"`)
  - `:method` — HTTP method your API uses when calling the consumer (required, usually `:post`)
  - `:module` — module owning the payload type (required)
  - `:payload` — the payload type reference (required, e.g. `{:type, :t, 0}`)
  - `:headers` — reference to a map type in `:module` whose fields are the headers your
    API sends (optional, e.g. `{:type, :webhook_headers, 0}`). Each field becomes a header
    parameter, required when its key is `required(...)`
  - `:responses` — list of `{status_code, description}` tuples, where `status_code` is an
    integer or a range from `"1XX"` to `"5XX"` (optional, defaults to none)
  - `:nil_fields` — set to `:null` when the code that sends the webhook encodes the
    payload with `Spectral.encode/5` and `nil_fields: :null` (optional). The payload
    schema then lists every field that allows `nil` in `required` and allows `null`.
    If the type is also used without the option, the webhook gets a second schema
    named `<Name>Nullable`. See `Spectral.OpenAPI.with_nil_fields/2`
  - `:doc` — operation documentation map, as for `Spectral.OpenAPI.endpoint/3` (optional)

  A malformed entry or an unknown key raises.

  ## Example

      PhoenixSpectral.generate_openapi(MyAppWeb.Router, metadata,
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
      )

  A document for one partner only, written to a file by a script:

      {:ok, json} =
        PhoenixSpectral.generate_openapi(
          MyAppWeb.Router,
          %{title: "Partner integration", version: "0.1.0"},
          include_tags: ["partner"],
          endpoints: [
            Spectral.OpenAPI.endpoint(:post, "/search", %{tags: ["partner"]})
            |> Spectral.OpenAPI.with_request_body(Partner.Search, {:type, :request, 0})
            |> Spectral.OpenAPI.add_response(
              Spectral.OpenAPI.response(200, "OK")
              |> Spectral.OpenAPI.response_with_body(Partner.Search, {:type, :response, 0})
            )
          ]
        )

      File.write!("partner.openapi.json", json)
  """
  @spec generate_openapi(module(), map(), [option()]) ::
          {:ok, iodata() | map()} | {:error, list()}
  def generate_openapi(router, metadata, options) when is_list(options) do
    %{
      webhooks: webhooks,
      endpoints: extra_endpoints,
      include_tags: include_tags,
      exclude_tags: exclude_tags,
      encode_options: encode_options
    } = split_options(options)

    keep? = &keep_operation?(&1, include_tags, exclude_tags)

    routes =
      router
      |> Phoenix.Router.routes()
      |> Enum.filter(&api_route?/1)
      |> Enum.map(&{&1, route_endpoint(&1)})
      |> Enum.filter(fn {_route, endpoint} -> keep?.(endpoint) end)

    extra_endpoints = Enum.filter(extra_endpoints, keep?)
    check_path_collisions!(Enum.map(routes, &elem(&1, 1)), extra_endpoints)

    endpoints =
      Enum.map(routes, fn {route, endpoint} -> complete_endpoint(endpoint, route) end) ++
        extra_endpoints

    :spectra_openapi.to_openapi(
      metadata,
      endpoints,
      Enum.map(webhooks, &to_webhook/1),
      encode_options
    )
  end

  @list_options [:webhooks, :endpoints, :include_tags, :exclude_tags]

  # Keyword functions cannot split this list: it mixes bare atoms with tuples.
  defp split_options(options) do
    {listed, rest} =
      Enum.split_with(options, &match?({key, _} when key in @list_options, &1))

    case Enum.reject(rest, &encode_option?/1) do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "unrecognized option(s) #{inspect(unknown)} passed to " <>
                "PhoenixSpectral.generate_openapi/3. Supported options are " <>
                ":webhooks, :endpoints, :include_tags, :exclude_tags and :pre_encoded."
    end

    values = Enum.group_by(listed, &elem(&1, 0), &elem(&1, 1))

    Enum.each([:include_tags, :exclude_tags], fn key ->
      values |> Map.get(key, []) |> Enum.each(&validate_tags!(key, &1))
    end)

    %{
      webhooks: values |> Map.get(:webhooks, []) |> Enum.concat(),
      endpoints: values |> Map.get(:endpoints, []) |> Enum.concat(),
      include_tags: values |> Map.get(:include_tags) |> concat_or_nil(),
      exclude_tags: values |> Map.get(:exclude_tags, []) |> Enum.concat(),
      encode_options: rest
    }
  end

  defp concat_or_nil(nil), do: nil
  defp concat_or_nil(lists), do: Enum.concat(lists)

  defp validate_tags!(key, tags) do
    if not (is_list(tags) and Enum.all?(tags, &is_binary/1)) do
      raise ArgumentError,
            "#{inspect(key)} must be a list of strings, got: #{inspect(tags)}"
    end
  end

  defp encode_option?(:pre_encoded), do: true
  defp encode_option?({:pre_encoded, value}) when is_boolean(value), do: true
  defp encode_option?(_other), do: false

  # `include` is nil when the option was not given, which keeps every operation.
  defp keep_operation?(%{doc: doc}, include, exclude) do
    tags = Map.get(doc, :tags, [])

    (include == nil or Enum.any?(tags, &(&1 in include))) and
      not Enum.any?(tags, &(&1 in exclude))
  end

  defp check_path_collisions!(route_endpoints, extra_endpoints) do
    route_paths = MapSet.new(route_endpoints, &path_template(&1.path))

    case Enum.find(extra_endpoints, &MapSet.member?(route_paths, path_template(&1.path))) do
      nil ->
        :ok

      %{path: path} ->
        raise ArgumentError,
              "the path #{inspect(path)} of an endpoint passed in :endpoints is already " <>
                "used by a route of the router"
    end
  end

  # `/users/{id}` and `/users/{user_id}` are the same path in OpenAPI.
  defp path_template(path), do: Regex.replace(~r/\{[^}]*\}/, path, "{}")

  defp to_webhook(%{name: name, method: method, module: module, payload: payload} = webhook) do
    case Map.keys(webhook) -- @webhook_keys do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown webhook key(s) #{inspect(unknown)}"
    end

    type_info = module.__spectra_type_info__()
    find_webhook_type!(module, type_info, payload)

    Spectral.OpenAPI.webhook(name, method, Map.get(webhook, :doc, %{}))
    |> Spectral.OpenAPI.with_request_body(module, payload)
    |> add_webhook_headers(module, type_info, Map.get(webhook, :headers))
    |> add_webhook_responses(Map.get(webhook, :responses, []))
    |> add_webhook_nil_fields(Map.fetch(webhook, :nil_fields))
  end

  defp add_webhook_nil_fields(webhook, :error), do: webhook

  defp add_webhook_nil_fields(webhook, {:ok, nil_fields}),
    do: Spectral.OpenAPI.with_nil_fields(webhook, nil_fields)

  defp add_webhook_headers(webhook, _module, _type_info, nil), do: webhook

  defp add_webhook_headers(webhook, module, type_info, type_ref) do
    headers_type = find_webhook_type!(module, type_info, type_ref)
    add_parameters(webhook, :header, type_info, headers_type)
  end

  defp find_webhook_type!(module, type_info, {:type, name, arity}) do
    case Spectral.TypeInfo.find_type(type_info, name, arity) do
      {:ok, type} ->
        type

      :error ->
        raise ArgumentError, "type #{inspect(name)}/#{arity} not found in #{inspect(module)}"
    end
  end

  defp add_webhook_responses(webhook, responses) do
    Enum.reduce(responses, webhook, fn {status, description}, acc ->
      Spectral.OpenAPI.add_response(acc, Spectral.OpenAPI.response(status, description))
    end)
  end

  defp api_route?(%{plug: plug}) do
    Code.ensure_loaded(plug)
    function_exported?(plug, :__spectra_type_info__, 0)
  end

  # The bare endpoint, with the operation doc and no parameters or responses yet. Cheap
  # enough to build for every route, so the tag filter can run before the types are read.
  defp route_endpoint(%{verb: verb, path: path, plug: controller, plug_opts: action}) do
    Spectral.OpenAPI.endpoint(verb, phoenix_path_to_openapi_path(path), controller, action, 5)
  end

  defp complete_endpoint(endpoint, %{verb: verb, plug: controller, plug_opts: action}) do
    {path_args_type, query_params_type, headers_type, body_type, return_type} =
      extract_handler_type(controller, action)

    type_info = controller.__spectra_type_info__()

    endpoint
    |> maybe_add_request_body(verb, controller, body_type)
    |> add_parameters(:header, type_info, headers_type)
    |> add_parameters(:query, type_info, query_params_type)
    |> add_parameters(:path, type_info, path_args_type)
    |> add_responses(controller, type_info, action, extract_responses(return_type))
  end

  defp maybe_add_request_body(endpoint, verb, controller, body_type) do
    if http_method_supports_body?(verb) do
      Spectral.OpenAPI.with_request_body(endpoint, controller, body_type)
    else
      endpoint
    end
  end

  defp add_responses(endpoint, controller, type_info, action, responses) do
    Enum.reduce(responses, endpoint, fn {status, headers_type, body_type}, ep ->
      {content_type, header_fields, headers_type_info} =
        PhoenixSpectral.Internal.pop_content_type(headers_type, type_info)

      Spectral.OpenAPI.response(status, status_code_description(status))
      |> add_response_body(
        controller,
        action,
        collapse_nil_body_type(body_type, type_info),
        content_type
      )
      |> add_response_headers(Spectral.TypeInfo.get_module(headers_type_info), header_fields)
      |> then(&Spectral.OpenAPI.add_response(ep, &1))
    end)
  end

  defp collapse_nil_body_type(body_type, type_info) do
    case PhoenixSpectral.Internal.resolve_body_type(body_type, type_info) do
      sp_literal(value: nil) = nil_type -> nil_type
      _other -> body_type
    end
  end

  defp add_response_body(response, controller, _action, body_type, nil) do
    Spectral.OpenAPI.response_with_body(response, controller, body_type)
  end

  defp add_response_body(response, controller, action, body_type, content_type) do
    type_info = controller.__spectra_type_info__()

    if not PhoenixSpectral.Internal.json_content_type?(content_type) and
         not PhoenixSpectral.Internal.binary_body_type?(body_type, type_info) do
      raise ArgumentError,
            "PhoenixSpectral: #{inspect(controller)}.#{action}/5 declares content type " <>
              "#{content_type}, whose body is sent verbatim, so its body type must be " <>
              "binary(), got: #{inspect(body_type)}"
    end

    Spectral.OpenAPI.response_with_body(response, controller, body_type, content_type)
  end

  defp add_response_headers(response, module, header_fields) do
    Enum.reduce(header_fields, response, fn field, acc ->
      literal_map_field(kind: kind, binary_name: binary_name, val_type: val_type) = field

      Spectral.OpenAPI.response_with_header(acc, binary_name, module, %{
        required: kind == :exact,
        schema: val_type
      })
    end)
  end

  defp extract_handler_type(controller, action) do
    type_info = controller.__spectra_type_info__()

    {:ok,
     [
       sp_function_spec(
         args: [_conn_type, path_args, query_params, headers, body],
         return: return_type
       )
       | _
     ]} = Spectral.TypeInfo.find_function(type_info, action, 5)

    {path_args, query_params, headers, body, return_type}
  end

  defp extract_responses(sp_union(types: types)) do
    Enum.flat_map(types, &extract_single_response/1)
  end

  defp extract_responses(other) do
    extract_single_response(other)
  end

  defp extract_single_response(sp_tuple(fields: [status_type, headers_type, body_type])) do
    sp_literal(value: status) = status_type
    [{status, headers_type, body_type}]
  end

  defp add_parameters(endpoint, location, type_info, params_type) do
    {fields, fields_type_info} = PhoenixSpectral.Internal.map_fields(params_type, type_info)
    module = Spectral.TypeInfo.get_module(fields_type_info)

    Enum.reduce(fields, endpoint, fn field, ep ->
      literal_map_field(kind: kind, binary_name: binary_name, val_type: val_type) = field

      param_spec = %{
        name: binary_name,
        in: location,
        required: location == :path or kind == :exact,
        schema: val_type
      }

      Spectral.OpenAPI.with_parameter(ep, module, param_spec)
    end)
  end

  @path_param_regex ~r/:([a-zA-Z_][a-zA-Z0-9_]*)/

  defp phoenix_path_to_openapi_path(path) do
    Regex.replace(@path_param_regex, path, "{\\1}")
  end

  defp http_method_supports_body?(:post), do: true
  defp http_method_supports_body?(:put), do: true
  defp http_method_supports_body?(:patch), do: true
  defp http_method_supports_body?(_), do: false

  defp status_code_description(200), do: "OK"
  defp status_code_description(201), do: "Created"
  defp status_code_description(204), do: "No Content"
  defp status_code_description(400), do: "Bad Request"
  defp status_code_description(401), do: "Unauthorized"
  defp status_code_description(403), do: "Forbidden"
  defp status_code_description(404), do: "Not Found"
  defp status_code_description(409), do: "Conflict"
  defp status_code_description(422), do: "Unprocessable Entity"
  defp status_code_description(500), do: "Internal Server Error"
  defp status_code_description(code), do: "Response #{code}"
end
