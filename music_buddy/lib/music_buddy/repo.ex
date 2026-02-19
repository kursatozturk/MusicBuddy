defmodule MusicBuddy.Repo do
  use Ecto.Repo,
    otp_app: :music_buddy,
    adapter: Ecto.Adapters.SQLite3
end
