defmodule MusicBuddyWeb.PageController do
  use MusicBuddyWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
