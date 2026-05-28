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

  @doc """
  Query multiple workspaces in a single Anthropic call.

  Built for Product Console's editor /generate flow, which used to fire two
  separate queries — one against the customer wiki and one against the system
  base-knowledge wiki — burning roughly 2x the Anthropic tokens of the
  customer-only path. This function:

    1. Retrieves relevant pages from each workspace in parallel
    2. Tags each page with its originating workspace so the model can label
       its answer accordingly
    3. Runs ONE synthesize call, billing under the FIRST workspace_id in the
       list (the customer workspace, per PC's convention)

  Each workspace gets up to half of `@max_context_chars`, which keeps the
  combined prompt at parity with a single-workspace call.
  """
  def run_multi(workspace_ids, query_text, opts \\ []) when is_list(workspace_ids) and length(workspace_ids) > 0 do
    file_answer = Keyword.get(opts, :file_answer, false)

    # Per-workspace budget — split @max_context_chars across the list so the
    # combined prompt stays roughly the same size as a single-workspace call.
    per_workspace_budget = div(@max_context_chars, length(workspace_ids))

    pages_per_ws =
      workspace_ids
      |> Task.async_stream(
        fn ws ->
          with {:ok, index} <- Wiki.load_index(ws),
               {:ok, slugs} <- find_relevant_pages(ws, query_text, index),
               {:ok, pages} <- fetch_pages(ws, slugs) do
            {ws, pages, slugs}
          else
            _ -> {ws, [], []}
          end
        end,
        timeout: 30_000,
        on_timeout: :kill_task
      )
      |> Enum.flat_map(fn
        {:ok, {ws, pages, slugs}} -> [{ws, pages, slugs}]
        _ -> []
      end)

    primary_ws = List.first(workspace_ids)

    case synthesize_multi(primary_ws, query_text, pages_per_ws, per_workspace_budget) do
      {:ok, answer} ->
        all_slugs = Enum.flat_map(pages_per_ws, fn {_, _, slugs} -> slugs end)

        Log.append(primary_ws, :query_multi, query_text, %{
          workspaces_consulted: workspace_ids,
          pages_consulted: all_slugs,
          answer_filed: file_answer
        })

        maybe_file_answer(primary_ws, query_text, answer, file_answer)
        {:ok, answer}

      {:error, _} = err ->
        err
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

  # Combined-workspace synthesis. Each workspace's relevant pages are budgeted
  # independently and concatenated under a clear section header so the model
  # can attribute its claims back to the right source. One Anthropic call,
  # one row in ai_generations, ~50% fewer tokens than running run/3 twice.
  defp synthesize_multi(primary_workspace_id, query_text, pages_per_ws, per_ws_budget) do
    sections =
      pages_per_ws
      |> Enum.map(fn {ws, pages, _slugs} ->
        pages_text =
          pages
          |> Enum.reduce_while({"", 0}, fn page, {acc, chars} ->
            page_text = "### [[#{page.slug}]] #{page.title}\n\n#{page.content}\n\n---\n\n"
            new_chars = chars + String.length(page_text)

            if new_chars > per_ws_budget do
              remaining = max(per_ws_budget - chars - 200, 0)
              truncated =
                "### [[#{page.slug}]] #{page.title}\n\n#{String.slice(page.content, 0, remaining)}...\n\n---\n\n"

              {:halt, {acc <> truncated, per_ws_budget}}
            else
              {:cont, {acc <> page_text, new_chars}}
            end
          end)
          |> elem(0)

        case pages_text do
          "" -> ""
          text -> "## Workspace #{ws}\n\n#{text}"
        end
      end)
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("\n\n")

    prompt = """
    Answer the following question using ONLY the wiki pages provided below,
    which come from multiple workspaces. Cite pages using the [[slug]] format
    shown. If different workspaces disagree, surface that explicitly. If the
    wikis do not contain enough information, say so.

    Question: #{query_text}

    Wiki pages:
    #{sections}
    """

    LLM.complete(prompt,
      system: query_system_prompt(),
      workspace_id: primary_workspace_id,
      command: "ki_query_multi"
    )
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
