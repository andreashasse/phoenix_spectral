defmodule PhoenixSpectral.TagsAndEndpointsTest do
  use ExUnit.Case

  import Plug.Test

  alias Spectral.OpenAPI

  @metadata %{title: "Test API", version: "1.0.0"}

  defp generate(options, router \\ TestTaggedRouter) do
    {:ok, json} = PhoenixSpectral.generate_openapi(router, @metadata, options)
    Jason.decode!(json)
  end

  defp paths(options),
    do: options |> generate() |> Map.fetch!("paths") |> Map.keys() |> Enum.sort()

  defp extra_endpoint(method, path, tags) do
    OpenAPI.endpoint(method, path, %{summary: "Extra", tags: tags})
    |> OpenAPI.with_request_body(TestUserInput, {:type, :t, 0})
    |> OpenAPI.add_response(
      OpenAPI.response(200, "OK")
      |> OpenAPI.response_with_body(TestUserPublic, {:type, :t, 0})
    )
  end

  describe "tags from spectral/1" do
    test "appear as the tags of the operation" do
      spec = generate([])
      assert spec["paths"]["/partner/handoff"]["post"]["tags"] == ["partner"]
      assert spec["paths"]["/partner/beta"]["get"]["tags"] == ["partner", "beta"]
      refute Map.has_key?(spec["paths"]["/things"]["get"], "tags")
    end
  end

  describe "no options" do
    test "all routes are kept and the output is the same as with empty options" do
      {:ok, plain} = PhoenixSpectral.generate_openapi(TestTaggedRouter, @metadata)

      {:ok, empty} =
        PhoenixSpectral.generate_openapi(TestTaggedRouter, @metadata,
          exclude_tags: [],
          endpoints: []
        )

      assert IO.iodata_to_binary(plain) == IO.iodata_to_binary(empty)

      assert paths([]) ==
               ["/partner/beta", "/partner/handoff", "/preview", "/search/{term}", "/things"]
    end

    test "the router of the other tests gives the same output as before" do
      {:ok, plain} = PhoenixSpectral.generate_openapi(TestRouter, @metadata)

      {:ok, filtered} =
        PhoenixSpectral.generate_openapi(TestRouter, @metadata, exclude_tags: ["partner"])

      assert IO.iodata_to_binary(plain) == IO.iodata_to_binary(filtered)
    end
  end

  describe ":include_tags" do
    test "keeps the operations that have at least one of the tags" do
      assert paths(include_tags: ["partner"]) ==
               ["/partner/beta", "/partner/handoff", "/search/{term}"]

      assert paths(include_tags: ["beta"]) == ["/partner/beta", "/preview"]
    end

    test "several tags keep an operation that has any of them" do
      assert paths(include_tags: ["partner", "beta"]) ==
               ["/partner/beta", "/partner/handoff", "/preview", "/search/{term}"]
    end

    test "an operation without tags is dropped, and an empty list keeps nothing" do
      refute "/things" in paths(include_tags: ["partner"])
      assert paths(include_tags: []) == []
    end

    test "schemas used only by dropped operations are not emitted" do
      schemas = generate(include_tags: ["beta"])["components"]["schemas"]
      assert Map.has_key?(schemas, "TestUserPublic")
      refute Map.has_key?(schemas, "TestUserInput")
      refute Map.has_key?(schemas, "TestError")
    end
  end

  describe ":exclude_tags" do
    test "drops the operations that have one of the tags" do
      assert paths(exclude_tags: ["partner"]) == ["/preview", "/things"]
      assert paths(exclude_tags: ["beta"]) == ["/partner/handoff", "/search/{term}", "/things"]
    end

    test "keeps operations without tags" do
      assert "/things" in paths(exclude_tags: ["partner", "beta"])
    end
  end

  describe ":include_tags and :exclude_tags together" do
    test "an operation needs an included tag and no excluded tag" do
      assert paths(include_tags: ["partner"], exclude_tags: ["beta"]) ==
               ["/partner/handoff", "/search/{term}"]
    end

    test "excluding the only included tag leaves nothing" do
      assert paths(include_tags: ["partner"], exclude_tags: ["partner"]) == []
    end
  end

  describe "option validation" do
    test "tags that are not a list of strings raise" do
      assert_raise ArgumentError, ~r/:include_tags must be a list of strings/, fn ->
        generate(include_tags: [:partner])
      end

      assert_raise ArgumentError, ~r/:exclude_tags must be a list of strings/, fn ->
        generate(exclude_tags: "partner")
      end
    end

    test "unknown options still raise" do
      assert_raise ArgumentError, ~r/include_tag: \["partner"\]/, fn ->
        generate(include_tag: ["partner"])
      end
    end
  end

  describe ":endpoints" do
    test "an extra endpoint appears in paths beside the router's routes" do
      spec = generate(endpoints: [extra_endpoint(:post, "/actions", [])])

      assert "/actions" in Map.keys(spec["paths"])
      assert "/things" in Map.keys(spec["paths"])
      op = spec["paths"]["/actions"]["post"]
      assert op["summary"] == "Extra"
      assert op["requestBody"]["content"]["application/json"]["schema"]["$ref"] =~ "TestUserInput"
      assert Map.has_key?(spec["components"]["schemas"], "TestUserPublic")
    end

    test "extra endpoints are placed after the router's routes" do
      {:ok, plain} = PhoenixSpectral.generate_openapi(TestTaggedRouter, @metadata)

      {:ok, with_extra} =
        PhoenixSpectral.generate_openapi(TestTaggedRouter, @metadata, endpoints: [])

      assert IO.iodata_to_binary(plain) == IO.iodata_to_binary(with_extra)
    end

    test "an extra endpoint is filtered out by tag" do
      endpoints = [
        extra_endpoint(:post, "/search", ["partner"]),
        extra_endpoint(:post, "/actions", ["other"]),
        extra_endpoint(:post, "/untagged", [])
      ]

      assert "/search" in paths(include_tags: ["partner"], endpoints: endpoints)
      refute "/actions" in paths(include_tags: ["partner"], endpoints: endpoints)
      refute "/untagged" in paths(include_tags: ["partner"], endpoints: endpoints)
      refute "/search" in paths(exclude_tags: ["partner"], endpoints: endpoints)
      assert "/actions" in paths(exclude_tags: ["partner"], endpoints: endpoints)
    end

    test "a path that a router route uses raises" do
      assert_raise ArgumentError, ~r{"/things".*already used by a route}, fn ->
        generate(endpoints: [extra_endpoint(:post, "/things", [])])
      end
    end

    test "a path template with another parameter name collides too" do
      assert_raise ArgumentError, ~r{already used by a route}, fn ->
        generate(endpoints: [extra_endpoint(:get, "/search/{q}", [])])
      end
    end

    test "a route dropped by the tag filter does not collide" do
      spec =
        generate(
          include_tags: ["partner"],
          endpoints: [extra_endpoint(:post, "/preview", ["partner"])]
        )

      assert "/preview" in Map.keys(spec["paths"])
    end

    test "an endpoint that the filter drops does not collide either" do
      assert "/things" in paths(
               exclude_tags: ["partner"],
               endpoints: [extra_endpoint(:post, "/things", ["partner"])]
             )
    end

    test "the use case: a partner document with its routes and the partner's endpoints" do
      spec =
        generate(
          include_tags: ["partner"],
          endpoints: [
            extra_endpoint(:post, "/actions", ["partner"]),
            extra_endpoint(:post, "/not-partner", [])
          ]
        )

      assert Map.keys(spec["paths"]) |> Enum.sort() ==
               ["/actions", "/partner/beta", "/partner/handoff", "/search/{term}"]
    end
  end

  describe "PhoenixSpectral.OpenAPIController options" do
    defp show(controller) do
      conn(:get, "/openapi")
      |> Plug.Conn.put_private(:phoenix_format, "json")
      |> controller.show(%{})
      |> Map.fetch!(:resp_body)
      |> Jason.decode!()
    end

    test ":exclude_tags leaves the tagged routes out of the document" do
      assert show(TestTaggedOpenAPIController)["paths"] |> Map.keys() |> Enum.sort() ==
               ["/preview", "/things"]
    end

    test ":include_tags and :endpoints give the partner document, also when cached" do
      expected = ["/actions", "/partner/beta", "/partner/handoff", "/search/{term}"]

      for _ <- 1..2 do
        assert show(TestPartnerOpenAPIController)["paths"] |> Map.keys() |> Enum.sort() ==
                 expected
      end
    end
  end
end
