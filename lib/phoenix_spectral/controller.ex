defmodule PhoenixSpectral.Controller do
  @moduledoc """
  A Phoenix controller module that validates requests and responses using typespecs.

  When you `use PhoenixSpectral.Controller`, your controller actions use the convention
  `(conn, path_args, query_params, headers, body)` instead of the standard
  Phoenix `(conn, params)`. Request data is decoded and validated against your typespecs,
  and responses are encoded automatically.

  Decoding, validation, and encoding are performed by `Spectral` from the types in
  your `@spec`. See the [Spectral docs](https://hexdocs.pm/spectral) for how to shape
  a type (optional fields, string constraints, field aliases, custom codecs).

  ## Usage

      defmodule MyAppWeb.UserController do
        use PhoenixSpectral.Controller

        @spec show(Plug.Conn.t(), %{id: String.t()}, %{}, %{}, nil) :: {200, %{}, User.t()}
        def show(_conn, path_args, _query_params, _headers, _body) do
          user = Repo.get!(User, path_args.id)
          {200, %{}, user}
        end

        @spec create(Plug.Conn.t(), %{}, %{}, %{}, UserInput.t()) :: {201, %{}, User.t()} | {422, %{}, Error.t()}
        def create(_conn, _path_args, _query_params, _headers, body) do
          case Repo.insert(body) do
            {:ok, user} -> {201, %{}, user}
            {:error, changeset} -> {422, %{}, format_errors(changeset)}
          end
        end
      end

  ## Options

  - `:on_invalid_request` — a 2-arity function or `{module, function}` tuple invoked
    when request decoding/validation fails. It receives `(conn, [%Spectral.Error{}])`
    and must return a `Plug.Conn` (typically via `Plug.Conn.send_resp/3`). Use this to
    map validation failures into your application's own error envelope and status code.
    When omitted, the default renderer (below) is used.

  All other options are forwarded to `use Phoenix.Controller` (e.g. `formats: [:json]`).

  ## Invalid request responses

  By default, a failed request validation returns `400 Bad Request` with a JSON body:

      {
        "error": "Bad Request",
        "details": [
          {
            "type": "type_mismatch",
            "location": ["currency"],
            "message": "type_mismatch at currency",
            "got": "USD"
          }
        ]
      }

  Each detail carries the error `type`, the field `location` (as strings), a
  human-readable `message`, and `got` — the offending value from the request — when
  one is available. To produce a different shape or status, pass `:on_invalid_request`.

  ## Non-JSON response bodies

  A response's media type is declared as a `content-type` entry in its response headers
  map, with the media type as a literal atom. The body is then sent verbatim instead of
  JSON-encoded, and the OpenAPI spec documents it under that media type:

      @spec mandate_pdf(Plug.Conn.t(), %{id: String.t()}, %{}, %{}, nil) ::
              {200, %{"content-type": :"application/pdf"}, binary()}
              | {404, %{}, Error.t()}
      def mandate_pdf(_conn, %{id: id}, _query_params, _headers, _body) do
        case Documents.pdf(id) do
          {:ok, pdf} -> {200, %{"content-type": :"application/pdf"}, pdf}
          :not_found -> {404, %{}, %Error{message: "Not found"}}
        end
      end

  The response carries `content-type: application/pdf`, and the entry behaves like every
  other declared response header: required here, so the action must return it, and the
  value it returns is validated against the declared media type — returning
  `:"application/xml"` under this spec raises, as returning an integer for a
  `String.t()` header does. Declare it `optional(:"content-type")` to leave it out of the
  returned map; the media type is then taken from the typespec alone, which is also how
  an action that returns `conn` (below) declares what it sends.

  What the entry does *not* do is travel the ordinary header path: the media type is read
  from the typespec — that is what makes it available to the OpenAPI generator — the
  response's `content-type` is set from it rather than from the returned value, and the
  spec keys the response body under it instead of listing it as a response header.

  Under a non-JSON media type the body must be typed and returned as a `binary()`;
  anything else raises. A `nil` body type — directly or through an alias that resolves to
  it — declares no body instead: the response is sent empty, and returning a body under it
  raises. `application/json` and `*+json` bodies are still encoded by
  `Spectral.encode`, whatever their casing, and only they get `; charset=utf-8` appended —
  bake a charset into the atom (`:"text/csv; charset=utf-8"`) when another format needs
  one. The declaration applies to the one response it is declared on — the 404 above is
  still JSON.

  ## Required vs optional query params and headers

  - `%{required(:key) => type}` — missing key returns `400 Bad Request`
  - `%{optional(:key) => type}` — missing key is omitted from the decoded map

  Path parameters are always required.

  ## OpenAPI annotations with spectral/1

  `use PhoenixSpectral.Controller` implies `use Spectral`. Use `spectral/1` before
  `@spec` to annotate the endpoint with `summary:` and `description:`. On type
  aliases, `spectral description: "..."` adds a description to the parameter in
  the OpenAPI output.

  ## Actions without @spec

  Actions without a `@spec` crash on dispatch and during OpenAPI generation — use
  a plain `use Phoenix.Controller` module to bypass PhoenixSpectral entirely.

  ## Using conn

  `conn` is always passed as the first argument. Use it for out-of-band context —
  `conn.assigns` (auth from upstream plugs), `conn.remote_ip`, `conn.host`,
  `conn.method`, `conn.private`, etc.

  Do not use `conn` to access data that is already decoded and validated by the
  framework: use `path_args`, `query_params`, `headers`, and `body` instead.
  Reading from `conn.path_params`, `conn.query_params`, `conn.req_headers`, or
  `conn.body_params` directly bypasses type validation.

  An action may also return `conn` directly for streaming, file sends, or any
  other response that cannot be expressed as `{status, headers, body}`. In that case,
  PhoenixSpectral passes the conn through without schema validation — the typespec still
  documents the endpoint, but the response is the caller's responsibility. Declare the
  response's media type as a `content-type` entry in the response headers map (see
  "Non-JSON response bodies" above) so the generated spec describes what the action sends.

  ## How It Works

  1. Extracts path params, query params, headers, and body from `conn`
  2. Decodes and validates them against the action's typespec via `Spectral.decode`
  3. Calls your handler as `action(conn, path_args, query_params, headers, decoded_body)`
  4. Encodes the `{status, headers, body}` response via `Spectral.encode`, or sends it
     verbatim when the response declares a non-JSON `content-type`
  5. Sends the response on `conn`
  6. On validation failure, returns a 400 response
  """

  alias Plug.Conn

  require Logger
  # Records extracted from deps/spectra/include/spectra_internal.hrl.
  require Record

  # Mix does not see a change in a header of a dependency without this.
  @external_resource Application.app_dir(:spectra, "include/spectra_internal.hrl")

  @default_content_type "application/json"

  Record.defrecordp(
    :sp_function_spec,
    Record.extract(:sp_function_spec, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_literal,
    Record.extract(:sp_literal, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_map,
    Record.extract(:sp_map, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_tuple,
    Record.extract(:sp_tuple, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_union,
    Record.extract(:sp_union, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_user_type_ref,
    Record.extract(:sp_user_type_ref, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :literal_map_field,
    Record.extract(:literal_map_field, from_lib: "spectra/include/spectra_internal.hrl")
  )

  defmacro __using__(opts) do
    {on_invalid_request, phoenix_opts} = Keyword.pop(opts, :on_invalid_request)

    quote do
      use Phoenix.Controller, unquote(phoenix_opts)
      use Spectral

      @doc false
      def __phoenix_spectral_on_invalid_request__, do: unquote(on_invalid_request)

      @before_compile PhoenixSpectral.Controller
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      defoverridable action: 2

      def action(conn, _opts) do
        action_name = Phoenix.Controller.action_name(conn)
        PhoenixSpectral.Controller.dispatch(conn, __MODULE__, action_name)
      end
    end
  end

  def dispatch(conn, controller, action) do
    type_info = controller.__spectra_type_info__()

    {path_args_type, query_params_type, headers_type, body_type} =
      lookup_action_types(type_info, action)

    with {:ok, path_args} <-
           decode_path_args(conn, type_info, path_args_type, controller, action),
         {:ok, query_params} <- decode_query_params(conn, type_info, query_params_type),
         {:ok, headers} <- decode_request_headers(conn, type_info, headers_type),
         {:ok, body} <- decode_request_body(conn, type_info, body_type) do
      case apply(controller, action, [conn, path_args, query_params, headers, body]) do
        %Conn{} = returned_conn ->
          returned_conn

        {status, response_headers, response_body} when is_integer(status) ->
          send_typed_response(
            conn,
            type_info,
            controller,
            action,
            status,
            response_headers,
            response_body
          )

        other ->
          raise "PhoenixSpectral action #{inspect(controller)}.#{action} must return " <>
                  "{status, headers, body} or Plug.Conn, got: #{inspect(other)}"
      end
    else
      {:error, errors} ->
        render_invalid_request(conn, controller, errors)
    end
  end

  defp render_invalid_request(conn, controller, errors) do
    case controller.__phoenix_spectral_on_invalid_request__() do
      nil -> default_invalid_request(conn, errors)
      fun when is_function(fun, 2) -> fun.(conn, errors)
      {module, function} -> apply(module, function, [conn, errors])
    end
  end

  defp default_invalid_request(conn, errors) do
    body =
      Phoenix.json_library().encode!(%{error: "Bad Request", details: format_errors(errors)})

    conn
    |> Conn.put_resp_content_type(@default_content_type)
    |> Conn.send_resp(400, body)
  end

  defp decode_request_body(conn, type_info, body_type) do
    raw_body =
      case conn.body_params do
        %Conn.Unfetched{} -> nil
        params when map_size(params) == 0 -> nil
        params -> params
      end

    Spectral.decode(raw_body, type_info, body_type, :json, [:pre_decoded])
  end

  defp lookup_action_types(type_info, action) do
    {:ok,
     [
       sp_function_spec(
         args: [_conn_type, path_args_type, query_params_type, headers_type, body_type]
       )
       | _
     ]} = Spectral.TypeInfo.find_function(type_info, action, 5)

    {path_args_type, query_params_type, headers_type, body_type}
  end

  defp decode_path_args(conn, type_info, path_args_type, controller, action) do
    {fields, fields_type_info} = PhoenixSpectral.Internal.map_fields(path_args_type, type_info)
    raw_path_params = conn.path_params

    Enum.reduce_while(fields, {:ok, %{}}, fn field, {:ok, acc} ->
      literal_map_field(name: name, binary_name: binary_name, val_type: val_type) = field

      case Map.fetch(raw_path_params, binary_name) do
        {:ok, raw_value} ->
          decode_value(raw_value, name, fields_type_info, val_type, acc)

        :error ->
          raise "PhoenixSpectral: path param #{inspect(binary_name)} declared in typespec for " <>
                  "#{inspect(controller)}.#{action}/5 is not present in conn.path_params. " <>
                  "Does the router path match the typespec?"
      end
    end)
  end

  defp decode_query_params(conn, type_info, query_params_type) do
    {fields, fields_type_info} = PhoenixSpectral.Internal.map_fields(query_params_type, type_info)

    raw_query_params =
      case conn.query_params do
        %Conn.Unfetched{} ->
          %{query_params: params} = Conn.fetch_query_params(conn)
          params

        params ->
          params
      end

    Enum.reduce_while(fields, {:ok, %{}}, fn field, {:ok, acc} ->
      literal_map_field(kind: kind, name: name, binary_name: binary_name, val_type: val_type) =
        field

      case Map.fetch(raw_query_params, binary_name) do
        {:ok, raw_value} ->
          decode_value(raw_value, name, fields_type_info, val_type, acc)

        :error when kind == :exact ->
          {:halt, {:error, [%Spectral.Error{type: :missing_data, location: [name]}]}}

        :error ->
          {:cont, {:ok, acc}}
      end
    end)
  end

  defp decode_request_headers(conn, type_info, headers_type) do
    {fields, fields_type_info} = PhoenixSpectral.Internal.map_fields(headers_type, type_info)
    raw_headers = conn.req_headers

    Enum.reduce_while(fields, {:ok, %{}}, fn field, {:ok, acc} ->
      literal_map_field(kind: kind, name: name, binary_name: binary_name, val_type: val_type) =
        field

      case List.keyfind(raw_headers, binary_name, 0) do
        {_key, raw_value} ->
          decode_value(raw_value, name, fields_type_info, val_type, acc)

        nil when kind == :exact ->
          {:halt, {:error, [%Spectral.Error{type: :missing_data, location: [name]}]}}

        nil ->
          {:cont, {:ok, acc}}
      end
    end)
  end

  defp decode_value(raw_value, name, type_info, val_type, acc) do
    case Spectral.decode(raw_value, type_info, val_type, :binary_string) do
      {:ok, decoded} -> {:cont, {:ok, Map.put(acc, name, decoded)}}
      {:error, errors} -> {:halt, {:error, errors}}
    end
  end

  defp send_typed_response(
         conn,
         type_info,
         controller,
         action,
         status,
         response_headers,
         response_body
       ) do
    headers_type = lookup_response_headers_type(type_info, action, status)
    content_type = PhoenixSpectral.Internal.response_content_type(headers_type, type_info)
    {fields, fields_type_info} = PhoenixSpectral.Internal.map_fields(headers_type, type_info)

    conn = encode_response_headers(conn, fields_type_info, action, fields, response_headers)
    body_type = lookup_response_body_type(type_info, action, status)
    content_type = content_type || @default_content_type

    case encode_response_body(type_info, body_type, response_body, content_type) do
      {:ok, encoded} ->
        conn
        |> put_response_content_type(content_type)
        |> Conn.send_resp(status, encoded)

      {:error, errors} ->
        Logger.error(
          "PhoenixSpectral: response encoding failed for #{inspect(controller)}.#{action}/5: #{inspect(errors)}"
        )

        conn
        |> Conn.put_resp_content_type(@default_content_type)
        |> Conn.send_resp(
          500,
          ~s({"error":"Internal Server Error","message":"Response encoding failed"})
        )
    end
  end

  defp find_return_tuple(type_info, action, status) do
    {:ok, [sp_function_spec(return: return_type) | _]} =
      Spectral.TypeInfo.find_function(type_info, action, 5)

    tuples =
      case return_type do
        sp_union(types: types) -> types
        sp_tuple() = t -> [t]
      end

    Enum.find(tuples, fn sp_tuple(fields: [sp_literal(value: s), _, _]) -> s == status end)
  end

  defp lookup_response_body_type(type_info, action, status) do
    sp_tuple(fields: [_status_type, _headers_type, body_type]) =
      find_return_tuple(type_info, action, status)

    body_type
  end

  defp lookup_response_headers_type(type_info, action, status) do
    sp_tuple(fields: [_status_type, headers_type, _body_type]) =
      find_return_tuple(type_info, action, status)

    headers_type
  end

  defp encode_response_body(type_info, body_type, body, content_type) do
    case PhoenixSpectral.Internal.resolve_body_type(body_type, type_info) do
      sp_literal(value: nil) -> {:ok, empty_response_body(body)}
      _other -> encode_present_body(type_info, body_type, body, content_type)
    end
  end

  defp encode_present_body(type_info, body_type, body, content_type) do
    if PhoenixSpectral.Internal.json_content_type?(content_type) do
      case Spectral.encode(body, type_info, body_type, :json, [:pre_encoded]) do
        {:ok, term} -> {:ok, Phoenix.json_library().encode!(term)}
        {:error, _} = err -> err
      end
    else
      {:ok, raw_response_body(body, content_type)}
    end
  end

  defp empty_response_body(nil), do: ""

  defp empty_response_body(body) do
    raise "PhoenixSpectral: a response whose declared body type is nil must return nil, " <>
            "got: #{inspect(body)}"
  end

  defp raw_response_body(body, _content_type) when is_binary(body), do: body

  defp raw_response_body(body, content_type) do
    raise "PhoenixSpectral: a response declaring content type #{content_type} must return a " <>
            "binary body, got: #{inspect(body)}"
  end

  defp put_response_content_type(conn, content_type) do
    Conn.put_resp_content_type(conn, content_type, response_charset(content_type))
  end

  defp response_charset(content_type) do
    cond do
      String.contains?(content_type, ";") -> nil
      PhoenixSpectral.Internal.json_content_type?(content_type) -> "utf-8"
      true -> nil
    end
  end

  defp put_declared_header(conn, binary_name, encoded) do
    if PhoenixSpectral.Internal.content_type_header?(binary_name) do
      conn
    else
      Conn.put_resp_header(conn, binary_name, encoded)
    end
  end

  defp encode_response_headers(conn, type_info, action, fields, response_headers) do
    Enum.reduce(fields, conn, fn field, acc ->
      literal_map_field(kind: kind, name: name, binary_name: binary_name, val_type: val_type) =
        field

      case Map.fetch(response_headers, name) do
        {:ok, value} ->
          {:ok, encoded} = Spectral.encode(value, type_info, val_type, :binary_string)
          put_declared_header(acc, binary_name, encoded)

        :error when kind == :exact ->
          raise "PhoenixSpectral: required response header #{inspect(binary_name)} declared in " <>
                  "typespec for #{action}/5 is missing from the response"

        :error ->
          acc
      end
    end)
  end

  defp format_errors(errors) when is_list(errors) do
    Enum.map(errors, &format_error/1)
  end

  defp format_error(%Spectral.Error{location: location, type: type, context: context} = error) do
    detail = %{
      type: type,
      location: Enum.map(location, &to_string/1),
      message: Exception.message(error)
    }

    # The raw context carries internal spectra type records that are not JSON-safe,
    # so only the offending user value (decoded from the request) is surfaced.
    case context do
      %{value: value} -> Map.put(detail, :got, value)
      _ -> detail
    end
  end
end
