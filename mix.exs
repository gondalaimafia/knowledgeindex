defmodule KnowledgeIndex.MixProject do
  use Mix.Project

  def project do
    [
      app: :knowledge_index,
      version: "0.1.0",
      elixir: "~> 1.16",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  def application do
    [
      mod: {KnowledgeIndex.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Phoenix
      {:phoenix, "~> 1.7"},
      {:phoenix_ecto, "~> 4.4"},
      {:ecto_sql, "~> 3.11"},
      {:postgrex, "~> 0.17"},
      {:phoenix_live_dashboard, "~> 0.8"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:plug_cowboy, "~> 2.7"},

      # Background jobs
      {:oban, "~> 2.18"},

      # pgvector for semantic search
      {:pgvector, "~> 0.3"},

      # LLM client (Anthropic Claude)
      {:req, "~> 0.5"},

      # MCP server
      {:bandit, "~> 1.5"},

      # Text processing
      {:nimble_parsec, "~> 1.4"}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: [&ensure_test_postgres/1, "ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end

  defp ensure_test_postgres(_) do
    if Mix.env() == :test && !System.get_env("TEST_DATABASE_URL") do
      Mix.shell().cmd("elixir priv/scripts/ensure_test_postgres.exs")
    end
  end
end
