defmodule KnowledgeIndex.SchemaTest do
  use KnowledgeIndex.DataCase, async: true

  alias KnowledgeIndex.Schema.{RawSource, WikiPage}

  describe "raw source changeset" do
    test "stores a checksum for accepted source content" do
      changeset =
        RawSource.changeset(%RawSource{}, %{
          workspace_id: workspace_id(),
          source_type: "feedback",
          title: "Pricing feedback",
          content: "The pricing page is hard to understand."
        })

      assert changeset.valid?
      assert get_change(changeset, :checksum) == :crypto.hash(:sha256, "The pricing page is hard to understand.") |> Base.encode16(case: :lower)
    end

    test "accepts artifact sources from Product Console" do
      changeset =
        RawSource.changeset(%RawSource{}, %{
          workspace_id: workspace_id(),
          source_type: "artifact",
          title: "Artifact",
          content: "Artifact content"
        })

      assert changeset.valid?
    end

    test "rejects unknown source types" do
      changeset =
        RawSource.changeset(%RawSource{}, %{
          workspace_id: workspace_id(),
          source_type: "unknown",
          title: "Unknown",
          content: "Unknown content"
        })

      refute changeset.valid?
      assert {"is invalid", _} = changeset.errors[:source_type]
    end
  end

  describe "wiki page changeset" do
    test "requires supported page types" do
      changeset =
        WikiPage.changeset(%WikiPage{}, %{
          workspace_id: workspace_id(),
          title: "Roadmap",
          slug: "roadmap",
          page_type: "roadmap",
          content: "Roadmap content"
        })

      refute changeset.valid?
      assert {"is invalid", _} = changeset.errors[:page_type]
    end
  end
end
