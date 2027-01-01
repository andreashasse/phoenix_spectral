defmodule PhoenixSpectral.SpectralOptionsTest do
  use ExUnit.Case

  import Plug.Test

  @metadata %{title: "Test API", version: "1.0.0"}
  @parsers Plug.Parsers.init(parsers: [:json], json_decoder: Jason)

  defp post(path, body) do
    conn =
      conn(:post, path, Jason.encode!(body))
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Parsers.call(@parsers)
      |> TestOptionsRouter.call(TestOptionsRouter.init([]))

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp get(path) do
    conn = TestOptionsRouter.call(conn(:get, path), TestOptionsRouter.init([]))
    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp param_names(path) do
    for param <- generate(TestOptionsRouter)["paths"][path]["get"]["parameters"],
        do: param["name"]
  end

  defp generate(router, options \\ []) do
    {:ok, json} = PhoenixSpectral.generate_openapi(router, @metadata, options)
    Jason.decode!(json)
  end

  defp schemas(router), do: generate(router)["components"]["schemas"]

  defp reject_unknown_fields(_context) do
    Application.put_env(:spectra, :unknown_fields, :reject)
    on_exit(fn -> Application.delete_env(:spectra, :unknown_fields) end)
  end

  describe "float()" do
    test "a whole number in a JSON body is accepted" do
      assert {200, %{"weight" => 1.0}} = post("/tree", %{weight: 1, children: []})
    end

    test "a whole number in a query param is accepted" do
      assert {200, _} = post("/tree?scale=1", %{weight: 1.0, children: []})
    end
  end

  describe "field_case: :camel" do
    test "on a query params type names the params in requests and in the spec" do
      assert {200, %{"page_size" => 5}} = get("/paged?pageSize=5")
      assert ["pageSize"] == param_names("/paged")
    end

    test "as the application setting renames body fields, but not inline params" do
      Application.put_env(:spectra, :field_case, :camel)
      on_exit(fn -> Application.delete_env(:spectra, :field_case) end)

      assert {200, %{"pageSize" => 5}} = get("/inline-paged?page_size=5")
      assert ["page_size"] == param_names("/inline-paged")
    end
  end

  describe "a recursive type" do
    test "is one schema that refers to itself" do
      tree = schemas(TestOptionsRouter)["Tree"]

      assert tree["properties"]["children"]["items"] == %{"$ref" => "#/components/schemas/Tree"}
    end
  end

  describe "unknown fields" do
    test "are ignored by default" do
      assert {200, body} = post("/tree", %{weight: 1.0, children: [], extra: 1})
      refute Map.has_key?(body, "extra")
      refute Map.has_key?(schemas(TestOptionsRouter)["Tree"], "additionalProperties")
    end
  end

  describe "with config :spectra, :unknown_fields, :reject" do
    setup :reject_unknown_fields

    test "an unknown field in the body gives 400 with its location" do
      child = %{weight: 1.0, children: [], extra: %{a: 1}}

      assert {400, %{"details" => [detail]}} = post("/tree", %{weight: 1.0, children: [child]})

      assert detail == %{
               "type" => "unknown_field",
               "location" => ["children", "1", "extra"],
               "message" => "unknown_field at children.1.extra",
               "got" => %{"a" => 1}
             }
    end

    test "an unknown query param is still ignored" do
      assert {200, _} = post("/tree?extra=1", %{weight: 1.0, children: []})
    end

    test "the schema does not allow additional properties" do
      assert schemas(TestOptionsRouter)["Tree"]["additionalProperties"] == false
    end
  end

  describe "a union with a discriminator" do
    test "the tag chooses the struct and is in the response" do
      square = %{"type" => "square", "side" => 2.0}
      assert {200, ^square} = post("/shape", square)
    end

    test "an unknown tag gives 400" do
      assert {400, %{"details" => [%{"location" => ["type"]}]}} =
               post("/shape", %{type: "hexagon", side: 2.0})
    end

    test "is oneOf with a discriminator in the spec" do
      spec = generate(TestOptionsRouter)
      body = spec["paths"]["/shape"]["post"]["requestBody"]["content"]["application/json"]
      schema = body["schema"]

      assert [_circle, _square] = schema["oneOf"]
      assert schema["discriminator"]["propertyName"] == "type"
      assert Map.keys(schema["discriminator"]["mapping"]) == ["circle", "square"]

      for "#/components/schemas/" <> member <- Map.values(schema["discriminator"]["mapping"]) do
        assert Map.has_key?(spec["components"]["schemas"], member)
      end
    end
  end

  describe "two types with the same component name" do
    test "raise" do
      assert_raise ArgumentError, ~r/schema name Account is used by both/, fn ->
        generate(TestSameComponentNameRouter)
      end
    end

    test "are both in the spec when one has a component_name" do
      assert %{"Account" => _, "AdminAccount" => _} = schemas(TestOptionsRouter)
    end
  end

  describe "two routes with the same method and path" do
    test "raise" do
      assert_raise ArgumentError, ~r"duplicate endpoint operation for GET /account", fn ->
        generate(TestSamePathRouter)
      end
    end

    test "work when a tag keeps only one of them" do
      assert %{"/account" => _} = generate(TestSamePathRouter, exclude_tags: ["admin"])["paths"]
    end
  end
end
