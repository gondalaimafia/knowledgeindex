defmodule KnowledgeIndex.WikiTest do
  use KnowledgeIndex.DataCase, async: true

  alias KnowledgeIndex.{Index, Repo, Wiki}
  alias KnowledgeIndex.Schema.WikiPage

  test "rebuilds a workspace scoped index from wiki pages" do
    workspace_id = workspace_id()
    other_workspace_id = workspace_id()

    insert_page(workspace_id, "beta", "Beta", "decision", "Beta summary")
    insert_page(workspace_id, "alpha", "Alpha", "source_summary", "Alpha summary")
    insert_page(other_workspace_id, "hidden", "Hidden", "decision", "Hidden summary")

    assert {:ok, 2} = Index.rebuild(workspace_id)
    assert {:ok, entries} = Wiki.load_index(workspace_id)

    assert Enum.map(entries, & &1.wiki_page_slug) == ["beta", "alpha"]
    assert Enum.map(entries, & &1.category) == ["decisions", "sources"]
  end

  test "loads pages only for the requested workspace" do
    workspace_id = workspace_id()
    other_workspace_id = workspace_id()

    insert_page(workspace_id, "visible", "Visible", "source_summary", "Visible summary")
    insert_page(other_workspace_id, "hidden", "Hidden", "source_summary", "Hidden summary")

    assert {:ok, pages} = Wiki.all_pages(workspace_id)
    assert Enum.map(pages, & &1.slug) == ["visible"]
  end

  defp insert_page(workspace_id, slug, title, page_type, summary) do
    %WikiPage{}
    |> WikiPage.changeset(%{
      workspace_id: workspace_id,
      slug: slug,
      title: title,
      page_type: page_type,
      summary: summary,
      content: "#{title} content"
    })
    |> Repo.insert!()
  end
end
