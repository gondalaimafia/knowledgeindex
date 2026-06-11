import Config

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise "DATABASE_URL not set"

  config :knowledge_index, KnowledgeIndex.Repo,
    url: database_url,
    ssl: [verify: :verify_none],
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "5"),
    connect_timeout: 30_000,
    queue_target: 10_000,
    queue_interval: 30_000

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise "SECRET_KEY_BASE not set"

  host = System.get_env("PHX_HOST") || "knowledge-index.fly.dev"
  port = String.to_integer(System.get_env("PORT") || "8080")

  config :knowledge_index, KnowledgeIndexWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: port],
    secret_key_base: secret_key_base

  config :knowledge_index,
    anthropic_api_key: System.fetch_env!("ANTHROPIC_API_KEY"),
    voyage_api_key: System.fetch_env!("VOYAGE_API_KEY"),
    # Optional — when both are set, KnowledgeIndex.UsageReporter mirrors
    # Anthropic token counts back to Product Console's admin dashboard.
    # If either is missing, reporting is a silent no-op (local dev path).
    usage_report_pc_url: System.get_env("USAGE_REPORT_PC_URL"),
    usage_report_pc_secret: System.get_env("USAGE_REPORT_PC_SECRET"),
    # Optional shared-secret auth on /api/* (except /api/health). Unset
    # means the API stays open, which keeps the staged rollout safe:
    # Product Console ships header-sending first, then this enforces.
    ki_shared_secret: System.get_env("KI_SHARED_SECRET")
end
