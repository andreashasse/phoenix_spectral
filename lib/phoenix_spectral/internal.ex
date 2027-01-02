defmodule PhoenixSpectral.Internal do
  @moduledoc false

  require Record

  # Mix does not see a change in a header of a dependency without this.
  @external_resource Application.app_dir(:spectra, "include/spectra_internal.hrl")

  Record.defrecordp(
    :sp_literal,
    Record.extract(:sp_literal, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_map,
    Record.extract(:sp_map, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_user_type_ref,
    Record.extract(:sp_user_type_ref, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_remote_type,
    Record.extract(:sp_remote_type, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :sp_simple_type,
    Record.extract(:sp_simple_type, from_lib: "spectra/include/spectra_internal.hrl")
  )

  Record.defrecordp(
    :literal_map_field,
    Record.extract(:literal_map_field, from_lib: "spectra/include/spectra_internal.hrl")
  )

  @content_type_header "content-type"
  @json_content_type "application/json"

  # Returns the fields together with the type info they resolve in: an alias to a map in
  # another module has fields whose types are local to that module.
  def map_fields(sp_map(fields: fields), type_info), do: {fields, type_info}

  def map_fields(type_ref, type_info) do
    {resolved, resolved_type_info} = resolve_type_ref(type_ref, type_info)
    map_fields(resolved, resolved_type_info)
  end

  # The type info travels with the resolved type because a remote reference resolves in
  # its own module's type info. apply_args/3 substitutes the reference's arguments for
  # the alias's variables, and returns the type untouched for an arity-0 alias.
  def resolve_type_ref(
        sp_user_type_ref(type_name: name, arity: arity, variables: variables),
        type_info
      ) do
    {:ok, type} = Spectral.TypeInfo.find_type(type_info, name, arity)
    {:spectra_util.apply_args(type_info, type, variables), type_info}
  end

  def resolve_type_ref(sp_remote_type(mfargs: {mod, name, args}), _type_info) do
    remote_type_info = mod.__spectra_type_info__()
    {:ok, type} = Spectral.TypeInfo.find_type(remote_type_info, name, length(args))
    {:spectra_util.apply_args(remote_type_info, type, args), remote_type_info}
  end

  def pop_content_type(headers_type, type_info) do
    {fields, fields_type_info} = map_fields(headers_type, type_info)

    case Enum.split_with(fields, &content_type_field?/1) do
      {[], header_fields} ->
        {nil, header_fields, fields_type_info}

      {[content_type_field], header_fields} ->
        {content_type(content_type_field), header_fields, fields_type_info}

      {[_, _ | _] = content_type_fields, _header_fields} ->
        raise ArgumentError,
              "PhoenixSpectral: a response headers map declares #{length(content_type_fields)} " <>
                "content-type entries; it may declare at most one media type"
    end
  end

  def response_content_type(headers_type, type_info) do
    {content_type, _header_fields, _fields_type_info} = pop_content_type(headers_type, type_info)
    content_type
  end

  def content_type_header?(binary_name) do
    String.downcase(binary_name) == @content_type_header
  end

  def json_content_type?(content_type) do
    media_type = media_type(content_type)
    media_type == @json_content_type or String.ends_with?(media_type, "+json")
  end

  def binary_body_type?(body_type, type_info) do
    case resolve_body_type(body_type, type_info) do
      sp_simple_type(type: :binary) -> true
      sp_literal(value: nil) -> true
      sp_remote_type(mfargs: {String, :t, []}) -> true
      _other -> false
    end
  end

  def resolve_body_type(sp_user_type_ref() = type_ref, type_info) do
    {resolved, resolved_type_info} = resolve_type_ref(type_ref, type_info)
    resolve_body_type(resolved, resolved_type_info)
  end

  def resolve_body_type(sp_remote_type(mfargs: {mod, _name, _args}) = type_ref, type_info) do
    Code.ensure_loaded(mod)

    if function_exported?(mod, :__spectra_type_info__, 0) do
      {resolved, resolved_type_info} = resolve_type_ref(type_ref, type_info)
      resolve_body_type(resolved, resolved_type_info)
    else
      type_ref
    end
  end

  def resolve_body_type(type, _type_info), do: type

  defp media_type(content_type) do
    content_type
    |> String.split(";", parts: 2)
    |> hd()
    |> String.trim()
    |> String.downcase()
  end

  defp content_type_field?(literal_map_field(binary_name: binary_name)) do
    content_type_header?(binary_name)
  end

  defp content_type_field?(_other_map_field), do: false

  defp content_type(literal_map_field(val_type: sp_literal(binary_value: declared))) do
    if String.contains?(declared, "/") do
      declared
    else
      raise_invalid_content_type(declared)
    end
  end

  defp content_type(literal_map_field(val_type: val_type)) do
    raise_invalid_content_type(val_type)
  end

  defp raise_invalid_content_type(declared) do
    raise ArgumentError,
          "PhoenixSpectral: the \"content-type\" entry of a response headers map declares the " <>
            "response media type and must be a literal atom, e.g. " <>
            ~s(%{"content-type": :"application/pdf"}, got: #{inspect(declared)})
  end
end
