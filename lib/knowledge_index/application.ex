defmodule KnowledgeIndex.Application do
  use Application

  require Logger

  @impl true
  def start(_type, _args) do
    children = [
      # Database
      KnowledgeIndex.Repo,

      # Background jobs (ingest, lint, watch pipelines)
      {Oban, oban_config()},

      # Real-time pubsub (wiki updates → connected editors)
      {Phoenix.PubSub, name: KnowledgeIndex.PubSub},

      # Detached worker pool for fire-and-forget side effects (e.g.
      # KnowledgeIndex.UsageReporter posting token counts back to
      # Product Console without blocking LLM responses).
      {Task.Supervisor, name: KnowledgeIndex.TaskSupervisor},

      # MCP server on port 4001
      {KnowledgeIndex.MCP.Server, port: 4001},

      # Phoenix HTTP API
      KnowledgeIndexWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: KnowledgeIndex.Supervisor]
    result = Supervisor.start_link(children, opts)

    # Run migrations after the Repo is up
    migrate()

    result
  end

  defp oban_config do
    default_config = [
      repo: KnowledgeIndex.Repo,
      queues: [
        ingest: 10,     # fast now — no LLM, just storage + embedding
        lint: 2,        # periodic health checks (keep as-is)
        query: 5        # async query filing (keep as-is)
      ]
    ]

    Keyword.merge(default_config, Application.get_env(:knowledge_index, Oban, []))
  end

  defp migrate do
    Logger.info("[KnowledgeIndex] Running migrations...")
    path = Application.app_dir(:knowledge_index, "priv/repo/migrations")
    Ecto.Migrator.run(KnowledgeIndex.Repo, path, :up, all: true)
    Logger.info("[KnowledgeIndex] Migrations complete")
  rescue
    e ->
      if Application.get_env(:knowledge_index, :env) == :prod or
           System.get_env("MIX_ENV") == "prod" or
           System.get_env("PHX_SERVER") == "true" do
        Logger.error("[KnowledgeIndex] Migration failed in production: #{inspect(e)}")
        # Fail closed: a listening app with a broken schema is worse than a crash loop.
        raise e
      else
        Logger.warning("[KnowledgeIndex] Migration failed: #{inspect(e)} — continuing (non-prod)")
      end
  end
end
