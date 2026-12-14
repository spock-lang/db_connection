defmodule DSTOwnershipUnallowExistingReproTest do
  use ExUnit.Case, async: true

  alias DBConnection.Ownership, as: O

  defmodule SimpleConn do
    use DBConnection
    def connect(_opts), do: {:ok, %{}}
    def disconnect(_err, _state), do: :ok
    def checkout(state), do: {:ok, state}
    def ping(state), do: {:ok, state}
    def handle_begin(_opts, state), do: {:ok, :began, state}
    def handle_commit(_opts, state), do: {:ok, :committed, state}
    def handle_rollback(_opts, state), do: {:ok, :rolledback, state}
    def handle_status(_opts, state), do: {:idle, state}
    def handle_prepare(q, _opts, state), do: {:ok, q, state}
    def handle_execute(q, p, _opts, state), do: {:ok, q, p, state}
    def handle_close(_q, _opts, state), do: {:ok, :closed, state}
    def handle_declare(q, p, _opts, state), do: {:ok, q, p, state}
    def handle_fetch(_q, c, _opts, state), do: {:halt, c, state}
    def handle_deallocate(_q, c, _opts, state), do: {:ok, c, state}
  end

  test "allow with unallow_existing: true does not strip :owner status or crash shared mode" do
    {:ok, pool} = DBConnection.start_link(SimpleConn, pool: O, pool_size: 2, ownership_mode: :manual)

    owner1 = self()
    parent = self()

    assert :ok = O.ownership_checkout(pool, [])
    assert :ok = O.ownership_mode(pool, {:shared, owner1}, [])

    owner2 =
      spawn_link(fn ->
        assert :ok = O.ownership_checkout(pool, [])
        send(parent, :owner2_checked_out)

        receive do
          :exit -> :ok
        end
      end)

    assert_receive :owner2_checked_out

    # owner1 is an :owner (not :allowed), so unallow_existing: true MUST return {:already, :owner}
    # and MUST NOT overwrite owner1's :owner entry with :allowed (which crashes shared mode!).
    assert {:already, :owner} = O.ownership_allow(pool, owner2, owner1, unallow_existing: true)

    # Shared mode checkouts from other processes must succeed without crashing Ownership.Manager
    other =
      Task.async(fn ->
        DBConnection.run(pool, fn _conn -> :ok end)
      end)

    assert :ok = Task.await(other)

    # Self-allow with unallow_existing: true must also preserve :owner status
    assert {:already, :owner} = O.ownership_allow(pool, owner1, owner1, unallow_existing: true)
    assert :ok = O.ownership_checkin(pool, [])

    send(owner2, :exit)
  end
end
