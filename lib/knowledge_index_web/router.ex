defmodule KnowledgeIndexWeb.Router do
  use Phoenix.Router

  pipeline :api do
    plug :accepts, ["json"]
    plug KnowledgeIndexWeb.Plugs.SharedSecretAuth
  end

  pipeline :browser do
    plug :accepts, ["html"]
  end

  scope "/", KnowledgeIndexWeb do
    pipe_through :browser

    get "/", DashboardController, :index
  end

  scope "/api", KnowledgeIndexWeb do
    pipe_through :api

    post "/query", KIController, :query
    post "/query_multi", KIController, :query_multi
    post "/ingest", KIController, :ingest
    get "/search", KIController, :search
    get "/index", KIController, :index
    post "/lint", KIController, :lint
    get "/health", KIController, :health
    get "/stats", KIController, :stats
    get "/logs", KIController, :logs
    post "/requeue", KIController, :requeue
    post "/cancel-jobs", KIController, :cancel_jobs
    post "/reset-workspace", KIController, :reset_workspace
    post "/rebuild-index", KIController, :rebuild_index
    get "/sources", KIController, :sources
    get "/sources/:id", KIController, :source_detail
    delete "/sources/:id", KIController, :delete_source
  end
end
