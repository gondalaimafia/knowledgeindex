defmodule KnowledgeIndex.Pipeline.QueryTest do
  use KnowledgeIndex.DataCase, async: true

  alias KnowledgeIndex.Pipeline.Query
  alias KnowledgeIndex.Repo
  alias KnowledgeIndex.Schema.IndexEntry

  test "search returns scored index matches scoped to one workspace" do
    workspace_id = workspace_id()
    other_workspace_id = workspace_id()

    insert_entry(workspace_id, "pricing-feedback", "Pricing Feedback", "Customers mention billing friction", "source_summary")
    insert_entry(workspace_id, "onboarding", "Onboarding Notes", "Activation checklist", "source_summary")
    insert_entry(other_workspace_id, "hidden-pricing", "Pricing Feedback", "Other workspace billing friction", "source_summary")

    assert {:ok, results} = Query.search(workspace_id, "billing friction", limit: 10)

    assert [%{slug: "pricing-feedback", title: "Pricing Feedback"}] = results
  end

  test "search honors page type and limit" do
    workspace_id = workspace_id()

    insert_entry(workspace_id, "decision-one", "Billing Decision", "billing", "decision")
    insert_entry(workspace_id, "decision-two", "Billing Followup", "billing", "decision")
    insert_entry(workspace_id, "source-one", "Billing Source", "billing", "source_summary")

    assert {:ok, results} = Query.search(workspace_id, "billing", page_type: "decision", limit: 1)

    assert length(results) == 1
    assert hd(results).page_type == "decision"
  end

  defp insert_entry(workspace_id, slug, title, summary, page_type) do
    %IndexEntry{}
    |> IndexEntry.changeset(%{
      workspace_id: workspace_id,
      wiki_page_slug: slug,
      title: title,
      summary: summary,
      page_type: page_type,
      category: "sources"
    })
    |> Repo.insert!()
  end
end
