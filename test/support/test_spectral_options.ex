defmodule TestOptions.Tree do
  @moduledoc false
  use Spectral

  defstruct [:weight, children: []]

  @type t :: %__MODULE__{weight: float(), children: [t()]}
end

defmodule TestOptions.Circle do
  @moduledoc false
  use Spectral

  defstruct [:radius]

  @type t :: %__MODULE__{radius: float()}
end

defmodule TestOptions.Square do
  @moduledoc false
  use Spectral

  defstruct [:side]

  @type t :: %__MODULE__{side: float()}
end

defmodule TestOptions.Admin.Account do
  @moduledoc false
  use Spectral

  defstruct [:role]

  @type t :: %__MODULE__{role: String.t()}

  spectral(component_name: "AdminAccount")
  @type named :: %__MODULE__{role: String.t()}
end

defmodule TestOptions.Account do
  @moduledoc false
  use Spectral

  defstruct [:email]

  @type t :: %__MODULE__{email: String.t()}
end

defmodule TestOptionsController do
  @moduledoc false
  use PhoenixSpectral.Controller, formats: [:json]

  spectral(discriminator: %{property: "type", source: :struct_name})
  @type shape :: TestOptions.Circle.t() | TestOptions.Square.t()

  @spec tree(Plug.Conn.t(), %{}, %{optional(:scale) => float()}, %{}, TestOptions.Tree.t()) ::
          {200, %{}, TestOptions.Tree.t()}
  def tree(_conn, _path_args, _query_params, _headers, body), do: {200, %{}, body}

  spectral(field_case: :camel)
  @type paging :: %{optional(:page_size) => integer()}

  @spec paged(Plug.Conn.t(), %{}, paging(), %{}, nil) :: {200, %{}, %{page_size: integer()}}
  def paged(_conn, _path_args, query_params, _headers, _body), do: {200, %{}, query_params}

  @spec inline_paged(Plug.Conn.t(), %{}, %{optional(:page_size) => integer()}, %{}, nil) ::
          {200, %{}, %{page_size: integer()}}
  def inline_paged(_conn, _path_args, query_params, _headers, _body), do: {200, %{}, query_params}

  @spec shape(Plug.Conn.t(), %{}, %{}, %{}, shape()) :: {200, %{}, shape()}
  def shape(_conn, _path_args, _query_params, _headers, body), do: {200, %{}, body}

  @spec account(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, TestOptions.Account.t()}
  def account(_conn, _path_args, _query_params, _headers, _body),
    do: {200, %{}, %TestOptions.Account{email: "a@example.com"}}

  @spec admin(Plug.Conn.t(), %{}, %{}, %{}, nil) :: {200, %{}, TestOptions.Admin.Account.t()}
  def admin(_conn, _path_args, _query_params, _headers, _body),
    do: {200, %{}, %TestOptions.Admin.Account{role: "owner"}}

  spectral(tags: ["admin"])

  @spec named_admin(Plug.Conn.t(), %{}, %{}, %{}, nil) ::
          {200, %{}, TestOptions.Admin.Account.named()}
  def named_admin(_conn, _path_args, _query_params, _headers, _body),
    do: {200, %{}, %TestOptions.Admin.Account{role: "owner"}}
end

defmodule TestOptionsRouter do
  @moduledoc false
  use Phoenix.Router

  post("/tree", TestOptionsController, :tree)
  post("/shape", TestOptionsController, :shape)
  get("/paged", TestOptionsController, :paged)
  get("/inline-paged", TestOptionsController, :inline_paged)
  get("/account", TestOptionsController, :account)
  get("/admin", TestOptionsController, :named_admin)
end

defmodule TestSameComponentNameRouter do
  @moduledoc false
  use Phoenix.Router

  get("/account", TestOptionsController, :account)
  get("/admin", TestOptionsController, :admin)
end

defmodule TestSamePathRouter do
  @moduledoc false
  use Phoenix.Router

  scope "/", host: "www." do
    get("/account", TestOptionsController, :account)
  end

  scope "/", host: "admin." do
    get("/account", TestOptionsController, :named_admin)
  end
end
