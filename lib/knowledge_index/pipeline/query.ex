defmodule KnowledgeIndex.Pipeline.Query do
  alias KnowledgeIndex.{Repo, Wiki, LLM, Log, Pipeline}
  alias KnowledgeIndex.Schema.WikiPage

  import Ecto.Query
  import Pgvector.Ecto.Query

  @moduledoc """
  Query the Knowledge Index.

  Per Karpathy: the LLM reads the index first to find relevant pages,
  then drills into them. Good answers get filed back as wiki pages —
  explorations compound in the knowledge base just like ingested sources.

  Two retrieval strategies:
  1. Index-first (structural): read index → find relevant page slugs → fetch full pages
  2. Semantic (vector): embed query → cosine similarity over wiki embeddings

  For PM queries, structural often wins because the questions are specific:
  "What did we decide about notifications?" → index scan → decision pages
  "What's our retention trend?" → index scan → outcome pages for retention
  """

  @max_index_pages 10
  @max_semantic_pages 5
  @max_context_chars 30_000

  @stopwords ~w(a an the is are was were be been being have has had do does did
    will would shall should may might must can could of in to for on with at by
    from as into through during before after above below between out about up
    this that these those it its what which who whom how when where why not no
    and or but if then else so than too very just also already still even both)

  def run(workspace_id, query_text, opts \\ []) do
    file_answer = Keyword.get(opts, :file_answer, true)

    with {:ok, index} <- Wiki.load_index(workspace_id),
         {:ok, relevant_slugs} <- find_relevant_pages(workspace_id, query_text, index),
         {:ok, pages} <- fetch_pages(workspace_id, relevant_slugs),
         {:ok, answer} <- synthesize(workspace_id, query_text, pages),
         {:ok, _} <- maybe_file_answer(workspace_id, query_text, answer, file_answer),
         {:ok, _} <- Log.append(workspace_id, :query, query_text, %{
           pages_consulted: relevant_slugs,
           answer_filed: file_answer
         }) do
      {:ok, answer}
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Page retrieval
  # ──────────────────────────────────────────────────────────────────────────

  defp find_relevant_pages(workspace_id, query_text, index) do
    # Strategy 1: index scan (fast, structural)
    index_slugs = scan_index(query_text, index)

    # Strategy 2: semantic search (embedding similarity)
    semantic_slugs = semantic_search(workspace_id, query_text)

    # Merge and deduplicate, index results first
    all_slugs =
      (index_slugs ++ semantic_slugs)
      |> Enum.uniq()
      |> Enum.take(@max_index_pages + @max_semantic_pages)

    {:ok, all_slugs}
  end

  defp scan_index(query_text, index_entries) do
    query_words =
      query_text
      |> String.downcase()
      |> String.split(~r/\s+/)
      |> Enum.reject(&(&1 in @stopwords))

    index_entries
    |> Enum.map(fn entry ->
      combined = "#{String.downcase(entry.title)} #{String.downcase(entry.summary)}"
      score = Enum.count(query_words, &String.contains?(combined, &1))
      {entry.wiki_page_slug, score}
    end)
    |> Enum.filter(fn {_, score} -> score > 0 end)
    |> Enum.sort_by(fn {_, score} -> score end, :desc)
    |> Enum.take(@max_index_pages)
    |> Enum.map(fn {slug, _} -> slug end)
  end

  defp semantic_search(workspace_id, query_text) do
    case LLM.embed(query_text) do
      {:ok, embedding} ->
        Repo.all(
          from p in WikiPage,
            where: p.workspace_id == ^workspace_id,
            where: not is_nil(p.embedding),
            order_by: cosine_distance(p.embedding, ^embedding),
            limit: @max_semantic_pages,
            select: p.slug
        )
      {:error, _} ->
        []
    end
  end

  defp fetch_pages(workspace_id, slugs) do
    pages =
      Repo.all(
        from p in WikiPage,
          where: p.workspace_id == ^workspace_id and p.slug in ^slugs
      )

    # Lazy enrichment — fill in Summary/Insights if not cached yet
    enriched_pages =
      Enum.map(pages, fn page ->
        case Pipeline.Enrich.enrich_if_needed(page) do
          {:ok, enriched} -> enriched
          _ -> page
        end
      end)

    {:ok, enriched_pages}
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Synthesis
  # ──────────────────────────────────────────────────────────────────────────

  defp synthesize(workspace_id, query_text, pages) do
    # Budget page content to stay within LLM context limits
    pages_text =
      pages
      |> Enum.reduce_while({"", 0}, fn page, {acc, chars} ->
        page_text = "## [[#{page.slug}]] #{page.title}\n\n#{page.content}\n\n---\n\n"
        new_chars = chars + String.length(page_text)

        if new_chars > @max_context_chars do
          # Truncate this page's content to fit the remaining budget
          remaining = max(@max_context_chars - chars - 200, 0)
          truncated = "## [[#{page.slug}]] #{page.title}\n\n#{String.slice(page.content, 0, remaining)}...\n\n---\n\n"
          {:halt, {acc <> truncated, @max_context_chars}}
        else
          {:cont, {acc <> page_text, new_chars}}
        end
      end)
      |> elem(0)

    prompt = """
    Answer the following question using only the wiki pages provided.
    Cite pages using [[slug]] format.
    If the wiki does not contain enough information, say so explicitly.

    Question: #{query_text}

    Wiki pages:
    #{pages_text}
    """

    LLM.complete(prompt,
      system: query_system_prompt(),
      workspace_id: workspace_id,
      command: "ki_query"
    )
  end

  defp query_system_prompt do
    """
    You are answering questions for a product manager using their team's knowledge wiki.
    Be specific and grounded. Cite wiki pages. Do not hallucinate information not in the wiki.
    If information is missing, say what's missing and suggest what source might fill the gap.
    Keep answers focused and actionable.
    """
  end

  # ──────────────────────────────────────────────────────────────────────────
  # File answer back to wiki (answers compound in the knowledge base)
  # ──────────────────────────────────────────────────────────────────────────

  defp maybe_file_answer(_workspace_id, _query, _answer, false), do: {:ok, :skipped}

  defp maybe_file_answer(workspace_id, query_text, answer, true) do
    slug = "query-#{:crypto.hash(:md5, query_text) |> Base.encode16(case: :lower) |> String.slice(0, 8)}"
    title = "Q: #{String.slice(query_text, 0, 80)}"

    attrs = %{
      "workspace_id" => workspace_id,
      "title" => title,
      "slug" => slug,
      "page_type" => "synthesis",
      "content" => "## #{title}\n\n#{answer}",
      "summary" => String.slice(answer, 0, 200)
    }

    %WikiPage{}
    |> WikiPage.changeset(attrs)
    |> Repo.insert(on_conflict: {:replace, [:content, :summary, :version]}, conflict_target: [:workspace_id, :slug])
    |> case do
      {:ok, page} ->
        Log.append(workspace_id, :query, query_text, %{answer_slug: page.slug})
        {:ok, page}
      {:error, _} = err -> err
    end
  end

  # Search wiki pages (used by MCP handler and HTTP search endpoint)
  def search(workspace_id, query_text, opts \\ []) do
    page_type = Keyword.get(opts, :page_type)
    limit = Keyword.get(opts, :limit, 10)

    case Wiki.load_index(workspace_id) do
      {:ok, index} ->
        query_words =
          query_text
          |> String.downcase()
          |> String.split(~r/\s+/)
          |> Enum.reject(&(&1 in @stopwords))

        results =
          index
          |> Enum.map(fn entry ->
            combined = "#{String.downcase(entry.title)} #{String.downcase(entry.summary)}"
            score = Enum.count(query_words, &String.contains?(combined, &1))
            {entry, score}
          end)
          |> Enum.filter(fn {entry, score} ->
            score > 0 and (is_nil(page_type) or entry.page_type == page_type)
          end)
          |> Enum.sort_by(fn {_, score} -> score end, :desc)
          |> Enum.take(limit)
          |> Enum.map(fn {entry, _} ->
            %{slug: entry.wiki_page_slug, title: entry.title, page_type: entry.page_type, summary: entry.summary}
          end)

        {:ok, results}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
