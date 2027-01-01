defmodule SandOS.Notify.Log do
  @moduledoc """
  The last steps an iPhone's notifications took, for finding out why one did or
  did not pop up: Hardware test > Notify log. Nothing of what they say. In
  memory only.
  """

  @max 11
  @key {:notify, :log}

  @doc "The steps, `{{h, m, s}, text}`, newest first."
  def all, do: SandOS.Keep.get(@key, [])

  def add(text) do
    {_, time} = SandOS.Time.now()
    SandOS.Keep.put(@key, Enum.slice([{time, text} | all()], 0, @max))
  end

  @doc "What was decided for a notification (`SandOS.Ancs.verdict/4`), how old it was, and the iPhone's marks on it."
  def decision(verdict, event, age) do
    age = if age, do: "#{age} s old", else: "no date"
    "#{verdict}, #{age}" <> if(event.pre_existing, do: ", earlier", else: "") <> if(event.silent, do: ", silent", else: "")
  end
end
