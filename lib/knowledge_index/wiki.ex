defmodule KnowledgeIndex.Wiki do
  require Logger

  alias KnowledgeIndex.Repo
  alias KnowledgeIndex.Schema.{WikiPage, IndexEntry}

  import Ecto.Query

  def load_index(workspace_id) do
    try do
      entries =
        Repo.all(
          from e in IndexEntry,
            where: e.workspace_id == ^workspace_id,
            order_by: [e.category, e.title]
        )

      {:ok, entries}
    rescue
      exception ->
        Logger.error("[Wiki] Failed to load index for workspace #{workspace_id}: #{Exception.message(exception)}")
        {:error, {:load_index_failed, exception}}
    end
  end

  def all_pages(workspace_id) do
    try do
      pages =
        Repo.all(
          from p in WikiPage,
            where: p.workspace_id == ^workspace_id,
            order_by: p.title
        )

      {:ok, pages}
    rescue
      exception ->
        Logger.error("[Wiki] Failed to load pages for workspace #{workspace_id}: #{Exception.message(exception)}")
        {:error, {:load_pages_failed, exception}}
    end
  end
end
