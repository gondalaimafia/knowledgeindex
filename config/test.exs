import Config

config :knowledge_index, KnowledgeIndex.Repo,
  url: System.get_env("TEST_DATABASE_URL") || "postgres://postgres:postgres@localhost/knowledge_index_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10,
  log: false

config :knowledge_index, KnowledgeIndexWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test-secret-key-base-that-is-at-least-64-characters-long-for-phoenix",
  server: false

config :knowledge_index, Oban,
  testing: :manual,
  queues: false,
  plugins: false,
  peer: false

config :knowledge_index,
  anthropic_api_key: System.get_env("ANTHROPIC_API_KEY") || "test",
  voyage_api_key: System.get_env("VOYAGE_API_KEY") || "test"
