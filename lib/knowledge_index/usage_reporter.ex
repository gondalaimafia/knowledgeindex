defmodule KnowledgeIndex.UsageReporter do
  @moduledoc """
  Fire-and-forget reporter for Anthropic token usage back to Product Console.

  Every Anthropic call this service makes is billed against the same API key
  Product Console uses, but until this module shipped, PC had zero visibility
  into KI's portion of the bill — making the admin usage dashboard show
  roughly 2% of actual spend.

  Wired in by `KnowledgeIndex.LLM.complete/2` after a successful response.
  Crashing here MUST NOT affect the caller, so the POST runs inside a
  supervised Task and any failure is logged but swallowed.

  Configuration (both must be set; otherwise reporting is silently disabled):
    config :knowledge_index,
      usage_report_pc_url: "https://product-console.fly.dev/api/usage/ingest",
      usage_report_pc_secret: "<shared bearer token>"
  """

  require Logger

  @doc """
  Fire-and-forget report of one Anthropic call.

  - `workspace_id` — KI workspace UUID (PC's ingest endpoint decodes the
    encoded integer back out).
  - `command` — stable discriminator surfaced in the dashboard
    (e.g. "ki_query", "ki_enrich", "ki_lint").
  - `model` — model name string returned by Anthropic.
  - `usage` — map with optional "input_tokens" and "output_tokens" keys
    (i.e. the Anthropic response body's "usage" object). Pass `nil` if
    the response omitted the usage block (some error paths do).
  """
  def report(workspace_id, command, model, usage) do
    pc_url = Application.get_env(:knowledge_index, :usage_report_pc_url)
    pc_secret = Application.get_env(:knowledge_index, :usage_report_pc_secret)

    cond do
      is_nil(pc_url) or is_nil(pc_secret) ->
        # Not configured — silent no-op. Local dev path stays clean.
        :ok

      is_nil(workspace_id) ->
        :ok

      true ->
        # Detach from the calling process so the HTTP round-trip cannot
        # delay the user-facing query, and so a slow PC will not back up
        # the LLM hot path.
        Task.Supervisor.start_child(
          KnowledgeIndex.TaskSupervisor,
          fn -> do_report(pc_url, pc_secret, workspace_id, command, model, usage) end
        )

        :ok
    end
  end

  defp do_report(pc_url, pc_secret, workspace_id, command, model, usage) do
    body = %{
      workspace_id: workspace_id,
      command: command,
      model: model,
      input_tokens: extract_token_count(usage, "input_tokens"),
      output_tokens: extract_token_count(usage, "output_tokens")
    }

    case Req.post(pc_url,
           json: body,
           headers: [
             {"authorization", "Bearer #{pc_secret}"},
             {"content-type", "application/json"}
           ],
           receive_timeout: 5_000,
           connect_options: [timeout: 3_000]
         ) do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      {:ok, %{status: status, body: resp}} ->
        Logger.warning(
          "[UsageReporter] PC ingest returned #{status}: #{inspect(resp)}"
        )

      {:error, reason} ->
        Logger.warning("[UsageReporter] PC ingest failed: #{inspect(reason)}")
    end
  end

  defp extract_token_count(nil, _key), do: nil

  defp extract_token_count(usage, key) when is_map(usage) do
    case Map.get(usage, key) do
      n when is_integer(n) and n >= 0 -> n
      _ -> nil
    end
  end

  defp extract_token_count(_, _), do: nil
end
