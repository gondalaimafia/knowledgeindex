defmodule KnowledgeIndex.DataCase do
  use ExUnit.CaseTemplate

  using do
    quote do
      alias KnowledgeIndex.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import KnowledgeIndex.DataCase
    end
  end

  setup tags do
    KnowledgeIndex.DataCase.setup_sandbox(tags)
    :ok
  end

  def setup_sandbox(tags) do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(KnowledgeIndex.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  def workspace_id, do: Ecto.UUID.generate()
end
