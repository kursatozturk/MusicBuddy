defmodule MusicBuddy.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      MusicBuddyWeb.Telemetry,
      MusicBuddy.Repo,
      {DNSCluster, query: Application.get_env(:music_buddy, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: MusicBuddy.PubSub},
      # FCPE pitch detection model
      MusicBuddy.Audio.FCPE,
      # Start to serve requests, typically the last entry
      MusicBuddyWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: MusicBuddy.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    MusicBuddyWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
