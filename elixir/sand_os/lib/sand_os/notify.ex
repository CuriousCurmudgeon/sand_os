defmodule SandOS.Notify do
  @moduledoc """
  Notifications from the phone (BlobDB's notification database), newest
  first, at most #{20} kept in memory. A new one vibrates and pops up.

  A notification is the decoded timeline item (`SandOS.Phone.Codec`): `:id`,
  `:timestamp`, `:attributes` (`:title`, `:subtitle`, `:body`, ...) and
  `:actions`.
  """
  use GenServer

  @max 20

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def insert(item), do: GenServer.call(__MODULE__, {:insert, item})
  def delete(id), do: GenServer.call(__MODULE__, {:delete, id})
  def clear, do: GenServer.call(__MODULE__, :clear)

  @doc "All notifications, newest first."
  def list, do: GenServer.call(__MODULE__, :list)

  def get(id), do: GenServer.call(__MODULE__, {:get, id})

  @impl true
  def init(_), do: {:ok, []}

  @impl true
  def handle_call({:insert, item}, _from, items) do
    items = [item | without(items, item.id)] |> Enum.slice(0, @max)
    {title, _, _} = summary(item)
    IO.puts("sandos: notification from #{title}")
    SandOS.Power.vibrate(:double)
    SandOS.Power.light_on()
    SandOS.Apps.open_async(SandOS.Notify.Popup)
    {:reply, :ok, items}
  end

  def handle_call({:delete, id}, _from, items), do: {:reply, :ok, without(items, id)}
  def handle_call(:clear, _from, _items), do: {:reply, :ok, []}
  def handle_call(:list, _from, items), do: {:reply, items, items}

  def handle_call({:get, id}, _from, items),
    do: {:reply, Enum.find(items, fn i -> i.id == id end), items}

  defp without(items, id), do: Enum.reject(items, fn i -> i.id == id end)

  @doc "The lines a notification shows: who, about what, the text."
  def summary(%{attributes: a}) do
    {Map.get(a, :title) || Map.get(a, :sender) || "Notification", Map.get(a, :subtitle),
     Map.get(a, :body)}
  end
end
