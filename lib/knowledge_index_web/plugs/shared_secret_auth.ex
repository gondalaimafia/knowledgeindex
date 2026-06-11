defmodule KnowledgeIndexWeb.Plugs.SharedSecretAuth do
  @moduledoc """
  Shared-secret bearer auth for the /api surface.

  The API was previously unauthenticated with enumerable workspace UUIDs,
  which exposed destructive routes (reset-workspace, delete-source) to
  anyone with the hostname. Product Console now sends
  `Authorization: Bearer <KI_SHARED_SECRET>` on every request
  (server/knowledge-index.ts kiHeaders); this plug enforces the same value.

  Behavior:
  - `KI_SHARED_SECRET` unset: no-op. Local dev keeps working and the
    rollout is zero downtime (PC ships header-sending first, then this).
  - `/api/health` is exempt so PC's kiHealth probe and any external
    monitor keep working without credentials.
  - Everything else under the pipeline 401s without a matching secret.

  Comparison uses Plug.Crypto.secure_compare to avoid timing leaks.
  """

  import Plug.Conn

  @exempt_paths ["/api/health"]

  def init(opts), do: opts

  def call(conn, _opts) do
    secret = Application.get_env(:knowledge_index, :ki_shared_secret)

    cond do
      is_nil(secret) or secret == "" ->
        conn

      conn.request_path in @exempt_paths ->
        conn

      authorized?(conn, secret) ->
        conn

      true ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(401, Jason.encode!(%{error: "Unauthorized"}))
        |> halt()
    end
  end

  defp authorized?(conn, secret) do
    expected = "Bearer " <> secret

    conn
    |> get_req_header("authorization")
    |> Enum.any?(fn header ->
      byte_size(header) == byte_size(expected) and
        Plug.Crypto.secure_compare(header, expected)
    end)
  end
end
