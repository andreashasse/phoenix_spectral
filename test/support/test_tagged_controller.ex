defmodule TestTaggedController do
  @moduledoc false
  use PhoenixSpectral.Controller, formats: [:json]

  @spec index(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, [TestUser.t()]}
  def index(_conn, _path_args, _query_params, _headers, _body), do: {200, %{}, []}

  spectral(summary: "Create a one-time login link", tags: ["partner"])

  @spec handoff(Plug.Conn.t(), %{}, %{}, %{}, TestUserInput.t()) ::
          {201, %{}, TestUser.t()} | {422, %{}, TestError.t()}
  def handoff(_conn, _path_args, _query_params, _headers, _body), do: {422, %{}, nil}

  spectral(summary: "Beta feature", tags: ["beta"])

  @spec preview(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, TestUserPublic.t()}
  def preview(_conn, _path_args, _query_params, _headers, _body), do: {200, %{}, nil}

  spectral(summary: "Partner beta feature", tags: ["partner", "beta"])

  @spec both(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, TestUser.t()}
  def both(_conn, _path_args, _query_params, _headers, _body), do: {200, %{}, nil}

  spectral(summary: "Search", tags: ["partner"])

  @spec search(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, TestUser.t()}
  def search(_conn, _path_args, _query_params, _headers, _body), do: {200, %{}, nil}
end

defmodule TestTaggedRouter do
  @moduledoc false
  use Phoenix.Router

  get("/things", TestTaggedController, :index)
  post("/partner/handoff", TestTaggedController, :handoff)
  get("/preview", TestTaggedController, :preview)
  get("/partner/beta", TestTaggedController, :both)
  get("/search/:term", TestTaggedController, :search)
end

defmodule TestTaggedOpenAPIController do
  @moduledoc false
  use PhoenixSpectral.OpenAPIController,
    router: TestTaggedRouter,
    title: "Public API",
    version: "1.0.0",
    exclude_tags: ["partner"]
end

defmodule TestPartnerOpenAPIController do
  @moduledoc false
  use PhoenixSpectral.OpenAPIController,
    router: TestTaggedRouter,
    title: "Partner API",
    version: "0.1.0",
    cache: true,
    include_tags: ["partner"],
    endpoints: [
      Spectral.OpenAPI.endpoint(:post, "/actions", %{tags: ["partner"]})
      |> Spectral.OpenAPI.add_response(
        Spectral.OpenAPI.response(200, "OK")
        |> Spectral.OpenAPI.response_with_body(TestUserPublic, {:type, :t, 0})
      )
    ]
end
