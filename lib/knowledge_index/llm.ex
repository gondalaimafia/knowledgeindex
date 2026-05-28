defmodule KnowledgeIndex.LLM do
  @moduledoc """
  LLM client — Claude Sonnet for completion, text-embedding-3-small for embeddings.

  Two models, two jobs:
  - Completion: Claude claude-sonnet-4-5 for wiki compilation, query synthesis, lint analysis
  - Embedding: OpenAI text-embedding-3-small for semantic search (1536 dims)

  Alex's principle: the AI layer sits on top of the knowledge infrastructure.
  The LLM is the programmer. The wiki is the codebase. The infrastructure is sovereign.
  """

  @claude_model "claude-sonnet-4-5"
  # Using Voyage for embeddings (Anthropic's recommended embedding partner)
  @embedding_model "voyage-3"

  def complete(prompt, opts \\ []) do
    system = Keyword.get(opts, :system, "You are a helpful assistant.")
    max_tokens = Keyword.get(opts, :max_tokens, 4096)
    model = Keyword.get(opts, :model, @claude_model)
    # When the caller passes :workspace_id and :command, fire a usage report
    # back to Product Console after the response. Both are optional so existing
    # callers (and tests) keep working unchanged.
    workspace_id = Keyword.get(opts, :workspace_id)
    command = Keyword.get(opts, :command, "ki_unknown")

    body = %{
      model: model,
      max_tokens: max_tokens,
      system: system,
      messages: [%{role: "user", content: prompt}]
    }

    case Req.post("https://api.anthropic.com/v1/messages",
      json: body,
      headers: [
        {"x-api-key", api_key()},
        {"anthropic-version", "2023-06-01"},
        {"content-type", "application/json"}
      ],
      receive_timeout: 600_000,
      connect_options: [timeout: 30_000]
    ) do
      {:ok, %{status: 200, body: %{"content" => [%{"text" => text} | _]} = resp_body}} ->
        KnowledgeIndex.UsageReporter.report(workspace_id, command, model, resp_body["usage"])
        {:ok, text}

      {:ok, %{status: status, body: body}} ->
        {:error, {:api_error, status, body}}

      {:error, reason} ->
        {:error, {:request_failed, reason}}
    end
  end

  def embed(text) do
    case embed_batch([text]) do
      {:ok, [embedding | _]} -> {:ok, embedding}
      {:error, _} = err -> err
    end
  end

  @doc """
  Embed multiple texts in a single Voyage API call.
  Voyage supports up to 128 inputs per request.
  Returns {:ok, [embedding]} in the same order as inputs.
  """
  def embed_batch(texts) when is_list(texts) and length(texts) > 0 do
    # Voyage max batch size is 128; chunk if needed
    texts
    |> Enum.chunk_every(128)
    |> Enum.reduce_while({:ok, []}, fn chunk, {:ok, acc} ->
      case do_embed_batch(chunk) do
        {:ok, embeddings} -> {:cont, {:ok, acc ++ embeddings}}
        {:error, _} = err -> {:halt, err}
      end
    end)
  end

  def embed_batch([]), do: {:ok, []}

  defp do_embed_batch(texts) do
    body = %{
      input: texts,
      model: @embedding_model
    }

    case Req.post("https://api.voyageai.com/v1/embeddings",
      json: body,
      headers: [
        {"authorization", "Bearer #{voyage_key()}"},
        {"content-type", "application/json"}
      ],
      receive_timeout: 120_000,
      connect_options: [timeout: 15_000]
    ) do
      {:ok, %{status: 200, body: %{"data" => data}}} when is_list(data) ->
        embeddings =
          data
          |> Enum.sort_by(& &1["index"])
          |> Enum.map(& &1["embedding"])
        {:ok, embeddings}

      {:ok, %{status: status, body: body}} ->
        {:error, {:api_error, status, body}}

      {:error, reason} ->
        {:error, {:request_failed, reason}}
    end
  end

  defp api_key, do: Application.fetch_env!(:knowledge_index, :anthropic_api_key)
  defp voyage_key, do: Application.fetch_env!(:knowledge_index, :voyage_api_key)
end
