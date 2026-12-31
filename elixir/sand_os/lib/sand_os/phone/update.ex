defmodule SandOS.Phone.Update do
  @moduledoc """
  A firmware from the phone, installed while ours runs.

  The phone says it starts, sends the firmware and perhaps stock's system
  resources over Put Bytes, asks to install each, and says it is complete.
  The firmware goes into the slot that is not running (`:sandos_fw`), and
  only once it is complete does the bootloader see it there. Whatever goes
  wrong before, the watch still starts what it runs now.

  Pure but for the flash: `step/2` takes a message and gives
  `{reply, update}`, the reply nil when there is none yet. `status` is
  `:receiving`, then `:restarting` or `:failed`, and that is the end of it.
  """

  @kinds %{1 => :firmware, 3 => :resources}

  # As recent phone apps say, both together. 0 if the phone did not.
  def new(total, flash \\ SandOS.Phone.Update.Flash) do
    %{
      flash: flash,
      status: :receiving,
      total: total,
      got: 0,
      # The object on its way: {cookie, kind}.
      object: nil,
      # Complete and checked: {cookie, kind}.
      checked: [],
      install: []
    }
  end

  @doc "Whether a Put Bytes message is part of an update."
  def takes?({:put_init, _, type, _}, _), do: type in 1..3
  def takes?(_, nil), do: false
  def takes?(message, update), do: elem(message, 1) in cookies(update)

  defp cookies(%{object: nil, checked: checked}), do: for({cookie, _} <- checked, do: cookie)
  defp cookies(%{object: {cookie, _}} = update), do: [cookie | cookies(%{update | object: nil})]

  @doc "0 to 100."
  def percent(%{total: 0}), do: 0
  def percent(%{total: total, got: got}), do: min(100, div(got * 100, total))

  # Nothing after the end may undo it.
  def step(message, %{status: status} = update) when status != :receiving do
    if elem_of(message, 0) in [:put_init, :put_data, :put_commit, :put_install, :put_abort],
      do: {{:put_response, :nack, 0}, update},
      else: {nil, update}
  end

  def step({:put_init, size, type, {:offset, 0}}, %{object: nil} = update) when is_map_key(@kinds, type) do
    kind = @kinds[type]

    case update.flash.start(kind, size) do
      :ok ->
        cookie = rem(:erlang.unique_integer([:positive]), 0xFFFFFFFE) + 1
        # Answered once its place is erased.
        {nil, %{update | object: {cookie, kind}, install: List.delete(update.install, kind)}}

      error ->
        failed(update, 0, error)
    end
  end

  def step({:put_init, _, type, _}, update), do: failed(update, 0, {:object, type})

  def step({:sandos_fw, :erased}, %{object: {cookie, _}} = update), do: {{:put_response, :ack, cookie}, update}
  def step({:sandos_fw, error}, %{object: {cookie, _}} = update), do: failed(update, cookie, error)
  def step({:sandos_fw, _}, update), do: {nil, update}

  def step({:put_data, cookie, data}, %{object: {cookie, _}} = update) do
    case update.flash.write(data) do
      :ok -> {{:put_response, :ack, cookie}, %{update | got: update.got + byte_size(data)}}
      error -> failed(update, cookie, error)
    end
  end

  def step({:put_commit, cookie, crc}, %{object: {cookie, _} = object} = update) do
    case update.flash.commit(crc) do
      :ok -> {{:put_response, :ack, cookie}, %{update | object: nil, checked: [object | update.checked]}}
      error -> failed(update, cookie, error)
    end
  end

  def step({:put_install, cookie}, update) do
    case List.keyfind(update.checked, cookie, 0) do
      {_, kind} -> {{:put_response, :ack, cookie}, %{update | install: [kind | update.install]}}
      nil -> failed(update, cookie, :not_checked)
    end
  end

  def step({:put_abort, cookie}, update) do
    {_, update} = failed(update, cookie, :aborted)
    {{:put_response, :ack, cookie}, update}
  end

  def step(:update_complete, update) do
    with nil <- update.object,
         true <- :firmware in update.install,
         :ok <- update.flash.finish() do
      {nil, %{update | status: :restarting}}
    else
      error -> stop(update, error)
    end
  end

  def step(:update_failed, update), do: stop(update, :phone)
  def step(message, update) when is_tuple(message), do: {{:put_response, :nack, elem(message, 1)}, update}

  @doc "Ends it: the phone is gone or says nothing."
  def stop(update, reason) do
    {_, update} = failed(update, 0, reason)
    {nil, update}
  end

  defp elem_of(tuple, i) when is_tuple(tuple), do: elem(tuple, i)
  defp elem_of(_, _), do: nil

  defp failed(update, cookie, reason) do
    IO.puts("sandos: update failed: #{inspect(reason)}")
    update.flash.abort()
    {{:put_response, :nack, cookie}, %{update | status: :failed, object: nil, checked: [], install: []}}
  end
end

defmodule SandOS.Phone.Update.Flash do
  @moduledoc false
  # The NIFs, for `SandOS.Phone.Update` to call by a module's name.
  @compile {:no_warn_undefined, :sandos_fw}

  def start(kind, size), do: :sandos_fw.begin(kind, size)
  def write(data), do: :sandos_fw.write(data)
  def commit(crc), do: :sandos_fw.commit(crc)
  def finish, do: :sandos_fw.finish()
  def abort, do: :sandos_fw.abort()
end
